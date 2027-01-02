import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nexaledger/agriculture_demo.dart';
import 'package:nexaledger/agriculture_demo_save.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/accounting.dart';
import 'package:nexaledger/account_ledger.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/manual_journal.dart';
import 'package:nexaledger/custom_accounts.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

const fixtureLines = [
  ManualJournalLine('6000', 1200, 0),
  ManualJournalLine('3100', 300, 0),
  ManualJournalLine('1000', 0, 1500),
];
Future<ManualJournalReview> prepare(
  Database db, {
  List<ManualJournalLine> lines = fixtureLines,
}) =>
    ManualJournalReview.prepare(
      db,
      date: DateTime(2026, 11, 25),
      memo: 'Synthetic compound posting',
      lines: lines,
    );
Future<ManualJournalReview> reversal(
  Database db,
  int id,
  ManualJournalReview original,
) =>
    ManualJournalReview.prepareReversal(
      db,
      originalId: id,
      reason: 'Fixture correction',
      expectedDate: original.date,
      expectedMemo: original.memo,
      expectedLines: original.lines,
    );
void main() {
  sqfliteFfiInit();
  test(
      'compound journal exact date, report cash and expense, one full reversal, original immutable',
      () async {
    final db = await openNexaDatabase(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    try {
      await db.insert('company', {'id': 1, 'name': 'Synthetic'});
      final plan = await prepare(db), id = await plan.post();
      expect(plan.total, 1500);
      expect((await loadJournalDocument(db, id)).date.toLocal().day, 25);
      final original = await db.query('documents'),
          journal = await db.query('journal');
      final report = await loadReport(
        db,
        ReportRange(DateTime(2026, 11, 1), DateTime(2026, 11, 30)),
      );
      expect(report.cashPaid, BigInt.from(1500));
      expect(report.period.balance('6000'), BigInt.from(1200));
      expect(report.period.balance('1100'), BigInt.zero);
      expect(report.period.balance('1200'), BigInt.zero);
      expect(report.period.balance('2000'), BigInt.zero);
      expect(report.period.balance('4000'), BigInt.zero);
      final rev = await reversal(db, id, plan), corrected = await rev.post();
      expect(
        (await db.query('documents', where: 'id=?', whereArgs: [id])),
        original,
      );
      expect(
        (await db.query('journal', where: 'document_id=?', whereArgs: [id])),
        journal,
      );
      expect((await loadJournalDocument(db, id)).reversedByDate, isNotNull);
      expect(
        (await loadJournalDocument(db, corrected)).originalDate,
        plan.date,
      );
      expect(
        (await loadLedgerAccountOverview(db))
            .accounts
            .every((a) => a.net == BigInt.zero),
        isTrue,
      );
      await expectLater(reversal(db, id, plan), throwsStateError);
      await expectLater(rev.post(), throwsStateError);
      expect(await db.query('document_lines'), isEmpty);
    } finally {
      await db.close();
    }
  });
  test(
    'noncash expense funded by owner changes expenses and equity only',
    () async {
      final db = await openNexaDatabase(
        inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      try {
        await db.insert('company', {'id': 1, 'name': 'Synthetic'});
        final review = await prepare(
          db,
          lines: [
            const ManualJournalLine('6000', 200, 0),
            const ManualJournalLine('3000', 0, 200),
          ],
        );
        await review.post();
        final report = await loadReport(db, null);
        expect(report.cashPaid, BigInt.zero);
        expect(report.cashReceived, BigInt.zero);
        expect(report.period.balance('6000'), BigInt.from(200));
        expect(report.period.balance('3000'), BigInt.from(-200));
        expect(report.period.reconciles, isTrue);
      } finally {
        await db.close();
      }
    },
  );
  test(
      'unbalanced, duplicate, protected, fake, zero, over-limit and changed review reject atomically',
      () async {
    final db = await openNexaDatabase(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    try {
      await db.insert('company', {'id': 1, 'name': 'Synthetic'});
      for (final lines in [
        [
          const ManualJournalLine('1000', 1, 0),
          const ManualJournalLine('6000', 0, 2),
        ],
        [
          const ManualJournalLine('1000', 1, 0),
          const ManualJournalLine('1000', 0, 1),
        ],
        [
          const ManualJournalLine('1000', 0, 0),
          const ManualJournalLine('6000', 0, 0),
        ],
        [
          const ManualJournalLine('1000', 1, 1),
          const ManualJournalLine('6000', 0, 1),
        ],
        [
          const ManualJournalLine('1000', manualJournalLimit + 1, 0),
          const ManualJournalLine('6000', 0, manualJournalLimit + 1),
        ],
        for (final account in [
          '1100',
          '1200',
          '2000',
          '4000',
          '5000',
          '6100',
          '9999',
        ])
          [
            ManualJournalLine(account, 1, 0),
            const ManualJournalLine('1000', 0, 1),
          ],
      ]) {
        await expectLater(prepare(db, lines: lines), throwsArgumentError);
      }
      expect(await db.query('documents'), isEmpty);
      final stale = await prepare(db),
          copy = fixtureLines.toList(),
          plan = await prepare(db, lines: copy);
      copy.clear();
      final id = await plan.post();
      await expectLater(stale.post(), throwsStateError);
      final reviewed = await reversal(db, id, plan);
      await db.update(
        'journal',
        {'debit': 1199},
        where: 'document_id=? AND account=?',
        whereArgs: [id, '6000'],
      );
      await expectLater(
        reviewed.post(),
        throwsA(anyOf(isA<StateError>(), isA<ArgumentError>())),
      );
      expect((await db.query('documents')).length, 1);
      expect(await db.query('manual_journal_reversals'), isEmpty);
    } finally {
      await db.close();
    }
  });
  test(
      'failure on second journal line rolls back document and successful first line',
      () async {
    final db = await openNexaDatabase(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    try {
      await db.insert('company', {'id': 1, 'name': 'Synthetic'});
      await db.execute(
        "CREATE TRIGGER fixture_abort BEFORE INSERT ON journal WHEN NEW.account='3100' BEGIN SELECT RAISE(ABORT,'fixture'); END",
      );
      final plan = await prepare(db);
      await expectLater(plan.post(), throwsA(isA<DatabaseException>()));
      expect(await db.query('documents'), isEmpty);
      expect(await db.query('journal'), isEmpty);
      await expectLater(plan.post(), throwsStateError);
    } finally {
      await db.close();
    }
  });
  test(
      'v11 migration and restore; v12 snapshot replay rejects protected tampering and mismatched reversal',
      () async {
    final dir = await Directory.systemTemp.createTemp('journal12');
    final path = '${dir.path}/legacy.db',
        backup = '${dir.path}/legacy-copy.db',
        newPath = '${dir.path}/current.db';
    final old = await makeTradeDb(path, version: 11);
    await old.insert('company', {'id': 1, 'name': 'Synthetic'});
    await Ledger(old).recordCash(
      operation: CashOperation.ownerContribution,
      amount: 9000,
      memo: 'Initial',
    );
    await old.execute('VACUUM INTO ?', [backup]);
    await old.close();
    final db = await openNexaDatabase(
      path,
      factory: databaseFactoryFfi,
      singleInstance: false,
    );
    final target = await openNexaDatabase(
      inMemoryDatabasePath,
      factory: databaseFactoryFfi,
      singleInstance: false,
    );
    try {
      expect(await db.getVersion(), 13);
      final legacy = await RestoreSnapshot.read(
        backup,
        factory: databaseFactoryFfi,
      );
      expect(legacy.version, 11);
      await legacy.replace(target);
      expect(await target.query('manual_journal_reversals'), isEmpty);
      expect((await target.query('documents')).single['total'], 9000);
      final plan = await prepare(db), id = await plan.post();
      final rev = await reversal(db, id, plan);
      await rev.post();
      await db.execute('VACUUM INTO ?', [newPath]);
      final snap = await RestoreSnapshot.read(
        newPath,
        factory: databaseFactoryFfi,
      );
      await snap.replace(target);
      for (final table in RestoreSnapshot.columns.keys) {
        expect(
          await target.query(table, orderBy: 'id'),
          await db.query(table, orderBy: 'id'),
        );
      }
      final source = snap.tables['journal']!.firstWhere(
        (r) => r['document_id'] == id && r['account'] == '6000',
      );
      source['account'] = '1100';
      expect(snap.validate, throwsFormatException);
      source['account'] = '6000';
      final correction = snap.tables['journal']!.firstWhere(
        (r) => r['document_id'] != id && r['account'] == '6000',
      );
      correction['account'] = '3000';
      expect(snap.validate, throwsFormatException);
    } finally {
      await db.close();
      await target.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'isolated Sri Lenggeng demo supports v11 legacy and v13 custom account journal save round-trip',
      () async {
    final dir = await Directory.systemTemp.createTemp('journal-demo12');
    final demo = await openAgricultureDemo(
      factory: databaseFactoryFfi,
      asOf: DateTime(2027, 1, 2),
    );
    try {
      final count = (await demo.query('documents')).length;
      final legacyPath = '${dir.path}/old.db';
      await demo.execute('VACUUM INTO ?', [legacyPath]);
      final old = await databaseFactoryFfi.openDatabase(
        legacyPath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      await old.execute('DROP TABLE manual_journal_reversals');
      await old.execute('DROP TABLE custom_expense_accounts');
      await old.setVersion(11);
      await old.close();
      final bytes = await File(legacyPath).readAsBytes(),
          oldSave = File('${dir.path}/old.nexademo');
      await oldSave.writeAsString(
        jsonEncode({
          'format': 'NEXALEDGER_AGRICULTURE_DEMO_ONLY',
          'version': 1,
          'company': agricultureDemoCompany,
          'sha256': sha256.convert(bytes).toString(),
          'sqlite': base64Encode(bytes),
        }),
      );
      await CustomExpenseChart(demo).create(code: 6001, name: 'Demo rent');
      final plan = await prepare(demo, lines: [
            const ManualJournalLine('6001', 100, 0),
            const ManualJournalLine('1000', 0, 100)
          ]),
          id = await plan.post();
      final reverse = await reversal(demo, id, plan);
      await reverse.post();
      final current = File('${dir.path}/new.nexademo');
      await writeAgricultureDemoSave(demo, current);
      await (await AgricultureDemoSave.read(
        oldSave.path,
        factory: databaseFactoryFfi,
      ))
          .replaceDemo(demo);
      expect(await demo.query('manual_journal_reversals'), isEmpty);
      expect(await demo.query('custom_expense_accounts'), isEmpty);
      expect((await demo.query('documents')).length, count);
      await (await AgricultureDemoSave.read(
        current.path,
        factory: databaseFactoryFfi,
      ))
          .replaceDemo(demo);
      expect((await demo.query('documents')).length, count + 2);
      expect((await demo.query('manual_journal_reversals')).length, 1);
      expect((await CustomExpenseChart(demo).load()).single.name, 'Demo rent');
      expect(isAgricultureDemo(demo), isTrue);
    } finally {
      await demo.close();
      await dir.delete(recursive: true);
    }
  });
  testWidgets(
    '320px actual Accounting entry, review cancel, post, journal detail and reverse',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Database db;
      await tester.runAsync(() async {
        db = await openNexaDatabase(
          inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        await db.insert('company', {'id': 1, 'name': 'Synthetic'});
      });
      Future<void> flush() async {
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pumpAndSettle();
        }
      }

      Future<void> reveal(Finder f) async {
        if (f.evaluate().isEmpty)
          await tester.scrollUntilVisible(
            f,
            100,
            scrollable: find.byType(Scrollable).first,
          );
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
      }

      Future<void> tap(Finder f) async {
        await reveal(f);
        await tester.tap(f);
        await flush();
      }

      final review = find.byKey(const Key('review-manual-journal'));
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: nexaTheme(Brightness.dark),
            home: AccountingPage(db: db),
          ),
        );
        await flush();
        await tap(find.byKey(const Key('new-manual-journal')));
        final memo = find.byKey(const Key('manual-memo'));
        await reveal(memo);
        await tester.enterText(memo, 'Fixture manual expense');
        await tester.pumpAndSettle();
        for (var i = 0; i < 2; i++) {
          final f = find.byKey(ValueKey('manual-amount-$i'));
          await reveal(f);
          await tester.enterText(f, '12.34');
          await tester.pumpAndSettle();
        }
        await tap(review);
        expect(find.text('Review journal'), findsWidgets);
        await tap(find.text('Cancel'));
        await tester.runAsync(
          () async => expect(await db.query('documents'), isEmpty),
        );
        await tap(review);
        await tap(find.byKey(const Key('confirm-manual-journal')));
        expect(find.byType(AccountingPage), findsOneWidget);
        await tap(find.byKey(const ValueKey('ledger-account-1000')));
        await tap(find.byKey(const ValueKey('ledger-posting-1')));
        await tap(find.byKey(const Key('reverse-manual-journal')));
        await tester.enterText(
          find.byKey(const Key('manual-reversal-reason')),
          'Fixture wrong entry',
        );
        await tester.pumpAndSettle();
        await tap(find.text('Review reversal'));
        await tap(find.byKey(const Key('confirm-manual-journal')));
        expect(find.byKey(const Key('reverse-manual-journal')), findsNothing);
        await tester.runAsync(() async {
          expect((await db.query('documents')).length, 2);
          expect((await db.query('manual_journal_reversals')).length, 1);
        });
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
