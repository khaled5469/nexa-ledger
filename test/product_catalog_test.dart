import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  const detailed = ProductDetails(
    category: 'Electrical',
    brand: 'Sample brand',
    barcode: '000123456',
    unit: 'carton',
    description: 'Model A · 12 pieces',
    reorderLevel: 5,
  );
  test(
      'v8 upgrades to v9 without changing stock or financial rows; v9 and prior backups restore',
      () async {
    final dir = await Directory.systemTemp.createTemp('catalog-v9');
    final path = '${dir.path}/source.db', legacyPath = '${dir.path}/legacy.db';
    final legacy = await makeTradeDb(path, version: 8);
    await legacy.insert('company', {'id': 1, 'name': 'Sample company'});
    final p = await legacy.insert('products', {
      'sku': 'P',
      'name': 'Legacy product',
      'price': 350,
    });
    await Ledger(legacy)
        .trade(sale: false, credit: false, lines: [TradeLine(p, 4, 101)]);
    final beforeProducts = await legacy.query('products'),
        beforeJournal = await legacy.query('journal'),
        beforeDocs = await legacy.query('documents'),
        beforeLines = await legacy.query('document_lines');
    await legacy.execute('VACUUM INTO ?', [legacyPath]);
    await legacy.close();
    final db = await makeTradeDb(path),
        target = await makeTradeDb(inMemoryDatabasePath);
    try {
      expect(await db.getVersion(), 12);
      final catalog = ProductCatalog(db), old = (await catalog.load()).single;
      expect(old['unit'], 'unit');
      expect(old['detail_id'], isNull);
      await catalog.edit(old, 'Updated product', 'P', '3.50', detailed);
      final row = (await catalog.load()).single;
      expect(row['barcode'], '000123456');
      expect(row['unit'], 'carton');
      expect(isLowStock(row), true);
      expect(await db.query('products'), [
        {...beforeProducts.single, 'name': 'Updated product'},
      ]);
      expect(await db.query('journal'), beforeJournal);
      expect(await db.query('documents'), beforeDocs);
      expect(await db.query('document_lines'), beforeLines);
      final snapshot = await RestoreSnapshot.read(
        path,
        factory: databaseFactoryFfi,
      );
      await snapshot.replace(target);
      expect(await ProductCatalog(target).load(), await catalog.load());
      final legacySnapshot = await RestoreSnapshot.read(
        legacyPath,
        factory: databaseFactoryFfi,
      );
      await legacySnapshot.replace(target);
      expect(await target.query('product_details'), isEmpty);
      expect(await target.query('product_dates'), isEmpty);
      expect(await target.query('products'), beforeProducts);
      expect(await target.query('journal'), beforeJournal);
    } finally {
      await target.close();
      await db.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'duplicate barcode, invalid values, stale metadata edits and failed metadata insert roll back all changes',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final catalog = ProductCatalog(db);
      final p = await catalog.add('Sample A', 'A', '1.20', detailed);
      await expectLater(
        catalog.add('Duplicate', 'B', '2.00', detailed),
        throwsArgumentError,
      );
      expect((await db.query('products')).length, 1);
      final q = await catalog.add(
        'Sample B',
        'B',
        '3.00',
        const ProductDetails(),
      );
      final old = (await catalog.load()).firstWhere((r) => r['id'] == p),
          other = (await catalog.load()).firstWhere((r) => r['id'] == q);
      await expectLater(
        catalog.edit(other, 'Should not change', 'B', '5.00', detailed),
        throwsArgumentError,
      );
      expect((await catalog.load()).firstWhere((r) => r['id'] == q), other);
      await catalog.edit(
        old,
        'Sample A',
        'A',
        '1.20',
        const ProductDetails(category: 'Changed'),
      );
      await expectLater(
        catalog.edit(old, 'Stale', 'A', '2.00', detailed),
        throwsStateError,
      );
      await expectLater(
        catalog.add('Bad', 'BAD', '1', const ProductDetails(reorderLevel: -1)),
        throwsArgumentError,
      );
      await expectLater(
        catalog.add('Bad', 'BAD', '1', const ProductDetails(barcode: 'A\nB')),
        throwsArgumentError,
      );
      await db.execute(
        "CREATE TRIGGER reject_detail BEFORE INSERT ON product_details BEGIN SELECT RAISE(ABORT,'synthetic failure'); END",
      );
      await expectLater(
        catalog.add('Failure', 'FAIL', '1', const ProductDetails()),
        throwsA(isA<DatabaseException>()),
      );
      expect((await db.query('products')).length, 2);
      expect(await db.query('journal'), isEmpty);
    } finally {
      await db.close();
    }
  });
  test(
    'v9 restore rejects duplicate barcode and out-of-range descriptive fields',
    () async {
      final dir = await Directory.systemTemp.createTemp('bad-v9');
      final path = '${dir.path}/source.db';
      final db = await makeTradeDb(path);
      try {
        final catalog = ProductCatalog(db);
        await catalog.add('A', 'A', '1', detailed);
        final q = await catalog.add('B', 'B', '2', const ProductDetails());
        await db.execute('DROP INDEX product_details_barcode');
        await db.update(
          'product_details',
          {'barcode': detailed.barcode},
          where: 'id=?',
          whereArgs: [q],
        );
        await expectLater(
          RestoreSnapshot.read(path, factory: databaseFactoryFfi),
          throwsFormatException,
        );
        await db.update(
          'product_details',
          {'barcode': 'OTHER', 'category': 'x' * 121},
          where: 'id=?',
          whereArgs: [q],
        );
        await expectLater(
          RestoreSnapshot.read(path, factory: databaseFactoryFfi),
          throwsFormatException,
        );
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
