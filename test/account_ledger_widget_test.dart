import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/account_ledger.dart';
import 'package:nexaledger/accounting.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/report_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  test(
      'account summary and dated journal details use exact posted ledger; opening and running balances correct',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final ledger = Ledger(db);
      final capital = await ledger.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10000,
          memo: 'Fixture start');
      final expense = await ledger.recordCash(
          operation: CashOperation.expense, amount: 1250, memo: 'Fixture bill');
      final reversal = await ledger.reverseCash(
          originalId: expense, reason: 'Correct fixture');
      await db.update('documents',
          {'created': DateTime(2026, 11, 25, 12).toUtc().toIso8601String()},
          where: 'id=?', whereArgs: [capital]);
      await db.update('documents',
          {'created': DateTime(2026, 12, 1, 12).toUtc().toIso8601String()},
          where: 'id=?', whereArgs: [expense]);
      await db.update('documents',
          {'created': DateTime(2026, 12, 3, 12).toUtc().toIso8601String()},
          where: 'id=?', whereArgs: [reversal]);
      final original = await db.query('documents'),
          journal = await db.query('journal');
      final o = await loadLedgerAccountOverview(db);
      expect(o.accounts.length, accounts.length);
      expect(o.balances, isTrue);
      expect(o.totalDebit, BigInt.from(12500));
      final cash = o.accounts.firstWhere((a) => a.code == '1000');
      expect(cash.debit, BigInt.from(11250));
      expect(cash.credit, BigInt.from(1250));
      expect(cash.net, BigInt.from(10000));
      expect(o.accounts.firstWhere((a) => a.code == '1100').lastDate, isNull);
      final h = await loadAccountHistory(db, '1000',
          range: ReportRange(DateTime(2026, 12, 1), DateTime(2026, 12, 31)));
      expect(h.opening, BigInt.from(10000));
      expect(h.debit, BigInt.from(1250));
      expect(h.credit, BigInt.from(1250));
      expect(h.closing, BigInt.from(10000));
      expect(h.entries.map((e) => e.documentId), [reversal, expense]);
      expect(h.entries.map((e) => e.running),
          [BigInt.from(10000), BigInt.from(8750)]);
      final j = await loadJournalDocument(db, reversal);
      expect(j.balances, isTrue);
      expect(j.lines.map((l) => l.account).toSet(), {'1000', '6000'});
      expect(j.memo, 'Correct fixture');
      expect(j.debits, BigInt.from(1250));
      expect(ledgerBalanceText(BigInt.from(-1250)), 'RM 12.50 Cr');
      expect(await db.query('documents'), original);
      expect(await db.query('journal'), journal);
    } finally {
      await db.close();
    }
  });
  test('very large aggregate journal totals never overflow SQL integer sum',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      const amount = 9000000000000000;
      await db.transaction((tx) async {
        for (var i = 0; i < 1100; i++) {
          final id = await tx.insert('documents', {
            'kind': 'capital',
            'created': '2027-01-01T00:00:00.000Z',
            'total': amount,
            'credit': 0,
            'memo': 'Synthetic large fixture'
          });
          await tx.insert('journal', {
            'document_id': id,
            'account': '1000',
            'debit': amount,
            'credit': 0
          });
          await tx.insert('journal', {
            'document_id': id,
            'account': '3000',
            'debit': 0,
            'credit': amount
          });
        }
      });
      final total = BigInt.from(amount) * BigInt.from(1100);
      final overview = await loadLedgerAccountOverview(db);
      expect(overview.totalDebit, total);
      expect(overview.totalCredit, total);
      expect((await loadAccountHistory(db, '1000')).closing, total);
      expect(overview.balances, isTrue);
    } finally {
      await db.close();
    }
  });
  testWidgets(
      '320px accounting opens account timeline and complete journal, then audited cash action',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    late int document;
    await tester.runAsync(() async {
      db = await makeTradeDb(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate);
      await MasterData(db).createCompany('Synthetic shop');
      document = await Ledger(db).recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10000,
          memo: 'Initial cash');
    });
    Future<void> flush() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
      }
    }

    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await flush();
    }

    try {
      await tester.pumpWidget(MaterialApp(
          theme: nexaTheme(Brightness.dark),
          home: BusinessPage(db: db, module: 'Accounting')));
      await flush();
      expect(find.byType(AccountingPage), findsOneWidget);
      final search = find.byKey(const Key('account-search'));
      await tester.ensureVisible(search);
      await tester.enterText(search, '1000');
      await tester.pumpAndSettle();
      final cash = find.byKey(const ValueKey('ledger-account-1000'));
      await tester.scrollUntilVisible(cash, 140,
          scrollable: find.byType(Scrollable).first);
      await tap(cash);
      expect(find.byType(AccountHistoryPage), findsOneWidget);
      final p = find.byKey(ValueKey('ledger-posting-$document'));
      await tester.scrollUntilVisible(p, 140,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Owner contribution'), findsOneWidget);
      await tap(p);
      expect(find.byType(JournalDocumentPage), findsOneWidget);
      expect(find.text('Journal balanced'), findsOneWidget);
      expect(find.text('Initial cash'), findsOneWidget);
      await tap(find.byTooltip('Back'));
      await tap(find.byTooltip('Back'));
      final op = find.text('Cash operations');
      await tester.scrollUntilVisible(op, -120,
          scrollable: find.byType(Scrollable).first);
      await tap(op);
      expect(find.text('Cash operations'), findsWidgets);
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Amount (RM)'), '12.50');
      final memo =
          find.widgetWithText(TextFormField, 'Description / reference');
      await tester.ensureVisible(memo);
      await tester.enterText(memo, 'Fixture expense from accounting');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tap(find.text('Review & post'));
      await tap(find.text('Post'));
      await tester.runAsync(() async {
        expect((await db.query('documents')).length, 2);
        final cash = (await loadLedgerAccountOverview(db))
            .accounts
            .firstWhere((a) => a.code == '1000');
        expect(cash.net, BigInt.from(8750));
      });
      await tap(find.byTooltip('Back'));
      await tester.scrollUntilVisible(cash, 140,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('RM 87.50 Dr'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    }
  });
}
