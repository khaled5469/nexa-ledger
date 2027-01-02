import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/cash_operations.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/custom_accounts.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/report_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  testWidgets(
    '320px actual cash form validates, reviews date/account, cancels, posts default/custom and reverses archived expense',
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
        await CustomExpenseChart(db).create(code: 6001, name: 'Shop rent');
        await CustomExpenseChart(db).create(code: 6002, name: 'Utilities');
        final second = (await CustomExpenseChart(db).load()).last;
        await CustomExpenseChart(db).setArchived(second, true);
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

      Future<void> enter(String label, String value) async {
        final f = find.widgetWithText(TextFormField, label);
        await reveal(f);
        await tester.enterText(f, value);
        await tester.pumpAndSettle();
      }

      Future<void> count(int n) async => tester.runAsync(
            () async => expect((await db.query('documents')).length, n),
          );
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: nexaTheme(Brightness.dark),
            home: CashOperationsPage(ledger: Ledger(db)),
          ),
        );
        await flush();
        await tap(find.text('Review & post'));
        expect(
          find.text('Description required (1–250 characters)'),
          findsOneWidget,
        );
        await enter('Amount (RM)', '24.50');
        await enter('Description / reference', 'General expense');
        await tap(find.text('Review & post'));
        expect(find.text('Post cash movement?'), findsOneWidget);
        expect(
            find.textContaining(
                RegExp(r'^\d{2}/\d{2}/\d{4}\nOperating expense')),
            findsOneWidget);
        expect(
          find.textContaining('6000 · General operating expenses'),
          findsWidgets,
        );
        await tap(find.text('Cancel'));
        await count(0);
        await tap(find.text('Review & post'));
        await tap(find.byKey(const Key('confirm-cash-movement')));
        await count(1);
        await tap(find.byKey(const ValueKey('cash-expense-account-6000')));
        expect(find.text('6002 · Utilities'), findsNothing);
        await tap(find.text('6001 · Shop rent').last);
        await enter('Amount (RM)', '12.34');
        await enter('Description / reference', 'Fixture rent');
        await tap(find.text('Review & post'));
        expect(find.textContaining('6001 · Shop rent'), findsWidgets);
        await tap(find.text('Cancel'));
        await count(1);
        await tap(find.text('Review & post'));
        await tap(find.byKey(const Key('confirm-cash-movement')));
        await count(2);
        await tester.runAsync(() async {
          final rows = await db.query(
            'journal',
            where: 'document_id=?',
            whereArgs: [2],
          );
          expect(rows.map((r) => r['account']), ['6001', '1000']);
          final rent = (await CustomExpenseChart(db).load()).first;
          await CustomExpenseChart(db).setArchived(rent, true);
        });
        await tap(find.byKey(const ValueKey('cash-movement-2')));
        expect(find.text('Reverse posted movement?'), findsOneWidget);
        expect(find.textContaining('6001 · Shop rent'), findsWidgets);
        await tap(find.text('Post reversal'));
        expect(find.text('Reason required'), findsOneWidget);
        await enter('Correction reason', 'Wrong entry');
        await tap(find.text('Post reversal'));
        await count(3);
        await tester.runAsync(() async {
          final r = await loadReport(db, null);
          expect(r.period.operatingExpenses, BigInt.from(2450));
          expect(r.cashPaid, BigInt.from(3684));
          expect(r.cashReceived, BigInt.from(1234));
          expect(r.closing.balance('6001'), BigInt.zero);
          expect(r.closing.reconciles, true);
        });
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
