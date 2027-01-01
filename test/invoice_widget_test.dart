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
    '320px posted sale opens actual invoice review with exact total and stale reversal guard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Database db;
      late int sale;
      await tester.runAsync(() async {
        db = await makeTradeDb(inMemoryDatabasePath,
            factory: databaseFactoryFfiNoIsolate);
        await db.insert('company', {'id': 1, 'name': 'Sample company'});
        final p = await db.insert('products', {
          'sku': 'TEST-P',
          'name': 'Sample very long product name for narrow review',
          'price': 299,
        });
        await Ledger(db)
            .trade(sale: false, credit: false, lines: [TradeLine(p, 3, 100)]);
        sale = await Ledger(db)
            .trade(sale: true, credit: false, lines: [TradeLine(p, 2, 299)]);
      });
      Future<void> flush() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pumpAndSettle();
        }
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: BusinessPage(db: db, module: 'Sales'),
          ),
        );
        await flush();
        final review = find.byKey(ValueKey('review-invoice-$sale'));
        await tester.scrollUntilVisible(
          review,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(review);
        await tester.pumpAndSettle();
        await tester.tap(review);
        await flush();
        expect(find.byType(InvoicePage), findsOneWidget);
        expect(find.text('Sample company'), findsOneWidget);
        final total = find.text('Posted total: RM 5.98');
        await tester.scrollUntilVisible(
          total,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(total, findsOneWidget);
        // Simulate another local posting after review, then tap real share.
        await tester.runAsync(
          () => Ledger(db).reverseTrade(
            originalId: sale,
            sale: true,
            credit: false,
            partyId: null,
            expectedAmount: 598,
            reason: 'Correction',
          ),
        );
        final share = find.text('Share PDF invoice');
        await tester.scrollUntilVisible(
          share,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(share);
        await tester.pumpAndSettle();
        await tester.tap(share);
        await flush();
        expect(find.textContaining('This sale was reversed'), findsWidgets);
        expect(find.text('Share PDF invoice'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
