import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/restore.dart';
import 'package:nexaledger/agriculture_demo.dart';
import 'package:nexaledger/agriculture_demo_save.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  test(
      'markup uses buying price denominator, exact rounding, negative and zero cases',
      () {
    expect(parseReferenceBuyingPrice(''), isNull);
    expect(parseReferenceBuyingPrice(' 0 '), 0);
    expect(parseReferenceBuyingPrice('12.34'), 1234);
    expect(() => parseReferenceBuyingPrice('-1'), throwsFormatException);
    expect(() => parseReferenceBuyingPrice('1.234'), throwsFormatException);
    expect(() => parseReferenceBuyingPrice('10000000.00'), throwsArgumentError);
    expect(productMarkup(1000, 1500), '50.00%');
    expect(productMarkup(300, 400), '33.33%');
    expect(productMarkup(160, 161), '0.63%');
    expect(productMarkup(160, 159), '-0.63%');
    expect(productMarkup(1000, 800), '-20.00%');
    expect(productMarkup(1000, 0), '-100.00%');
    expect(productMarkup(1000, 1000), '0.00%');
    expect(productMarkup(0, 1500), isNull);
    expect(productMarkup(null, 1500), isNull);
    expect(productMarkup(1, 999999999), '99999999800.00%');
    expect(() => const ProductDetails(buyingPrice: -1).validated(),
        throwsArgumentError);
  });
  test(
      'v10 migrates without ledger changes; reference edit and restore safe, legacy restore clears only new reference',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('reference-price-migration');
    final path = '${dir.path}/live.db',
        legacyPath = '${dir.path}/old.db',
        v11Path = '${dir.path}/new.db';
    final old = await makeTradeDb(path, version: 10);
    final id = await old
        .insert('products', {'sku': 'P', 'name': 'Sample', 'price': 1500});
    await old.insert('product_details', {'id': id, 'category': 'Garden tools'});
    await old.insert('company', {'id': 1, 'name': 'Fixture'});
    await Ledger(old)
        .trade(sale: false, credit: false, lines: [TradeLine(id, 4, 800)]);
    final posted = await old.query('documents'),
        journal = await old.query('journal'),
        lines = await old.query('document_lines'),
        stock = await old.query('products');
    await old.execute('VACUUM INTO ?', [legacyPath]);
    await old.close();
    final db = await openNexaDatabase(path,
        factory: databaseFactoryFfi, singleInstance: false);
    final target = await makeTradeDb(inMemoryDatabasePath),
        legacyTarget = await makeTradeDb(inMemoryDatabasePath, version: 10);
    try {
      expect(await db.getVersion(), 11);
      final catalog = ProductCatalog(db);
      final prior = (await catalog.load()).single;
      expect(prior['buying_price'], isNull);
      expect(await db.query('products'), stock);
      final inputs =
          const ProductDetails(category: 'Garden tools', buyingPrice: 1000);
      await catalog.edit(prior, 'Sample', 'P', '15.00', inputs);
      final updated = (await catalog.load()).single;
      expect(updated['buying_price'], 1000);
      expect(
          productMarkup(
              updated['buying_price'] as int?, updated['price'] as int),
          '50.00%');
      expect(await db.query('documents'), posted);
      expect(await db.query('journal'), journal);
      expect(await db.query('document_lines'), lines);
      expect(await db.query('products'), stock);
      await expectLater(
          catalog.edit(
              prior, 'Stale', 'P', '15', const ProductDetails(buyingPrice: 1)),
          throwsStateError);
      await db.execute('VACUUM INTO ?', [v11Path]);
      final snap =
          await RestoreSnapshot.read(v11Path, factory: databaseFactoryFfi);
      expect(snap.version, 11);
      await snap.replace(target);
      expect(await ProductCatalog(target).load(), [updated]);
      expect(await target.query('journal'), journal);
      await expectLater(snap.replace(legacyTarget), throwsFormatException);
      expect(await legacyTarget.query('products'), isEmpty);
      final legacy =
          await RestoreSnapshot.read(legacyPath, factory: databaseFactoryFfi);
      expect(legacy.version, 10);
      await legacy.replace(target);
      expect(
          (await ProductCatalog(target).load()).single['buying_price'], isNull);
      expect(await target.query('journal'), journal);
      await catalog.edit(
          updated, 'Sample', 'P', '15', const ProductDetails(buyingPrice: 0));
      expect((await catalog.load()).single['buying_price'], 0);
      await catalog.edit((await catalog.load()).single, 'Sample', 'P', '15',
          const ProductDetails());
      expect((await catalog.load()).single['buying_price'], isNull);
      expect(await db.query('product_reference_prices'), isEmpty);
      expect(await db.query('journal'), journal);
    } finally {
      await db.close();
      await target.close();
      await legacyTarget.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'reference price database constraint, stale and failed edits roll back product and dates',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final catalog = ProductCatalog(db);
      final id = await catalog.add(
          'Sample', 'P', '15', const ProductDetails(buyingPrice: 1000));
      final before = (await catalog.load()).single;
      await expectLater(
          db.insert('product_reference_prices', {'id': id, 'buying_price': -1},
              conflictAlgorithm: ConflictAlgorithm.replace),
          throwsA(isA<DatabaseException>()));
      await expectLater(
          db.insert('product_reference_prices', {'id': id, 'buying_price': 1.5},
              conflictAlgorithm: ConflictAlgorithm.replace),
          throwsA(isA<DatabaseException>()));
      await db.execute(
          "CREATE TRIGGER reject_ref BEFORE INSERT ON product_reference_prices BEGIN SELECT RAISE(ABORT,'synthetic failure'); END");
      await expectLater(
          catalog.edit(before, 'Changed', 'P', '20',
              const ProductDetails(buyingPrice: 900)),
          throwsA(isA<DatabaseException>()));
      expect((await catalog.load()).single, before);
      await expectLater(
          catalog.add('New', 'Q', '10', const ProductDetails(buyingPrice: 300)),
          throwsA(isA<DatabaseException>()));
      expect((await db.query('products')).length, 1);
      expect(await db.query('journal'), isEmpty);
    } finally {
      await db.close();
    }
  });
  test(
      'demo seeded references are illustrative; previous demo save loads into v11 when provided',
      () async {
    final demo = await openAgricultureDemo(
        factory: databaseFactoryFfi, asOf: DateTime(2027, 1, 2, 8));
    try {
      expect(
          (await ProductCatalog(demo).load())
              .every((r) => r['buying_price'] is int),
          isTrue);
      final oldPath = Platform.environment['NEXA_LEGACY_DEMO_PATH'];
      if (oldPath != null) {
        final old = await AgricultureDemoSave.read(oldPath,
            factory: databaseFactoryFfi);
        expect(old.productCount, 32);
        await old.replaceDemo(demo);
        expect(
            (await ProductCatalog(demo).load())
                .every((r) => r['buying_price'] == null),
            isTrue);
        expect((await demo.query('documents')).length, 1110);
      }
    } finally {
      await demo.close();
    }
  });
}
