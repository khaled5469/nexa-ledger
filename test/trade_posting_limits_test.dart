import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  const half = 4500000000000000;
  const limit = 9000000000000000;
  Future<Map<String, List<Map<String, Object?>>>> snapshot(Database db) async =>
      {
        for (final table in [
          'products',
          'documents',
          'document_lines',
          'journal'
        ])
          table: await db.query(table, orderBy: 'id')
      };

  test(
      'a sale with small selling total but excess combined carrying cost rolls back every posting and remains restorable',
      () async {
    final dir = await Directory.systemTemp.createTemp('trade-cost-limit');
    final path = '${dir.path}/source.db';
    final db = await makeTradeDb(path);
    final target = await makeTradeDb(inMemoryDatabasePath);
    try {
      final p = await db
          .insert('products', {'sku': 'P', 'name': 'Fixture P', 'price': 1});
      final q = await db
          .insert('products', {'sku': 'Q', 'name': 'Fixture Q', 'price': 1});
      final ledger = Ledger(db);
      await ledger.postOpening(OpeningPlan([
        OpeningEntry(OpeningKind.inventory, half, entityId: p, qty: 1),
        OpeningEntry(OpeningKind.inventory, half, entityId: q, qty: 1),
      ], 'Synthetic opening'));
      await ledger
          .trade(sale: false, credit: false, lines: [TradeLine(p, 1, 1)]);
      final before = await snapshot(db);
      await expectLater(
          ledger.trade(
              sale: true,
              credit: false,
              lines: [TradeLine(p, 2, 1), TradeLine(q, 1, 1)]),
          throwsA(isA<StateError>().having((e) => e.message, 'message',
              contains('Transaction cost exceeds'))));
      expect(await snapshot(db), before);
      // Split the genuinely separate transactions rather than violating the
      // journal per-entry limit. Both remain auditable and restorable.
      await ledger
          .trade(sale: true, credit: false, lines: [TradeLine(p, 2, 1)]);
      await ledger
          .trade(sale: true, credit: false, lines: [TradeLine(q, 1, 1)]);
      final backup =
          await RestoreSnapshot.read(path, factory: databaseFactoryFfi);
      await backup.replace(target);
      expect(await snapshot(target), await snapshot(db));
    } finally {
      await target.close();
      await db.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'combined carrying cost exactly at supported limit is accepted, including zero-cost stock',
      () async {
    final dir = await Directory.systemTemp.createTemp('trade-cost-boundary');
    final path = '${dir.path}/source.db';
    final db = await makeTradeDb(path);
    try {
      final p = await db
          .insert('products', {'sku': 'P', 'name': 'Fixture P', 'price': 1});
      final q = await db
          .insert('products', {'sku': 'Q', 'name': 'Fixture Q', 'price': 1});
      final z = await db
          .insert('products', {'sku': 'Z', 'name': 'Fixture Z', 'price': 1});
      final ledger = Ledger(db);
      await ledger.postOpening(OpeningPlan([
        OpeningEntry(OpeningKind.inventory, half, entityId: p, qty: 1),
        OpeningEntry(OpeningKind.inventory, half, entityId: q, qty: 1),
        OpeningEntry(OpeningKind.inventory, 0, entityId: z, qty: 1),
      ], 'Synthetic opening'));
      final id = await ledger.trade(
          sale: true,
          credit: false,
          lines: [TradeLine(p, 1, 1), TradeLine(q, 1, 1), TradeLine(z, 1, 1)]);
      final journal = await db.query('journal',
          where: 'document_id=? AND account=?', whereArgs: [id, '5000']);
      expect(journal.single['debit'], limit);
      expect(
          (await db.query('products'))
              .every((r) => r['qty'] == 0 && r['stock_value'] == 0),
          true);
      await RestoreSnapshot.read(path, factory: databaseFactoryFfi);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'trade freezes caller basket before async transaction and rejects damaged stock',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final p = await db
          .insert('products', {'sku': 'P', 'name': 'Fixture P', 'price': 100});
      final ledger = Ledger(db);
      final basket = [TradeLine(p, 1, 100)];
      final future = ledger.trade(sale: false, credit: false, lines: basket);
      basket[0] = TradeLine(p, 100, 100);
      final id = await future;
      final doc =
          (await db.query('documents', where: 'id=?', whereArgs: [id])).single;
      expect(doc['total'], 100);
      expect((await db.query('products')).single['qty'], 1);
      // Deliberately corrupt only test data to model a bad local row.
      await db.update('products', {'qty': 0, 'stock_value': 100});
      final before = await snapshot(db);
      await expectLater(
          ledger
              .trade(sale: false, credit: false, lines: [TradeLine(p, 1, 100)]),
          throwsStateError);
      expect(await snapshot(db), before);
    } finally {
      await db.close();
    }
  });
}
