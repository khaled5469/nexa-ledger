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
                await migrateStockCounts(db);
                if (version >= 6) await migrateOpeningBalances(db);
                if (version >= 7) await migrateSettlementReversals(db);
                if (version >= 8) await migrateTradeReversals(db);
              },
              onUpgrade: (db, old, next) async {
                if (old < 6 && next>=6) await migrateOpeningBalances(db);
                if (old < 7 && next>=7) await migrateSettlementReversals(db);
                if (old < 8 && next>=8) await migrateTradeReversals(db);
              }));
  test(
      'atomic cash/party/stock opening, exact residual cost, no revenue or cash movement from setup',
      () async {
    final db = await make(inMemoryDatabasePath, 8);
    try {
      final p = await db
          .insert('products', {'sku': 'A', 'name': 'Sample', 'price': 1000});
      final c =
          await db.insert('parties', {'kind': 'customer', 'name': 'Buyer'});
      final s =
          await db.insert('parties', {'kind': 'supplier', 'name': 'Vendor'});
      final ledger = Ledger(db);
      final plan = OpeningPlan([
        const OpeningEntry(OpeningKind.cash, 10000),
        OpeningEntry(OpeningKind.receivable, 3300, entityId: c),
        OpeningEntry(OpeningKind.payable, 2200, entityId: s),
        OpeningEntry(OpeningKind.inventory, 1001, entityId: p, qty: 3)
      ], 'Verified sample balances');
      expect(plan.equity, BigInt.from(12101));
      expect(await ledger.canPostOpening(), isTrue);
      expect(await ledger.postOpening(plan), hasLength(4));
      final report = await loadReport(db, null);
      expect(report.closing.balance('1000'), BigInt.from(10000));
      expect(report.openingSetupCash, BigInt.from(10000));
      expect(report.cashMovement, BigInt.zero);
      expect(report.closing.equity, BigInt.from(12101));
      expect(report.closing.operatingResult, BigInt.zero);
      expect(report.closing.assets,
          report.closing.liabilities + report.closing.equity);
      expect(report.closing.debits, report.closing.credits);
      expect(await ledger.canPostOpening(), isFalse);
      expect((await db.query('products')).single['stock_value'], 1001);
      await expectLater(ledger.postOpening(plan), throwsStateError);
      await expectLater(
          ledger.settle(partyId: c, amount: 3301), throwsStateError);
      await ledger.settle(partyId: c, amount: 1000);
      await ledger.settle(partyId: s, amount: 500);
      expect(
          (await ledger.statement(c)).map((r) => partyBalanceChange(r, true)),
          [BigInt.from(3300), BigInt.from(-1000)]);
      await ledger
          .trade(sale: true, credit: false, lines: [TradeLine(p, 1, 1000)]);
      expect((await db.query('products')).single['stock_value'], 668);
      final after = await loadReport(db, null);
      expect(after.cashMovement, BigInt.from(1500));
      expect(after.openingSetupCash, BigInt.from(10000));
      expect(after.period.operatingResult, BigInt.from(667));
    } finally {
      await db.close();
    }
  });
  test(
      'malformed duplicate, wrong party, partial failure, and stale posting reject',
      () async {
    final db = await make(inMemoryDatabasePath, 8);
    try {
      final p = await db
          .insert('products', {'sku': 'A', 'name': 'Sample', 'price': 1000});
      final s =
          await db.insert('parties', {'kind': 'supplier', 'name': 'Vendor'});
      final ledger = Ledger(db);
      expect(
          () => OpeningPlan([
                const OpeningEntry(OpeningKind.cash, 1),
                const OpeningEntry(OpeningKind.cash, 2)
              ], 'Duplicate'),
          throwsArgumentError);
      expect(
          () => OpeningPlan(
              [OpeningEntry(OpeningKind.inventory, 10, entityId: p, qty: 0)],
              'Missing qty'),
          throwsArgumentError);
      final wrong = OpeningPlan([
        const OpeningEntry(OpeningKind.cash, 20),
        OpeningEntry(OpeningKind.receivable, 40, entityId: s)
      ], 'Wrong party');
      await expectLater(ledger.postOpening(wrong), throwsStateError);
      expect(await db.query('documents'), isEmpty);
      final plan = OpeningPlan([
        OpeningEntry(OpeningKind.inventory, 1001, entityId: p, qty: 3),
        const OpeningEntry(OpeningKind.cash, 1000)
      ], 'Rollback');
      await db.execute(
          "CREATE TRIGGER fail_cash BEFORE INSERT ON journal WHEN NEW.account='1000' BEGIN SELECT RAISE(ABORT,'synthetic failure'); END");
      await expectLater(
          ledger.postOpening(plan), throwsA(isA<DatabaseException>()));
      expect(await db.query('opening_stock'), isEmpty);
      expect(await db.query('journal'), isEmpty);
      expect(await db.query('documents'), isEmpty);
      expect((await db.query('products')).single['qty'], 0);
      await db.execute('DROP TRIGGER fail_cash');
      await ledger.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 100,
          memo: 'Already active');
      await expectLater(ledger.postOpening(plan), throwsStateError);
    } finally {
      await db.close();
    }
  });
  test(
      'v5 upgrade preserves posted ledger and v6 roundtrip exact opening, rejects tampered stock/party',
      () async {
    final dir = await Directory.systemTemp.createTemp('nexa-opening-');
    final oldPath = '${dir.path}/v5.db', old = await make(oldPath, 5);
    await Ledger(old).recordCash(
        operation: CashOperation.ownerContribution,
        amount: 999,
        memo: 'Before migration');
    final prior = await old.query('documents');
    await old.close();
    final migrated = await make(oldPath, 6);
    try {
      expect(await migrated.query('documents'), prior);
      expect(await migrated.query('opening_stock'), isEmpty);
      expect(await Ledger(migrated).canPostOpening(), isFalse);
    } finally {
      await migrated.close();
    }
    final path = '${dir.path}/source.db', db = await make(path, 6);
    try {
      await db.insert('company', {'id': 1, 'name': 'Sample'});
      final p = await db
          .insert('products', {'sku': 'A', 'name': 'Example', 'price': 1000});
      final c =
          await db.insert('parties', {'kind': 'customer', 'name': 'Buyer'});
      final ledger = Ledger(db);
      await ledger.postOpening(OpeningPlan([
        OpeningEntry(OpeningKind.inventory, 11, entityId: p, qty: 3),
        OpeningEntry(OpeningKind.receivable, 150, entityId: c)
      ], 'Starting records'));
      await ledger.settle(partyId: c, amount: 100);
      await ledger
          .trade(sale: true, credit: false, lines: [TradeLine(p, 1, 90)]);
      final snapshot =
          await RestoreSnapshot.read(path, factory: databaseFactoryFfi);
      final live = await make('${dir.path}/restored.db', 8);
      try {
        await snapshot.replace(live);
        expect(
            await live.query('opening_stock'), await db.query('opening_stock'));
        expect(await live.query('products'), await db.query('products'));
        expect(await live.query('documents'), await db.query('documents'));
        expect(await live.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        await live.close();
      }
      await db.update('opening_stock', {'qty': 4});
      await expectLater(RestoreSnapshot.read(path, factory: databaseFactoryFfi),
          throwsFormatException);
      await db.update('opening_stock', {'qty': 3});
      await db.update('documents', {'total': 10},
          where: "kind='opening_receivable'");
      await expectLater(RestoreSnapshot.read(path, factory: databaseFactoryFfi),
          throwsFormatException);
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
  test('zero carrying value stock is supported without invented journal',
      () async {
    final db = await make(inMemoryDatabasePath, 8);
    try {
      final p = await db
          .insert('products', {'sku': 'FREE', 'name': 'Sample', 'price': 1000});
      await Ledger(db).postOpening(OpeningPlan(
          [OpeningEntry(OpeningKind.inventory, 0, entityId: p, qty: 3)],
          'Verified no acquisition cost'));
      expect(await db.query('journal'), isEmpty);
      expect((await db.query('products')).single['qty'], 3);
      expect((await db.query('opening_stock')).single['value'], 0);
    } finally {
      await db.close();
    }
  });
}
