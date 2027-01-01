import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  testWidgets(
    '320px Sales page reviews, cancels and posts actual SQLite correction',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Database db;
      late int sale;
      await tester.runAsync(() async {
        db = await makeTradeDb(inMemoryDatabasePath);
        final p = await db.insert('products', {
          'name': 'Sample',
          'sku': 'P',
          'price': 200,
        });
        await Ledger(db)
            .trade(sale: false, credit: false, lines: [TradeLine(p, 3, 100)]);
        sale = await Ledger(db)
            .trade(sale: true, credit: false, lines: [TradeLine(p, 1, 200)]);
      });
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: BusinessPage(db: db, module: 'Sales'),
          ),
        );
        Future<void> flush() async {
          // FFI database commands run on a real isolate.
          for (var i = 0; i < 5; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 40)),
            );
            await tester.pumpAndSettle();
          }
        }

        await flush();
        final action = find.byKey(ValueKey('reverse-trade-$sale'));
        await tester.scrollUntilVisible(
          action,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(find.text('Reverse sale?'), findsOneWidget);
        await tester.tap(find.text('Post reversal'));
        await tester.pumpAndSettle();
        expect(find.text('Reason required'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          expect(await db.query('trade_reversals'), isEmpty);
        });
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        final field = find.byKey(const Key('trade-correction-reason'));
        await tester.ensureVisible(field);
        await tester.enterText(field, 'Wrong sale');
        await tester.tap(find.text('Post reversal'));
        await flush();
        await tester.runAsync(() async {
          expect(
            (await db.query('trade_reversals')).single['original_id'],
            sale,
          );
          expect((await db.query('products')).single['qty'], 3);
        });
        expect(find.textContaining('Reverses posting on '), findsOneWidget);
        expect(find.textContaining('Reversed on '), findsOneWidget);
        expect(find.text('Review invoice'), findsNothing);
        expect(find.textContaining('Document #'), findsNothing);
        expect(find.textContaining('Reversal #'), findsNothing);
        expect(action, findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
