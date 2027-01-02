import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/trade_picker.dart';

const rows = <Map<String, Object?>>[
  {
    'id': 1,
    'name': 'Cable',
    'sku': 'CB-A',
    'barcode': '000123',
    'category': 'Accessories',
    'brand': 'Fixture brand',
    'price': 500,
    'qty': 2,
    'unit': 'pcs',
    'description': 'USB cable for fixtures',
    'reorder_level': 3,
  },
  {
    'id': 2,
    'name': 'Empty stock',
    'sku': 'EM-B',
    'barcode': '000456',
    'category': 'Parts',
    'brand': 'Fixture brand',
    'price': 9999,
    'qty': 0,
    'unit': 'pcs',
    'description': 'Available to purchase',
  },
];

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'full-screen two-column POS grid details, stock and search ${brightness.name}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 680);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        int? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: nexaTheme(brightness),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    selected = await Navigator.of(context).push<int>(
                      MaterialPageRoute(
                        builder: (_) => const TradeProductPicker(
                          products: rows,
                          sale: true,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('trade-full-screen-picker')),
          findsOneWidget,
        );
        final grid = tester.widget<GridView>(
          find.byKey(const Key('trade-product-grid')),
        );
        expect(
          (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount,
          2,
        );
        expect(find.text('SKU: CB-A'), findsOneWidget);
        expect(find.text('Low stock · 2 pcs available'), findsOneWidget);
        expect(find.text('Out of stock'), findsOneWidget);
        expect(find.text('RM 5.00'), findsOneWidget);
        final disabled = tester.widget<InkWell>(
          find.byKey(const ValueKey('trade-select-product-2')),
        );
        expect(disabled.onTap, isNull);
        await tester.tap(find.byKey(const ValueKey('trade-product-details-2')));
        await tester.pumpAndSettle();
        expect(find.text('Barcode: 000456'), findsOneWidget);
        expect(find.text('Available to purchase'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Select product'),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('trade-in-stock-filter')));
        await tester.pumpAndSettle();
        expect(find.text('Empty stock'), findsNothing);
        final search = find.byKey(const Key('trade-product-search'));
        await tester.enterText(search, 'does not exist');
        await tester.pumpAndSettle();
        expect(find.text('No matching products'), findsOneWidget);
        await tester.tap(find.byTooltip('Clear product search'));
        await tester.pumpAndSettle();
        await tester.enterText(search, '000123');
        await tester.pumpAndSettle();
        expect(find.text('Cable'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('trade-product-details-1')));
        await tester.pumpAndSettle();
        expect(find.text('USB cable for fixtures'), findsOneWidget);
        await tester.tap(find.text('Select product'));
        await tester.pumpAndSettle();
        expect(selected, 1);
        expect(find.text('Open'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'purchase picker allows zero stock and hides selling price; back cancels',
    (tester) async {
      int? selected = -1;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await Navigator.of(context).push<int>(
                    MaterialPageRoute(
                      builder: (_) =>
                          const TradeProductPicker(products: rows, sale: false),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('RM 5.00'), findsNothing);
      expect(find.byKey(const Key('trade-in-stock-filter')), findsNothing);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(selected, isNull);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('trade-select-product-2')));
      await tester.pumpAndSettle();
      expect(selected, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('large text adapts grid to a single column without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final long = {
      ...rows.first,
      'name': 'Long product name with many words and extensive detail',
      'sku': 'LONG-SKU-123456789012345678901234567890123456',
      'brand': 'Very lengthy brand description that wraps',
      'category': 'Very lengthy category name',
      'unit': 'long stock unit label',
    };
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: TradeProductPicker(products: [long], sale: true),
      ),
    );
    await tester.pumpAndSettle();
    final grid = tester.widget<GridView>(
      find.byKey(const Key('trade-product-grid')),
    );
    expect(
      (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      1,
    );
    expect(tester.takeException(), isNull);
  });
}
