import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/record_dates.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  test(
      'v9 migration preserves legacy products and actual catalogue dates survive restore',
      () async {
    final dir = await Directory.systemTemp.createTemp('dated-product');
    final path = '${dir.path}/source.db';
    final legacyPath = '${dir.path}/legacy.db';
    final legacy = await makeTradeDb(path, version: 9);
    final id = await legacy.insert('products', {
      'sku': 'OLD',
      'name': 'Old product',
      'price': 200,
    });
    await legacy.execute('VACUUM INTO ?', [legacyPath]);
    await legacy.close();
    final db = await makeTradeDb(path);
    final target = await makeTradeDb(inMemoryDatabasePath);
    try {
      final catalog = ProductCatalog(db);
      final old = (await catalog.load()).single;
      expect(old['created_at'], isNull);
      expect(old['updated_at'], isNull);
      await catalog.edit(
        old,
        'Edited product',
        'OLD',
        '2',
        const ProductDetails(),
      );
      final existing = (await catalog.load()).single;
      expect(existing['id'], id);
      expect(existing['created_at'], isNull);
      expect(DateTime.parse(existing['updated_at'] as String).isUtc, isTrue);
      final fresh = await catalog.add(
        'New product',
        'NEW',
        '3',
        const ProductDetails(),
      );
      final created = (await catalog.load()).firstWhere(
        (r) => r['id'] == fresh,
      );
      expect(created['created_at'], created['updated_at']);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await catalog.edit(
        created,
        'New updated',
        'NEW',
        '3',
        const ProductDetails(),
      );
      final updated = (await catalog.load()).firstWhere(
        (r) => r['id'] == fresh,
      );
      expect(updated['created_at'], created['created_at']);
      expect(updated['updated_at'], isNot(created['updated_at']));
      await expectLater(
        catalog.edit(created, 'Stale', 'NEW', '3', const ProductDetails()),
        throwsStateError,
      );
      final snap = await RestoreSnapshot.read(
        path,
        factory: databaseFactoryFfi,
      );
      await snap.replace(target);
      expect(await ProductCatalog(target).load(), await catalog.load());
      final legacySnap = await RestoreSnapshot.read(
        legacyPath,
        factory: databaseFactoryFfi,
      );
      await legacySnap.replace(target);
      expect(await target.query('product_dates'), isEmpty);
      expect(
        (await ProductCatalog(target).load()).single['created_at'],
        isNull,
      );
      await db.update(
        'product_dates',
        {'updated_at': 'not a date'},
        where: 'id=?',
        whereArgs: [id],
      );
      await expectLater(
        RestoreSnapshot.read(path, factory: databaseFactoryFfi),
        throwsFormatException,
      );
    } finally {
      await db.close();
      await target.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'trade history uses date order and search accepts the displayed local date without changing IDs',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final p = await db.insert('products', {
        'sku': 'P',
        'name': 'Sample',
        'price': 150,
      });
      final ledger = Ledger(db);
      await ledger.trade(
        sale: false,
        credit: false,
        lines: [TradeLine(p, 4, 100)],
      );
      final a = await ledger.trade(
        sale: true,
        credit: false,
        lines: [TradeLine(p, 1, 150)],
      );
      final b = await ledger.trade(
        sale: true,
        credit: false,
        lines: [TradeLine(p, 1, 150)],
      );
      await db.update(
        'documents',
        {'created': '2027-01-02T03:00:00.000Z'},
        where: 'id=?',
        whereArgs: [a],
      );
      await db.update(
        'documents',
        {'created': '2027-01-01T03:00:00.000Z'},
        where: 'id=?',
        whereArgs: [b],
      );
      final rows = await ledger.tradeDocuments(true);
      expect(rows.map((r) => r['id']), [a, b]);
      final date = recordDate(rows.first['created']).split(' ').first;
      expect(
        searchBusinessRows(
          rows,
          date,
          inventory: false,
          trade: true,
        ).single['id'],
        a,
      );
      expect(recordDate(null), 'Date not recorded');
      expect(recordDate('invalid'), 'Date not recorded');
    } finally {
      await db.close();
    }
  });
}
