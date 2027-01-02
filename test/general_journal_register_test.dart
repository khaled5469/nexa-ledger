import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/account_ledger.dart';
import 'package:nexaledger/accounting.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/report_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  test(
      'whole postings date-first, exact totals and searches preserve contra lines',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final ledger = Ledger(db);
      final capital = await ledger.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10000,
          memo: 'Startup');
      final bill = await ledger.recordCash(
          operation: CashOperation.expense,
          amount: 1250,
          memo: 'Shop utilities');
      final reversal =
          await ledger.reverseCash(originalId: bill, reason: 'Correct bill');
      final dates = [
        DateTime(2026, 12, 1, 9),
        DateTime(2026, 12, 2, 11),
        DateTime(2026, 12, 3, 8)
      ];
      for (var i = 0; i < 3; i++) {
        await db.update(
            'documents', {'created': dates[i].toUtc().toIso8601String()},
            where: 'id=?',
            whereArgs: [
              [capital, bill, reversal][i]
            ]);
      }
      final before = await db.query('journal');
      final register = await loadJournalRegister(db);
      expect(
          register.entries.map((e) => e.documentId), [reversal, bill, capital]);
      expect(register.debit, BigInt.from(12500));
      expect(register.credit, BigInt.from(12500));
      expect(register.balances, true);
      expect(
          register
              .filtered(query: 'shop utilities 6000')
              .entries
              .single
              .documentId,
          bill);
      final account = register.filtered(query: '1000 cash');
      expect(account.debit, register.debit);
      expect(account.credit, register.credit);
      final datesView = register.filtered(
          range: ReportRange(DateTime(2026, 12, 2), DateTime(2026, 12, 2)));
      expect(datesView.entries.single.documentId, bill);
      expect(datesView.debit, BigInt.from(1250));
      expect(datesView.credit, BigInt.from(1250));
      expect(register.filtered(kind: 'cash_reversal').entries.single.documentId,
          reversal);
      expect(register.filtered(query: '02/12/2026').entries.single.documentId,
          bill);
      expect(register.filtered(query: 'nothing matches').entries, isEmpty);
      expect(await db.query('journal'), before);
    } finally {
      await db.close();
    }
  });

  test(
      'offsetting imbalanced postings cannot show balanced; no SQL integer overflow across pages',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      const amount = 9000000000000000;
      await db.transaction((tx) async {
        for (var i = 0; i < 1050; i++) {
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
        for (final debit in [true, false]) {
          final id = await tx.insert('documents', {
            'kind': 'capital',
            'created': '2027-01-01T00:00:00.000Z',
            'total': 10,
            'credit': 0,
            'memo': 'Broken fixture'
          });
          await tx.insert('journal', {
            'document_id': id,
            'account': '1000',
            'debit': debit ? 10 : 0,
            'credit': debit ? 0 : 10
          });
        }
      });
      final r = await loadJournalRegister(db);
      expect(
          r.debit, BigInt.from(amount) * BigInt.from(1050) + BigInt.from(10));
      expect(r.debit, r.credit);
      expect(r.balances, false);
      expect(r.filtered(query: 'Synthetic large fixture').balances, true);
      expect(r.filtered(query: 'Broken fixture').balances, false);
    } finally {
      await db.close();
    }
  });

  testWidgets(
      '320px actual accounting register search, totals and posted journal drilldown',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    late int bill;
    await tester.runAsync(() async {
      db = await makeTradeDb(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate);
      await MasterData(db).createCompany('Synthetic shop');
      final ledger = Ledger(db);
      await ledger.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10000,
          memo: 'Startup capital');
      bill = await ledger.recordCash(
          operation: CashOperation.expense,
          amount: 1250,
          memo: 'Fixture utilities');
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
      final register = find.byKey(const Key('general-journal-register'));
      await tester.scrollUntilVisible(register, 140,
          scrollable: find.byType(Scrollable).first);
      await tap(register);
      expect(find.byType(GeneralJournalRegisterPage), findsOneWidget);
      final search = find.byKey(const Key('journal-register-search'));
      await tester.enterText(search, 'Fixture utilities');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final total = find.byKey(const Key('journal-register-debit'));
      await tester.scrollUntilVisible(total, 120,
          scrollable: find.byType(Scrollable).first);
      expect(tester.widget<Text>(total).data, 'Debit RM 12.50');
      final posting = find.byKey(Key('journal-register-posting-$bill'));
      await tester.scrollUntilVisible(posting, 120,
          scrollable: find.byType(Scrollable).first);
      await tap(posting);
      expect(find.byType(JournalDocumentPage), findsOneWidget);
      expect(find.text('Fixture utilities'), findsOneWidget);
      await tester.runAsync(() async {
        expect((await db.query('documents')).length, 2);
        expect((await db.query('journal')).length, 4);
      });
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() => db.close());
    }
  });
}
