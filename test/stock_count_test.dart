import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  Future<Database> make(String path, int version) =>
      databaseFactoryFfi.openDatabase(path,
          options: OpenDatabaseOptions(
              version: version,
              singleInstance: false,
              onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
              onCreate: (db, _) async {
                await db.execute(
                    'CREATE TABLE company(id INTEGER PRIMARY KEY CHECK(id=1), name TEXT NOT NULL)');
                await migrateLedger(db);
                await migrateCashOperations(db);
                await migrateCashReversals(db);
                if (version >= 5) await migrateStockCounts(db);
                if (version >= 6) await migrateOpeningBalances(db);
                if (version >= 7) await migrateSettlementReversals(db);
                if (version >= 8) await migrateTradeReversals(db);
              }));
  test('count loss and gain use valued balanced journal without cash movement',
      () async {
    final db = await make(inMemoryDatabasePath, 5);
    try {
      final p = await db
          .insert('products', {'sku': 'X', 'name': 'Sample', 'price': 555});
      final l = Ledger(db);
      await l.trade(sale: false, credit: false, lines: [TradeLine(p, 10, 123)]);
      final loss = await l.recordStockCount(
          productId: p,
          expectedQty: 10,
          expectedValue: 1230,
          countedQty: 7,
          addedUnitCost: 0,
          reason: 'Physical shortage');
      final gain = await l.recordStockCount(
          productId: p,
          expectedQty: 7,
          expectedValue: 861,
          countedQty: 9,
          addedUnitCost: 200,
          reason: 'Count surplus with verified cost');
      final product = (await db.query('products')).single;
      expect(product['qty'], 9);
      expect(product['stock_value'], 1261);
      final records = await l.stockCounts(p);
      expect(records.map((r) => r['id']), [gain, loss]);
      final report = await loadReport(db, null);
      expect(report.closing.balance('6100'), BigInt.from(-31));
      expect(report.closing.balance('1200'), BigInt.from(1261));
      expect(report.closing.balance('1000'), BigInt.from(-1230));
      expect(report.closing.operatingResult, BigInt.from(31));
      expect(report.closing.assets,
          report.closing.liabilities + report.closing.equity);
      await expectLater(
          l.recordStockCount(
              productId: p,
              expectedQty: 7,
              expectedValue: 861,
              countedQty: 9,
              addedUnitCost: 200,
              reason: 'Stale'),
          throwsStateError);
      await expectLater(
          l.recordStockCount(
              productId: p,
              expectedQty: 9,
              expectedValue: 1261,
              countedQty: 10,
              addedUnitCost: 0,
              reason: 'Missing cost'),
          throwsArgumentError);
      await expectLater(
          l.recordStockCount(
              productId: p,
              expectedQty: 9,
              expectedValue: 1261,
              countedQty: 9,
              addedUnitCost: 0,
              reason: 'Unchanged'),
          throwsArgumentError);
      expect((await db.query('stock_counts')).length, 2);
      await db.execute(
          "CREATE TRIGGER reject_count BEFORE INSERT ON journal BEGIN SELECT RAISE(ABORT,'synthetic failure'); END");
      await expectLater(
          l.recordStockCount(
              productId: p,
              expectedQty: 9,
              expectedValue: 1261,
              countedQty: 8,
              addedUnitCost: 0,
              reason: 'Rollback'),
          throwsA(isA<DatabaseException>()));
      expect((await db.query('products')).single, product);
      expect((await db.query('stock_counts')).length, 2);
      expect((await db.query('documents')).length, 3);
    } finally {
      await db.close();
    }
  });
  test(
      'v4 migration preserves previous stock then v5 backup round-trips count chain and rejects inconsistent quantity',
      () async {
    final dir = await Directory.systemTemp.createTemp('nexa-count-');
    final path = '${dir.path}/source.db';
    final db = await make(path, 4);
    try {
      await db.insert('company', {'id': 1, 'name': 'Sample company'});
      final p = await db
          .insert('products', {'sku': 'X', 'name': 'Sample', 'price': 200});
      final l = Ledger(db);
      await l.trade(sale: false, credit: false, lines: [TradeLine(p, 4, 1)]);
      await db.transaction((tx) => migrateStockCounts(tx));
      await db.setVersion(5);
      await l.recordStockCount(
          productId: p,
          expectedQty: 4,
          expectedValue: 4,
          countedQty: 6,
          addedUnitCost: 1,
          reason: 'Verified gain');
      await l.trade(sale: true, credit: false, lines: [TradeLine(p, 3, 200)]);
      await l.recordStockCount(
          productId: p,
          expectedQty: 3,
          expectedValue: 3,
          countedQty: 0,
          addedUnitCost: 0,
          reason: 'All missing');
      final snapshot =
          await RestoreSnapshot.read(path, factory: databaseFactoryFfi);
      final live = await make('${dir.path}/live.db', 8);
      try {
        await snapshot.replace(live);
        expect((await live.query('products')).single['qty'], 0);
        expect((await live.query('stock_counts')).length, 2);
        expect((await live.rawQuery('PRAGMA foreign_key_check')), isEmpty);
        expect((await loadReport(live, null)).closing.balance('1200'),
            BigInt.zero);
      } finally {
        await live.close();
      }
      await db.update('products', {'qty': 1}, where: 'id=?', whereArgs: [p]);
      await expectLater(RestoreSnapshot.read(path, factory: databaseFactoryFfi),
          throwsFormatException);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'zero-value loss after integer moving average rounds down is audited without zero journal entries',
      () async {
    // Tiny residual valued stock can arise from importing/counting a large
    // quantity, but the plan must not add fictitious one-sen postings.
    final p = StockCountPlan(
        beforeQty: 3, beforeValue: 1, afterQty: 2, addedUnitCost: 0);
    expect(p.valueChange, 0);
    expect(p.afterValue, 1);
  });
}
