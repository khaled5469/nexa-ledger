import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  Future<Database> make(String path, int version) =>
      databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: version,
          singleInstance: false,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE company(id INTEGER PRIMARY KEY CHECK(id=1),name TEXT NOT NULL)',
            );
            await migrateLedger(db);
            await migrateCashOperations(db);
            await migrateCashReversals(db);
            await migrateStockCounts(db);
            await migrateOpeningBalances(db);
            if (version >= 7) await migrateSettlementReversals(db);
            if (version >= 8) await migrateTradeReversals(db);
          },
          onUpgrade: (db, old, next) async {
            if (old < 7 && next >= 7) await migrateSettlementReversals(db);
            if (old < 8 && next >= 8) await migrateTradeReversals(db);
          },
        ),
      );
  Future<(int, int, int)> fixture(Database db) async {
    final c = await db.insert('parties', {
      'kind': 'customer',
      'name': 'Sample customer',
    });
    final s = await db.insert('parties', {
      'kind': 'supplier',
      'name': 'Sample supplier',
    });
    final p = await db.insert('products', {
      'sku': 'SAMPLE',
      'name': 'Sample product',
      'price': 1500,
    });
    await Ledger(db).postOpening(
      OpeningPlan([
        OpeningEntry(OpeningKind.receivable, 5000, entityId: c),
        OpeningEntry(OpeningKind.payable, 3000, entityId: s),
        OpeningEntry(OpeningKind.inventory, 2500, entityId: p, qty: 5),
        const OpeningEntry(OpeningKind.cash, 10000),
      ], 'Sample initial balances'),
    );
    return (c, s, p);
  }

  Future<BigInt> outstanding(Ledger l, int party, bool customer) async =>
      (await l.statement(party)).fold<BigInt>(
          BigInt.zero, (s, r) => s + partyBalanceChange(r, customer));
  test(
      'receipt and supplier payment reversed exactly; stock, equity and operating result unchanged; original preserved',
      () async {
    final db = await make(inMemoryDatabasePath, 8);
    try {
      final (c, s, p) = await fixture(db);
      final l = Ledger(db);
      final receipt = await l.settle(partyId: c, amount: 2000),
          payment = await l.settle(partyId: s, amount: 1000);
      final stock = await db.query('products', where: 'id=?', whereArgs: [p]),
          original = (await db.query(
            'documents',
            where: 'id=?',
            whereArgs: [receipt],
          ))
              .single;
      final before = await loadReport(db, null);
      expect(await outstanding(l, c, true), BigInt.from(3000));
      expect(await outstanding(l, s, false), BigInt.from(2000));
      final r = await l.reverseSettlement(
        partyId: c,
        originalId: receipt,
        expectedAmount: 2000,
        reason: 'Incorrect receipt',
      );
      final v = await l.reverseSettlement(
        partyId: s,
        originalId: payment,
        expectedAmount: 1000,
        reason: 'Payment cancelled',
      );
      expect(await outstanding(l, c, true), BigInt.from(5000));
      expect(await outstanding(l, s, false), BigInt.from(3000));
      final after = await loadReport(db, null);
      expect(
        after.closing.balance('1000'),
        before.closing.balance('1000') - BigInt.from(1000),
      );
      expect(after.closing.balance('1100'), BigInt.from(5000));
      expect(after.closing.balance('2000'), BigInt.from(-3000));
      expect(after.closing.operatingResult, before.closing.operatingResult);
      expect(after.closing.equity, before.closing.equity);
      expect(after.closing.debits, after.closing.credits);
      expect(await db.query('products', where: 'id=?', whereArgs: [p]), stock);
      expect(
        (await db.query(
          'documents',
          where: 'id=?',
          whereArgs: [receipt],
        ))
            .single,
        original,
      );
      expect((await l.statement(c)).last['reverses_id'], receipt);
      expect(
        (await l.statement(c))
            .firstWhere((row) => row['id'] == receipt)['reversed_by'],
        r,
      );
      for (final (beforeId, afterId) in [(receipt, r), (payment, v)]) {
        final a = await db.query(
              'journal',
              where: 'document_id=?',
              whereArgs: [beforeId],
              orderBy: 'account',
            ),
            b = await db.query(
              'journal',
              where: 'document_id=?',
              whereArgs: [afterId],
              orderBy: 'account',
            );
        expect(a.length, 2);
        expect(b.length, 2);
        for (var i = 0; i < 2; i++) {
          expect(b[i]['account'], a[i]['account']);
          expect(b[i]['debit'], a[i]['credit']);
          expect(b[i]['credit'], a[i]['debit']);
        }
      }
      await expectLater(
        l.reverseSettlement(
          partyId: c,
          originalId: receipt,
          expectedAmount: 2000,
          reason: 'Duplicate',
        ),
        throwsStateError,
      );
      await expectLater(
        l.reverseSettlement(
          partyId: c,
          originalId: r,
          expectedAmount: 2000,
          reason: 'Reversal of reversal',
        ),
        throwsStateError,
      );
      await l.settle(partyId: c, amount: 5000);
      expect(await outstanding(l, c, true), BigInt.zero);
    } finally {
      await db.close();
    }
  });
  test(
      'wrong party/stale/invalid original/empty reason reject; transaction rollback on journal failure',
      () async {
    final db = await make(inMemoryDatabasePath, 8);
    try {
      final (c, s, _) = await fixture(db);
      final l = Ledger(db);
      final receipt = await l.settle(partyId: c, amount: 1200);
      final prior = await db.query('documents'),
          entries = await db.query('journal');
      await expectLater(
        l.reverseSettlement(
          partyId: s,
          originalId: receipt,
          expectedAmount: 1200,
          reason: 'Wrong party',
        ),
        throwsStateError,
      );
      await expectLater(
        l.reverseSettlement(
          partyId: c,
          originalId: receipt,
          expectedAmount: 1000,
          reason: 'Stale amount',
        ),
        throwsStateError,
      );
      await expectLater(
        l.reverseSettlement(
          partyId: c,
          originalId: receipt,
          expectedAmount: 1200,
          reason: '  ',
        ),
        throwsArgumentError,
      );
      await db.execute(
        "CREATE TRIGGER fail_reversal BEFORE INSERT ON journal BEGIN SELECT RAISE(ABORT,'synthetic failure'); END",
      );
      await expectLater(
        l.reverseSettlement(
          partyId: c,
          originalId: receipt,
          expectedAmount: 1200,
          reason: 'Rollback',
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.query('documents'), prior);
      expect(await db.query('journal'), entries);
      expect(await db.query('settlement_reversals'), isEmpty);
      await db.execute('DROP TRIGGER fail_reversal');
      await db.update(
        'journal',
        {'debit': 1199},
        where: 'document_id=? AND account=?',
        whereArgs: [receipt, '1000'],
      );
      await expectLater(
        l.reverseSettlement(
          partyId: c,
          originalId: receipt,
          expectedAmount: 1200,
          reason: 'Corrupt original',
        ),
        throwsStateError,
      );
      expect(await db.query('documents'), prior);
      expect(await db.query('settlement_reversals'), isEmpty);
    } finally {
      await db.close();
    }
  });
  test(
      'v6 migration preserves original settlements, v7 backup validates links and exact journal',
      () async {
    final dir = await Directory.systemTemp.createTemp('nexa-settlement-'),
        path = '${dir.path}/source.db';
    final old = await make(path, 6);
    final (c, s, _) = await fixture(old);
    await old.insert('company', {'id': 1, 'name': 'Sample'});
    final receipt = await Ledger(old).settle(partyId: c, amount: 1200),
        payment = await Ledger(old).settle(partyId: s, amount: 1000);
    final prior = await old.query('documents');
    await old.close();
    final db = await make(path, 7);
    try {
      expect(await db.query('documents'), prior);
      expect(await db.query('settlement_reversals'), isEmpty);
      final l = Ledger(db),
          r = await l.reverseSettlement(
            partyId: c,
            originalId: receipt,
            expectedAmount: 1200,
            reason: 'Sample error',
          ),
          v = await l.reverseSettlement(
            partyId: s,
            originalId: payment,
            expectedAmount: 1000,
            reason: 'Sample bank correction',
          );
      final snapshot = await RestoreSnapshot.read(
            path,
            factory: databaseFactoryFfi,
          ),
          live = await make('${dir.path}/live.db', 8);
      try {
        await snapshot.replace(live);
        expect(await live.query('documents'), await db.query('documents'));
        expect(
          await live.query('settlement_reversals'),
          await db.query('settlement_reversals'),
        );
        expect(await outstanding(Ledger(live), c, true), BigInt.from(5000));
        expect(await outstanding(Ledger(live), s, false), BigInt.from(3000));
        expect(await live.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        await live.close();
      }
      await db.delete('settlement_reversals', where: 'id=?', whereArgs: [r]);
      await expectLater(
        RestoreSnapshot.read(path, factory: databaseFactoryFfi),
        throwsFormatException,
      );
      await db.insert('settlement_reversals', {
        'id': r,
        'original_id': receipt,
      });
      await db.update(
        'documents',
        {'party_id': c},
        where: 'id=?',
        whereArgs: [v],
      );
      await expectLater(
        RestoreSnapshot.read(path, factory: databaseFactoryFfi),
        throwsFormatException,
      );
      await db.update(
        'documents',
        {'party_id': s},
        where: 'id=?',
        whereArgs: [v],
      );
      await db.insert('journal', {
        'document_id': r,
        'account': '1100',
        'debit': 1200,
        'credit': 0,
      });
      await db.insert('journal', {
        'document_id': r,
        'account': '1100',
        'debit': 0,
        'credit': 1200,
      });
      await expectLater(
        RestoreSnapshot.read(path, factory: databaseFactoryFfi),
        throwsFormatException,
      );
    } finally {
      await db.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'later period reversal corrects current cash without rewriting earlier reports',
      () async {
    final db = await make(inMemoryDatabasePath, 8);
    try {
      final (c, _, _) = await fixture(db);
      final l = Ledger(db),
          receipt = await Ledger(db).settle(partyId: c, amount: 1200);
      final now = DateTime.now(), prior = DateTime(now.year, now.month - 1, 10);
      await db
          .update('documents', {'created': prior.toUtc().toIso8601String()});
      final earlier = await loadReport(db, ReportRange.month(prior));
      expect(earlier.cashMovement, BigInt.from(1200));
      await l.reverseSettlement(
          partyId: c,
          originalId: receipt,
          expectedAmount: 1200,
          reason: 'Correction in next period');
      final after = await loadReport(db, ReportRange.month(prior)),
          current = await loadReport(db, ReportRange.month(now));
      expect(after.cashMovement, earlier.cashMovement);
      expect(after.closing.balance('1100'), BigInt.from(3800));
      expect(current.cashMovement, BigInt.from(-1200));
      expect(current.closing.balance('1100'), BigInt.from(5000));
      expect(current.period.operatingResult, BigInt.zero);
    } finally {
      await db.close();
    }
  });
}
