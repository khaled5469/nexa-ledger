import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/accounting.dart';
import 'package:nexaledger/account_ledger.dart';
import 'package:nexaledger/custom_accounts.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/dashboard.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/manual_journal.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/reports.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

Future<Database> fixture({DatabaseFactory? factory}) async {
  final db = await openNexaDatabase(inMemoryDatabasePath,
      factory: factory ?? databaseFactoryFfi, singleInstance: false);
  await db.insert('company', {'id': 1, 'name': 'Synthetic'});
  return db;
}

Future<ManualJournalReview> expense(Database db,
        {String code = '6001',
        String offset = '1000',
        int amount = 1234,
        DateTime? date}) =>
    ManualJournalReview.prepare(db,
        date: date ?? DateTime.now(),
        memo: 'Fixture expense',
        lines: [
          ManualJournalLine(code, amount, 0),
          ManualJournalLine(offset, 0, amount)
        ]);
void main() {
  sqfliteFfiInit();
  test(
      'custom name and code immutable, duplicate and stale reviews reject, archived history and exact reversal remain',
      () async {
    final db = await fixture();
    try {
      final chart = CustomExpenseChart(db),
          create = await CustomExpenseChart(db)
              .reviewCreate(code: 6001, name: '  Shop   rent  ');
      expect((await chart.load()), isEmpty);
      await create.post();
      await expectLater(create.post(), throwsStateError);
      final rent = (await chart.load()).single;
      expect(rent.name, 'Shop rent');
      expect(rent.code, '6001');
      await expectLater(
          chart.create(code: 6001, name: 'Utilities'), throwsStateError);
      await expectLater(
          chart.create(code: 6002, name: 'shop RENT'), throwsStateError);
      for (final code in [6000, 6100, 1000, 6999])
        await expectLater(
            chart.create(code: code, name: 'Other'), throwsArgumentError);
      await expectLater(
          chart.create(code: 6002, name: 'Cash'), throwsArgumentError);
      await expectLater(expense(db, code: '6002'), throwsArgumentError);
      final stale = await chart.reviewCreate(code: 6002, name: 'Utilities');
      await chart.create(code: 6003, name: 'Cleaning');
      await expectLater(stale.post(), throwsStateError);
      final journal = await expense(db),
          id = await journal.post(),
          before = await db.query('journal');
      final pending = await expense(db);
      await chart.setArchived(rent, true);
      await expectLater(pending.post(), throwsStateError);
      await expectLater(chart.setArchived(rent, false), throwsStateError);
      await expectLater(expense(db), throwsArgumentError);
      await expectLater(
          chart.create(code: 6002, name: 'SHOP RENT'), throwsStateError);
      final history = await loadAccountHistory(db, '6001');
      expect(history.custom?.archived, true);
      expect(history.closing, BigInt.from(1234));
      expect((await loadJournalDocument(db, id)).names['6001'], 'Shop rent');
      final reverse = await ManualJournalReview.prepareReversal(db,
          originalId: id,
          reason: 'Fixture correction',
          expectedDate: journal.date,
          expectedMemo: journal.memo,
          expectedLines: journal.lines);
      final correction = await reverse.post();
      expect(
          (await db.query('journal', where: 'document_id=?', whereArgs: [id])),
          before);
      expect((await loadJournalDocument(db, correction)).names['6001'],
          'Shop rent');
      expect((await loadAccountHistory(db, '6001')).closing, BigInt.zero);
      final archived = (await chart.load()).first;
      await chart.setArchived(archived, false);
      expect((await chart.load()).first.archived, false);
      await (await expense(db)).post();
    } finally {
      await db.close();
    }
  });
  test(
      'custom expenses roll up exactly with base and noncash; closed trend, dashboard and trial balance reconcile',
      () async {
    final db = await fixture();
    try {
      final chart = CustomExpenseChart(db);
      await chart.create(code: 6001, name: 'Rent');
      await chart.create(code: 6002, name: 'Utilities');
      final lastMonth = DateTime(2026, 12, 3), prior = DateTime(2026, 11, 2);
      await (await expense(db, date: prior, amount: 100)).post();
      await (await expense(db, date: lastMonth, amount: 1234)).post();
      await (await expense(db,
              code: '6002', offset: '3000', amount: 345, date: lastMonth))
          .post();
      await (await expense(db, code: '6000', amount: 100, date: lastMonth))
          .post();
      final r = await loadReport(
          db, ReportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 31)),
          performanceAsOf: DateTime(2027, 1, 2));
      expect(r.period.operatingExpenses, BigInt.from(1679));
      expect(r.period.operatingResult, BigInt.from(-1679));
      expect(r.cashPaid, BigInt.from(1334));
      expect(r.period.balance('6001'), BigInt.from(1234));
      expect(r.period.balance('6002'), BigInt.from(345));
      expect(r.closing.reconciles, true);
      expect(r.period.reconciles, true);
      expect(r.closedMonths.last.totals.operatingResult, BigInt.from(-1679));
      expect(r.closedMonths.last.totals.hasOperatingEntries, true);
      final d = await loadDashboard(db, now: DateTime(2026, 12, 31));
      expect(d.report.period.operatingResult, BigInt.from(-1679));
      final o = await loadLedgerAccountOverview(db);
      expect(o.balances, true);
      expect(o.accounts.singleWhere((a) => a.code == '6001').name, 'Rent');
      expect(o.accounts.length, accounts.length + 2);
      expect(await db.query('document_lines'), isEmpty);
      expect(await db.query('products'), isEmpty);
      expect(await db.query('parties'), isEmpty);
    } finally {
      await db.close();
    }
  });
  test(
      'v12 migration and restore, current backup exact, invalid category/missing definition/duplicate name fail without replacement',
      () async {
    final dir = await Directory.systemTemp.createTemp('custom13');
    final path = '${dir.path}/old.db',
        oldCopy = '${dir.path}/old-backup.db',
        newCopy = '${dir.path}/new.db';
    final old = await makeTradeDb(path, version: 12);
    await old.insert('company', {'id': 1, 'name': 'Synthetic'});
    await (await expense(old, code: '6000')).post();
    await old.execute('VACUUM INTO ?', [oldCopy]);
    await old.close();
    final db = await openNexaDatabase(path,
            factory: databaseFactoryFfi, singleInstance: false),
        target = await fixture();
    try {
      expect(await db.getVersion(), 13);
      expect(await CustomExpenseChart(db).load(), isEmpty);
      final legacy =
          await RestoreSnapshot.read(oldCopy, factory: databaseFactoryFfi);
      expect(legacy.version, 12);
      await legacy.replace(target);
      expect(await target.query('custom_expense_accounts'), isEmpty);
      final chart = CustomExpenseChart(db);
      await chart.create(code: 6001, name: 'Rent');
      await chart.create(code: 6002, name: 'Power');
      await (await expense(db)).post();
      await chart.setArchived((await chart.load()).first, true);
      await db.execute('VACUUM INTO ?', [newCopy]);
      final snap =
          await RestoreSnapshot.read(newCopy, factory: databaseFactoryFfi);
      await snap.replace(target);
      final before = {
        for (final t in RestoreSnapshot.columns.keys)
          t: await target.query(t, orderBy: 'id')
      };
      for (final t in RestoreSnapshot.columns.keys)
        expect(before[t], await db.query(t, orderBy: 'id'));
      final a = snap.tables['custom_expense_accounts']!.first;
      a['account_group'] = 'asset';
      await expectLater(snap.replace(target), throwsFormatException);
      a['account_group'] = 'expense';
      final second = snap.tables['custom_expense_accounts']!.last;
      second['name'] = 'Rent';
      second['name_key'] = 'rent';
      await expectLater(snap.replace(target), throwsFormatException);
      second['name'] = 'Power';
      second['name_key'] = 'power';
      snap.tables['custom_expense_accounts']!.removeAt(0);
      await expectLater(snap.replace(target), throwsFormatException);
      for (final t in before.keys)
        expect(await target.query(t, orderBy: 'id'), before[t]);
    } finally {
      await db.close();
      await target.close();
      await dir.delete(recursive: true);
    }
  });
  test(
      'failed custom account creation and archiving transactions leave all records unchanged',
      () async {
    final db = await fixture();
    try {
      final chart = CustomExpenseChart(db);
      await db.execute(
          "CREATE TRIGGER fixture_create BEFORE INSERT ON custom_expense_accounts BEGIN SELECT RAISE(ABORT,'fixture'); END");
      await expectLater(chart.create(code: 6001, name: 'Rent'),
          throwsA(isA<DatabaseException>()));
      expect(await chart.load(), isEmpty);
      await db.execute('DROP TRIGGER fixture_create');
      await chart.create(code: 6001, name: 'Rent');
      final before = (await chart.load()).single;
      await db.execute(
          "CREATE TRIGGER fixture_archive BEFORE UPDATE ON custom_expense_accounts BEGIN SELECT RAISE(ABORT,'fixture'); END");
      await expectLater(
          chart.setArchived(before, true), throwsA(isA<DatabaseException>()));
      expect((await chart.load()).single.row, before.row);
      expect(await db.query('documents'), isEmpty);
    } finally {
      await db.close();
    }
  });
  testWidgets(
      '320px create expense, post journal, archive and view retained account history',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    await tester.runAsync(() async {
      db = await fixture(factory: databaseFactoryFfiNoIsolate);
    });
    Future<void> flush() async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pumpAndSettle();
      }
    }

    Future<void> reveal(Finder f) async {
      if (f.evaluate().isEmpty)
        await tester.scrollUntilVisible(f, 100,
            scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
    }

    Future<void> tap(Finder f) async {
      await reveal(f);
      await tester.tap(f);
      await flush();
    }

    Future<void> enter(String key, String value) async {
      final f = find.byKey(ValueKey(key));
      await reveal(f);
      await tester.enterText(f, value);
      await tester.pumpAndSettle();
    }

    try {
      await tester.pumpWidget(MaterialApp(
          theme: nexaTheme(Brightness.dark), home: AccountingPage(db: db)));
      await flush();
      await tap(find.byKey(const Key('manage-expense-accounts')));
      await enter('expense-code', '6001');
      await enter('expense-name', 'Shop rent');
      await tap(find.byKey(const Key('create-expense-account')));
      await tap(find.text('Cancel'));
      await tester.runAsync(
          () async => expect(await CustomExpenseChart(db).load(), isEmpty));
      await tap(find.byKey(const Key('create-expense-account')));
      await tap(find.byKey(const Key('confirm-new-expense')));
      await tester.pageBack();
      await flush();
      await tap(find.byKey(const Key('new-manual-journal')));
      await enter('manual-memo', 'Fixture rent');
      await tap(find.byKey(const ValueKey('manual-account-0')));
      await tap(find.text('6001 · Shop rent').last);
      await enter('manual-amount-0', '12.34');
      await enter('manual-amount-1', '12.34');
      await tap(find.byKey(const Key('review-manual-journal')));
      expect(find.textContaining('Shop rent\nDebit'), findsOneWidget);
      await tap(find.byKey(const Key('confirm-manual-journal')));
      await tap(find.byKey(const Key('manage-expense-accounts')));
      await tap(find.byKey(const ValueKey('archive-expense-6001')));
      await tap(find.byKey(const Key('confirm-archive-expense')));
      await tester.pageBack();
      await flush();
      await tap(find.byKey(const ValueKey('ledger-account-6001')));
      expect(find.text('Shop rent'), findsWidgets);
      await tap(find.byKey(const ValueKey('ledger-posting-1')));
      expect(find.text('6001 · Shop rent'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        expect((await CustomExpenseChart(db).load()).single.archived, true);
        expect(
            (await loadAccountHistory(db, '6001')).closing, BigInt.from(1234));
      });
      await tester.pumpWidget(MaterialApp(
          key: UniqueKey(),
          theme: nexaTheme(Brightness.light),
          home: ReportsPage(db: db)));
      await flush();
      await reveal(find.text('6001 · Shop rent'));
      expect(find.text('6001 · Shop rent'), findsOneWidget);
      expect(find.text('RM 12.34'), findsWidgets);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    }
  });
}
