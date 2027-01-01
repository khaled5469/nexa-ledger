import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/invoice.dart';
import 'package:nexaledger/ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  testWidgets(
    '320px posted Purchases opens internal record and stale reversal blocks share',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Database db;
      late int id, supplier;
      await tester.runAsync(() async {
        db = await makeTradeDb(
          inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        await db.insert('company', {'id': 1, 'name': 'Sample company'});
        supplier = await db.insert('parties', {
          'kind': 'supplier',
          'name': 'Sample supplier',
        });
        final p = await db.insert('products', {
          'sku': 'TEST-P',
          'name': 'Sample long product name for purchase review',
          'price': 999,
        });
        id = await Ledger(db).trade(
          sale: false,
          credit: true,
          partyId: supplier,
          lines: [TradeLine(p, 2, 299)],
        );
      });
      Future<void> flush() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pumpAndSettle();
        }
      }

      Future<void> tapVisible(Finder f) async {
        await tester.scrollUntilVisible(
          f,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await flush();
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: BusinessPage(db: db, module: 'Purchases'),
          ),
        );
        await flush();
        await tapVisible(find.byKey(ValueKey('review-purchase-$id')));
        expect(find.byType(InvoicePage), findsOneWidget);
        expect(find.text('Review purchase record'), findsOneWidget);
        expect(find.text('Sample supplier'), findsOneWidget);
        final total = find.text('Posted total: RM 5.98');
        await tester.scrollUntilVisible(
          total,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(total, findsOneWidget);
        final legal = find.textContaining('Internal purchase record only');
        await tester.scrollUntilVisible(
          legal,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(legal, findsOneWidget);
        expect(find.text('Share PDF invoice'), findsNothing);
        await tester.runAsync(
          () => Ledger(db).reverseTrade(
            originalId: id,
            sale: false,
            credit: true,
            partyId: supplier,
            expectedAmount: 598,
            reason: 'Correction',
          ),
        );
        await tapVisible(find.text('Share purchase PDF'));
        expect(find.textContaining('This purchase was reversed'), findsWidgets);
        expect(find.text('Share purchase PDF'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
