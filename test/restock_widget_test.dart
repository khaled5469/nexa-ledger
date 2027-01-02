import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/restock.dart';
import 'package:nexaledger/stock_count.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'restock_test.dart' show allRows;
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  testWidgets(
      '320px Inventory add stock shows editable buy/sell, new total, confirms exact purchase; later sells locked and audit separate',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    late int product;
    late Map<String, List<Map<String, Object?>>> original;
    await tester.runAsync(() async {
      db = await makeTradeDb(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate);
      product = await ProductCatalog(db).add('Sample fertilizer', 'FERT', '50',
          const ProductDetails(unit: 'bag', buyingPrice: 4000));
      await MasterData(db).addParty('supplier', 'Fixture dealer', '');
      await Ledger(db).trade(
          sale: false, credit: false, lines: [TradeLine(product, 10, 4000)]);
      original = await allRows(db);
    });
    Future<void> flush() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
      }
    }

    Future<void> tap(Finder f, {double scroll = 150}) async {
      if (f.evaluate().isEmpty)
        await tester.scrollUntilVisible(f, scroll,
            scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await flush();
    }

    Future<void> enter(Key key, String value) async {
      final f = find.byKey(key);
      if (f.evaluate().isEmpty)
        await tester.scrollUntilVisible(f, 150,
            scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(f);
      await tester.enterText(f, value);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    try {
      await tester.pumpWidget(MaterialApp(
          theme: nexaTheme(Brightness.light),
          home: BusinessPage(db: db, module: 'Inventory')));
      await flush();
      await tap(find.text('Sample fertilizer'));
      expect(find.byType(RestockPage), findsOneWidget);
      await enter(const Key('restock-quantity'), '20');
      await enter(const Key('restock-buy-price'), '45');
      await enter(const Key('restock-sell-price'), '55');
      final total = find.byKey(const Key('restock-total-quantity'));
      await tester.scrollUntilVisible(total, 100,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('10 + 20 = 30 bag'), findsOneWidget);
      expect(find.text('Purchase total: RM 900.00'), findsOneWidget);
      expect(find.text('Average carrying cost: RM 43.33 / bag (rounded)'),
          findsOneWidget);
      final review = find.byKey(const Key('review-restock'));
      await tap(review);
      expect(find.text('Confirm added stock?'), findsOneWidget);
      expect(find.textContaining('10 + 20 = 30 bag'), findsWidgets);
      await tap(find.text('Cancel'));
      await tester.runAsync(() async {
        expect(await allRows(db), original);
      });
      await tap(review);
      await tap(find.byKey(const Key('confirm-restock')));
      await tester.runAsync(() async {
        final row = (await ProductCatalog(db).load()).single;
        expect(row['qty'], 30);
        expect(row['stock_value'], 130000);
        expect(row['price'], 5500);
        expect(row['buying_price'], 4500);
        expect((await db.query('documents')).length, 2);
        await Ledger(db).trade(
            sale: true, credit: false, lines: [TradeLine(product, 1, 5500)]);
      });
      await tap(find.byTooltip('Refresh stock'));
      // A first sale now locks the catalogue selling price, but not buying cost.
      final sell = find.byKey(const Key('restock-sell-price'));
      if (sell.evaluate().isEmpty)
        await tester.scrollUntilVisible(sell, -160,
            scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(sell);
      expect(tester.widget<TextFormField>(sell).controller?.text, '55.00');
      expect(
          tester
              .widget<TextField>(
                  find.descendant(of: sell, matching: find.byType(TextField)))
              .readOnly,
          isTrue);
      // Let the posted-purchase snackbar leave before testing a bottom action.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tap(find.byKey(const Key('open-physical-count')));
      expect(find.byType(StockCountPage), findsOneWidget);
      expect(
          tester.widget<StockCountPage>(find.byType(StockCountPage)).productId,
          product);
      await tap(find.byTooltip('Back'));
      await tap(find.byTooltip('Back'));
      await tap(find.byKey(ValueKey('edit-master-$product')));
      final editorPrice = find.byKey(const ValueKey('master-price'));
      await tester.scrollUntilVisible(editorPrice, 160,
          scrollable: find.byType(Scrollable).first);
      expect(tester.widget<TextField>(editorPrice).readOnly, isTrue);
      expect(
          tester
              .widget<TextField>(
                  find.byKey(const ValueKey('product-buying-price')))
              .readOnly,
          isFalse);
      expect(
          find.textContaining('Selling price is locked after a posted sale.'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    }
  });
}
