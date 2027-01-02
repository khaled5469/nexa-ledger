import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/inventory_grid.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/product_editor.dart';
import 'package:nexaledger/stock_count.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  const listMode = Key('inventory-mode-list'),
      gridMode = Key('inventory-mode-grid');
  const searchKey = Key('record-search'),
      gridSliver = Key('inventory-grid-sliver');
  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();
    }
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    if (f.evaluate().isEmpty)
      await tester.scrollUntilVisible(
        f,
        120,
        scrollable: find.byType(Scrollable).first,
      );
    await tester.ensureVisible(f);
    await tester.pumpAndSettle();
    await tester.tap(f);
    await flush(tester);
  }

  bool selected(WidgetTester tester, Key key) =>
      tester.widget<ChoiceChip>(find.byKey(key)).selected;
  int columns(WidgetTester tester) =>
      (tester.widget<SliverGrid>(find.byKey(gridSliver)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount;

  testWidgets(
    'inventory list/grid retains search, stock filters and both edit and stock routes',
    (tester) async {
      size(tester);
      late Database db;
      late int low, available, empty;
      late List<Map<String, Object?>> originalProducts,
          originalDocuments,
          originalJournal;
      await tester.runAsync(() async {
        db = await makeTradeDb(
          inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        final catalog = ProductCatalog(db);
        low = await catalog.add(
          'A Cocopeat',
          'COCO',
          '12.34',
          const ProductDetails(
            barcode: '000123',
            unit: 'bag',
            reorderLevel: 5,
            category: 'Growing media',
            brand: 'Fixture',
          ),
        );
        available = await catalog.add(
          'B Garden hose',
          'HOSE',
          '21',
          const ProductDetails(reorderLevel: 2),
        );
        empty = await catalog.add(
          'C Empty pot',
          'POT',
          '6',
          const ProductDetails(),
        );
        await Ledger(db).trade(
          sale: false,
          credit: false,
          lines: [TradeLine(low, 3, 500), TradeLine(available, 10, 1000)],
        );
        originalProducts = await db.query('products');
        originalDocuments = await db.query('documents');
        originalJournal = await db.query('journal');
      });
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: nexaTheme(Brightness.light),
            home: BusinessPage(db: db, module: 'Inventory'),
          ),
        );
        await flush(tester);
        expect(selected(tester, listMode), isTrue);
        expect(find.byKey(const Key('inventory-list-sliver')), findsOneWidget);
        expect(find.byKey(gridSliver), findsNothing);
        await tester.enterText(find.byKey(searchKey), '000123');
        await tester.pumpAndSettle();
        await tap(tester, find.text('Low stock only'));
        await tap(tester, find.byKey(gridMode));
        expect(selected(tester, gridMode), isTrue);
        expect(columns(tester), 2);
        expect(
          tester.widget<TextField>(find.byKey(searchKey)).controller?.text,
          '000123',
        );
        expect(
          tester
              .widget<FilterChip>(
                find.widgetWithText(FilterChip, 'Low stock only'),
              )
              .selected,
          isTrue,
        );
        expect(
          find.byKey(ValueKey('inventory-grid-product-$low')),
          findsOneWidget,
        );
        expect(
          find.byKey(ValueKey('inventory-grid-product-$available')),
          findsNothing,
        );
        expect(
          find.byKey(ValueKey('inventory-grid-product-$empty')),
          findsNothing,
        );
        expect(find.text('SKU: COCO'), findsOneWidget);
        expect(find.text('RM 12.34 / bag'), findsOneWidget);
        expect(find.text('Low stock · 3 bag'), findsOneWidget);
        await tap(tester, find.byKey(ValueKey('edit-master-$low')));
        final editor = tester.widget<ProductEditorPage>(
          find.byType(ProductEditorPage),
        );
        expect(editor.initial?['id'], low);
        expect(editor.initial?['qty'], 3);
        await tap(tester, find.byTooltip('Back'));
        expect(selected(tester, gridMode), isTrue);
        expect(
          tester.widget<TextField>(find.byKey(searchKey)).controller?.text,
          '000123',
        );
        await tap(
          tester,
          find.byKey(ValueKey('inventory-grid-stock-count-$low')),
        );
        expect(
          tester.widget<StockCountPage>(find.byType(StockCountPage)).productId,
          low,
        );
        await tap(tester, find.byTooltip('Back'));
        expect(selected(tester, gridMode), isTrue);
        await tap(
          tester,
          find.byKey(ValueKey('inventory-grid-count-area-$low')),
        );
        expect(
          tester.widget<StockCountPage>(find.byType(StockCountPage)).productId,
          low,
        );
        await tap(tester, find.byTooltip('Back'));
        await tester.ensureVisible(find.byKey(searchKey));
        await tester.enterText(find.byKey(searchKey), '');
        await tester.pumpAndSettle();
        await tap(tester, find.text('Out of stock only'));
        expect(
          find.byKey(ValueKey('inventory-grid-product-$empty')),
          findsOneWidget,
        );
        expect(find.text('Out of stock'), findsOneWidget);
        expect(
          find.byKey(ValueKey('inventory-grid-product-$low')),
          findsNothing,
        );
        await tap(tester, find.byKey(listMode));
        expect(selected(tester, listMode), isTrue);
        expect(
          tester
              .widget<FilterChip>(
                find.widgetWithText(FilterChip, 'Out of stock only'),
              )
              .selected,
          isTrue,
        );
        expect(find.text('C Empty pot'), findsOneWidget);
        expect(find.text('A Cocopeat'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          expect(await db.query('products'), originalProducts);
          expect(await db.query('documents'), originalDocuments);
          expect(await db.query('journal'), originalJournal);
        });
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );

  testWidgets(
    'inventory grid adapts to large text and long details at 320px in dark mode',
    (tester) async {
      size(tester);
      late Database db;
      late int product;
      final scale = ValueNotifier<double>(1);
      addTearDown(scale.dispose);
      await tester.runAsync(() async {
        db = await makeTradeDb(
          inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        product = await ProductCatalog(db).add(
          'Extra long fixture name: large cultivation tool with complete identification',
          'LONG-FIXTURE-SKU-0123456789012345',
          '1234567.89',
          const ProductDetails(
            category: 'Very long example gardening product category',
            brand: 'Fictional brand with a long name',
            unit: 'extra large individual carton',
            reorderLevel: 2,
          ),
        );
        await Ledger(db).trade(
          sale: false,
          credit: false,
          lines: [TradeLine(product, 1, 100)],
        );
      });
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: nexaTheme(Brightness.dark),
            builder: (context, child) => ValueListenableBuilder<double>(
              valueListenable: scale,
              builder: (context, value, _) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(value)),
                child: child!,
              ),
            ),
            home: BusinessPage(db: db, module: 'Inventory'),
          ),
        );
        await flush(tester);
        await tap(tester, find.byKey(gridMode));
        expect(columns(tester), 2);
        final card = find.byKey(ValueKey('inventory-grid-product-$product'));
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        scale.value = 2.0;
        await tester.pumpAndSettle();
        // Scroll to the card and its independently accessible buttons.
        await tester.scrollUntilVisible(
          card,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        expect(columns(tester), 1);
        expect(find.byType(InventoryGridCard), findsOneWidget);
        expect(find.byKey(ValueKey('edit-master-$product')), findsOneWidget);
        expect(
          find.byKey(ValueKey('inventory-grid-stock-count-$product')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
