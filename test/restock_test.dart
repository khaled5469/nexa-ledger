import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

Future<Map<String, List<Map<String, Object?>>>> allRows(Database db) async => {
      for (final table in RestoreSnapshot.columns.keys)
        table: await db.query(table, orderBy: 'id'),
    };

void main() {
  sqfliteFfiInit();
  test(
      'reviewed restock posts ordinary purchases, exact weighted cost, locks selling after sales and roundtrips backup',
      () async {
    final dir = await Directory.systemTemp.createTemp('restock-ledger-');
    final path = '${dir.path}/source.db';
    final db = await makeTradeDb(path);
    final target = await makeTradeDb(inMemoryDatabasePath);
    try {
      final ledger = Ledger(db),
          catalog = ProductCatalog(db),
          master = MasterData(db);
      await master.createCompany('Synthetic stock company');
      final p = await catalog.add('Sample fertilizer', 'P', '50',
          const ProductDetails(unit: 'bag', buyingPrice: 4000));
      final supplier =
          await master.addParty('supplier', 'Synthetic supplier', '');
      final oldPurchase = await ledger
          .trade(sale: false, credit: false, lines: [TradeLine(p, 10, 4000)]);
      final before = await ledger.loadRestockProduct(p);
      expect(before.sellingPriceLocked, isFalse);
      final saved = await allRows(db);
      final review = await ledger.reviewRestock(
          expected: before,
          addedQuantity: 20,
          buyingPrice: 4500,
          sellingPrice: 5500,
          credit: false);
      expect(review.newQuantity, 30);
      expect(review.newBookValue, 130000);
      expect(review.total, 90000);
      expect(await allRows(db), saved);
      final id = await ledger.postRestock(review);
      expect(
          (await db.query('documents', where: 'id=?', whereArgs: [id]))
              .single['kind'],
          'purchase');
      final line = (await db
              .query('document_lines', where: 'document_id=?', whereArgs: [id]))
          .single;
      expect(line['unit_price'], 4500);
      expect(line['cost'], 90000);
      expect(line['qty'], 20);
      expect(
          exactJournal(
              await db
                  .query('journal', where: 'document_id=?', whereArgs: [id]),
              {'1200': BigInt.from(90000), '1000': BigInt.from(-90000)}),
          isTrue);
      final pAfter = (await catalog.load()).single;
      expect(pAfter['qty'], 30);
      expect(pAfter['stock_value'], 130000);
      expect(pAfter['price'], 5500);
      expect(pAfter['buying_price'], 4500);
      expect(pAfter['selling_price_locked'], 0);
      expect(
          (await db.query('document_lines',
                  where: 'document_id=?', whereArgs: [oldPurchase]))
              .single['unit_price'],
          4000);
      final once = await allRows(db);
      await expectLater(ledger.postRestock(review), throwsStateError);
      expect(await allRows(db), once);
      final sale = await ledger
          .trade(sale: true, credit: false, lines: [TradeLine(p, 3, 5500)]);
      final historicSale = (await db.query('document_lines',
              where: 'document_id=?', whereArgs: [sale]))
          .single;
      expect(historicSale['cost'], 13000);
      expect(historicSale['unit_price'], 5500);
      final historicJournal =
          await db.query('journal', where: 'document_id=?', whereArgs: [sale]);
      final locked = await ledger.loadRestockProduct(p);
      expect(locked.sellingPriceLocked, isTrue);
      final lockedCatalog = (await catalog.load()).single;
      expect(lockedCatalog['selling_price_locked'], 1);
      await expectLater(
          catalog.edit(lockedCatalog, 'Sample fertilizer', 'P', '56',
              const ProductDetails(buyingPrice: 4600)),
          throwsStateError);
      final oldBase = (await db.query('products')).single;
      await expectLater(
          master.editProduct(oldBase, 'Sample fertilizer', 'P', '56'),
          throwsStateError);
      await expectLater(
          ledger.reviewRestock(
              expected: locked,
              addedQuantity: 5,
              buyingPrice: 4600,
              sellingPrice: 5600,
              credit: false),
          throwsStateError);
      // Credit requires an actual supplier; its purchase goes to payable.
      await expectLater(
          ledger.reviewRestock(
              expected: locked,
              addedQuantity: 5,
              buyingPrice: 4600,
              sellingPrice: 5500,
              credit: true),
          throwsArgumentError);
      final credit = await ledger.reviewRestock(
          expected: locked,
          addedQuantity: 5,
          buyingPrice: 4600,
          sellingPrice: 5500,
          credit: true,
          supplierId: supplier);
      expect(credit.newQuantity, 32);
      expect(credit.newBookValue, 140000);
      final creditId = await ledger.postRestock(credit);
      expect(
          exactJournal(
              await db.query('journal',
                  where: 'document_id=?', whereArgs: [creditId]),
              {'1200': BigInt.from(23000), '2000': BigInt.from(-23000)}),
          isTrue);
      final newCatalog = (await catalog.load()).single;
      expect(newCatalog['buying_price'], 4600);
      expect(newCatalog['price'], 5500);
      // Buying reference and names remain editable, even though sale history locks the selling price.
      await catalog.edit(newCatalog, 'Updated fertilizer', 'P', '55',
          const ProductDetails(unit: 'bag', buyingPrice: 4700));
      expect((await catalog.load()).single['buying_price'], 4700);
      expect(
          (await db.query('document_lines',
                  where: 'document_id=?', whereArgs: [sale]))
              .single,
          historicSale);
      expect(
          await db.query('journal', where: 'document_id=?', whereArgs: [sale]),
          historicJournal);
      final backup = '${dir.path}/backup.db';
      await db.execute('VACUUM INTO ?', [backup]);
      final snapshot =
          await RestoreSnapshot.read(backup, factory: databaseFactoryFfi);
      await snapshot.replace(target);
      expect(await allRows(target), await allRows(db));
      expect((await Ledger(target).loadRestockProduct(p)).sellingPriceLocked,
          isTrue);
    } finally {
      await db.close();
      await target.close();
      await dir.delete(recursive: true);
    }
  });

  test(
      'restock rejects stale prices, reference or supplier and a reversed sale still locks; failed metadata rolls back posting',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final ledger = Ledger(db),
          catalog = ProductCatalog(db),
          master = MasterData(db);
      final p = await catalog.add(
          'Fixture', 'P', '10', const ProductDetails(buyingPrice: 500));
      final supplier = await master.addParty('supplier', 'Supplier', '1');
      await ledger
          .trade(sale: false, credit: false, lines: [TradeLine(p, 5, 500)]);
      final before = await ledger.loadRestockProduct(p);
      final review = await ledger.reviewRestock(
          expected: before,
          addedQuantity: 2,
          buyingPrice: 550,
          sellingPrice: 1100,
          credit: false);
      final sale = await ledger
          .trade(sale: true, credit: false, lines: [TradeLine(p, 1, 1000)]);
      await ledger.reverseTrade(
          originalId: sale,
          sale: true,
          credit: false,
          partyId: null,
          expectedAmount: 1000,
          reason: 'Fixture full reversal');
      expect(await productHasPostedSale(db, p), isTrue);
      final reversed = await ledger.loadRestockProduct(p);
      expect(reversed.quantity, before.quantity);
      expect(reversed.bookValue, before.bookValue);
      final afterReversal = await allRows(db);
      await expectLater(ledger.postRestock(review), throwsStateError);
      expect(await allRows(db), afterReversal);
      await expectLater(
          catalog.edit((await catalog.load()).single, 'Fixture', 'P', '11',
              const ProductDetails(buyingPrice: 550)),
          throwsStateError);
      final supplierReview = await ledger.reviewRestock(
          expected: reversed,
          addedQuantity: 2,
          buyingPrice: 550,
          sellingPrice: 1000,
          credit: true,
          supplierId: supplier);
      final contact = (await db.query('parties')).single;
      await master.editParty(contact, 'Supplier changed', '2');
      final afterParty = await allRows(db);
      await expectLater(ledger.postRestock(supplierReview), throwsStateError);
      expect(await allRows(db), afterParty);
      final prior = await ledger.loadRestockProduct(p);
      final staleMeta = await ledger.reviewRestock(
          expected: prior,
          addedQuantity: 2,
          buyingPrice: 550,
          sellingPrice: 1000,
          credit: false);
      await catalog.edit((await catalog.load()).single, 'Fixture', 'P', '10',
          const ProductDetails(buyingPrice: 520));
      final afterMeta = await allRows(db);
      await expectLater(ledger.postRestock(staleMeta), throwsStateError);
      expect(await allRows(db), afterMeta);
      final current = await ledger.loadRestockProduct(p);
      final valid = await ledger.reviewRestock(
          expected: current,
          addedQuantity: 2,
          buyingPrice: 555,
          sellingPrice: 1000,
          credit: false);
      await db.execute(
          "CREATE TEMP TRIGGER fail_restock BEFORE INSERT ON main.product_reference_prices BEGIN SELECT RAISE(ABORT,'fixture reference failure'); END");
      await expectLater(
          ledger.postRestock(valid),
          throwsA(predicate(
              (e) => e.toString().contains('fixture reference failure'))));
      expect(await allRows(db), afterMeta);
    } finally {
      await db.close();
    }
  });
}
