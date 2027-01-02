import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/account_history_export.dart';
import 'package:nexaledger/account_ledger.dart';
import 'package:nexaledger/accounting.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/report_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  test(
      'exact chronological account CSV includes opening, all movement, closing and escaped text',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final l = Ledger(db);
      final before = await l.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10001,
          memo: 'Opening fixture');
      await db.update('documents',
          {'created': DateTime(2026, 11, 30, 12).toUtc().toIso8601String()},
          where: 'id=?', whereArgs: [before]);
      for (var i = 0; i < 52; i++) {
        final id = await l.recordCash(
            operation: CashOperation.expense,
            amount: 101,
            memo: i == 0 ? '=unsafe, "quoted"' : 'Fixture expense');
        await db.update(
            'documents',
            {
              'created':
                  DateTime(2026, 12, 1, 12, 0, i).toUtc().toIso8601String()
            },
            where: 'id=?',
            whereArgs: [id]);
      }
      final after = await l.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 555,
          memo: 'Outside range');
      await db.update('documents',
          {'created': DateTime(2027, 1, 1, 12).toUtc().toIso8601String()},
          where: 'id=?', whereArgs: [after]);
      final range = ReportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 31));
      final h = await loadAccountHistory(db, '1000', range: range);
      expect(h.opening, BigInt.from(10001));
      expect(h.credit, BigInt.from(5252));
      expect(h.closing, BigInt.from(4749));
      expect(h.entries.length, 52);
      final rowsBefore = await db.query('journal');
      var calls = 0;
      await shareAccountHistoryCsv(db, '1000', h, range: range,
          shareBytes: (bytes, name, subject) async {
        calls++;
        final csv = utf8.decode(bytes);
        expect(name, 'NexaLedger-account-ledger.csv');
        expect(subject, contains('private'));
        expect(csv.split('\r\n').where((e) => e.startsWith('"Posting"')).length,
            52);
        expect(csv, contains('"Opening balance"'));
        expect(csv, contains('"Closing balance"'));
        expect(
            csv
                .split('\r\n')
                .firstWhere((e) => e.startsWith('"Opening balance"'))
                .endsWith(',,,100.01'),
            true);
        expect(
            csv
                .split('\r\n')
                .firstWhere((e) => e.startsWith('"Closing balance"'))
                .endsWith(',,,47.49'),
            true);
        expect(csv, contains('"\'=unsafe, ""quoted"""'));
        expect(csv, isNot(contains('Opening fixture')));
        expect(csv, isNot(contains('Outside range')));
        expect(csv.indexOf('unsafe'), lessThan(csv.indexOf('Fixture expense')));
      });
      expect(calls, 1);
      expect(await db.query('journal'), rowsBefore);
    } finally {
      await db.close();
    }
  });

  test(
      'stale memos, changed opening balances, hidden unbalanced journal and departed review are never shared',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final l = Ledger(db);
      final id = await l.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10001,
          memo: 'Synthetic capital');
      final h = await loadAccountHistory(db, '1000');
      var calls = 0;
      Future<void> share(Uint8List b, String n, String s) async {
        calls++;
      }

      await db.update('documents', {'memo': 'Changed memo'},
          where: 'id=?', whereArgs: [id]);
      await expectLater(
          shareAccountHistoryCsv(db, '1000', h, shareBytes: share),
          throwsStateError);
      final current = await loadAccountHistory(db, '1000');
      await shareAccountHistoryCsv(db, '1000', current,
          shareBytes: share, stillHere: () => false);
      // Unbalanced counterpart even though selected account's visible history is unchanged.
      await db.update('journal', {'credit': 10000},
          where: 'document_id=? AND account=?', whereArgs: [id, '3000']);
      await expectLater(
          shareAccountHistoryCsv(db, '1000', current, shareBytes: share),
          throwsStateError);
      expect(calls, 0);
    } finally {
      await db.close();
    }
  });

  test(
      'changing dated opening balance prevents export even when selected postings are identical',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final l = Ledger(db);
      final prior = await l.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10000,
          memo: 'Prior');
      await db.update('documents',
          {'created': DateTime(2026, 11, 1).toUtc().toIso8601String()},
          where: 'id=?', whereArgs: [prior]);
      final period = ReportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 31));
      final review = await loadAccountHistory(db, '1000', range: period);
      expect(review.entries, isEmpty);
      expect(review.opening, BigInt.from(10000));
      await db.update('journal', {'debit': 11000},
          where: 'document_id=? AND account=?', whereArgs: [prior, '1000']);
      await db.update('journal', {'credit': 11000},
          where: 'document_id=? AND account=?', whereArgs: [prior, '3000']);
      final snapshot =
          await loadAccountExportSnapshot(db, '1000', range: period);
      expect(snapshot.balanced, isTrue);
      expect(snapshot.history.opening, BigInt.from(11000));
      var shares = 0;
      await expectLater(
          shareAccountHistoryCsv(db, '1000', review, range: period,
              shareBytes: (_, __, ___) async {
            shares++;
          }),
          throwsStateError);
      expect(shares, 0);
    } finally {
      await db.close();
    }
  });

  test('closing debit/credit signed decimals and invalid projection rejection',
      () {
    final h = AccountHistory(
        opening: BigInt.zero,
        debit: BigInt.zero,
        credit: BigInt.from(123),
        entries: [
          AccountPosting(
              documentId: 1,
              date: DateTime(2027, 1, 1),
              kind: 'capital',
              memo: 'Synthetic',
              party: null,
              debit: BigInt.zero,
              credit: BigInt.from(123),
              running: BigInt.from(-123))
        ]);
    expect(utf8.decode(buildAccountHistoryCsv('3000', h)),
        contains('0.00,1.23,-1.23'));
    final bad = AccountHistory(
        opening: BigInt.zero,
        debit: BigInt.zero,
        credit: BigInt.from(123),
        entries: []);
    expect(() => buildAccountHistoryCsv('3000', bad), throwsStateError);
    final empty = AccountHistory(
        opening: BigInt.from(100),
        debit: BigInt.zero,
        credit: BigInt.zero,
        entries: []);
    final range = ReportRange(DateTime(2027, 1, 1), DateTime(2027, 1, 31));
    expect(utf8.decode(buildAccountHistoryCsv('1000', empty, range: range)),
        contains(',,,1.00'));
  });

  testWidgets(
      '320px date-filtered account ledger export review cancel and share',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    await tester.runAsync(() async {
      db = await makeTradeDb(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate);
      await MasterData(db).createCompany('Synthetic shop');
      await Ledger(db).recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10001,
          memo: 'Synthetic opening');
    });
    var shares = 0;
    Future<void> flush() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
      }
    }

    try {
      await tester.pumpWidget(MaterialApp(
          home: AccountHistoryPage(
              db: db,
              code: '1000',
              shareBytes: (bytes, name, subject) async {
                shares++;
                expect(utf8.decode(bytes), contains('100.01'));
              })));
      await flush();
      await tester.tap(find.text('This month'));
      await flush();
      final export = find.byTooltip('Export account ledger CSV');
      expect(export, findsOneWidget);
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(find.text('Share account ledger CSV?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await flush();
      expect(shares, 0);
      await tester.tap(export);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share CSV'));
      await flush();
      expect(shares, 1);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.runAsync(() => db.close());
    }
  });
}
