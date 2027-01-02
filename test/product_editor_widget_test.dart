import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/record_dates.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  testWidgets(
    '320px modern product editor adds detailed record and catalogue barcode/low-stock filters work',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Database db;
      await tester.runAsync(() async {
        db = await makeTradeDb(
          inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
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

      Future<void> field(String key, String value) async {
        final f = find.byKey(ValueKey(key));
        await tester.scrollUntilVisible(
          f,
          140,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(f);
        await tester.enterText(f, value);
        await tester.pumpAndSettle();
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: nexaTheme(Brightness.light),
            darkTheme: nexaTheme(Brightness.dark),
            home: BusinessPage(db: db, module: 'Inventory'),
          ),
        );
        await flush();
        await tester.tap(find.text('Add product'));
        await flush();
        await field('master-name', 'Detailed product');
        await field('master-code', 'DP-1');
        await field('product-barcode', '000123');
        await field('product-buying-price', '8.00');
        await field('master-price', '12.34');
        expect(find.text('54.25%'), findsOneWidget);
        await field('product-unit', 'carton');
        await field('product-reorder', '5');
        await field('product-category', 'Materials');
        await field('product-brand', 'Example brand');
        await field('product-description', 'Model A');
        await tester.tap(find.text('Add product'));
        await flush();
        expect(find.text('Detailed product'), findsOneWidget);
        late int id;
        late String date;
        await tester.runAsync(() async {
          final r = (await ProductCatalog(db).load()).single;
          id = r['id'] as int;
          expect(r['barcode'], '000123');
          expect(r['price'], 1234);
          expect(r['buying_price'], 800);
          expect(r['reorder_level'], 5);
          expect(r['qty'], 0);
          date = recordDate(r['updated_at']);
          expect(r['created_at'], r['updated_at']);
          await Ledger(
            db,
          ).trade(sale: false, credit: false, lines: [TradeLine(id, 4, 100)]);
        });
        // Re-enter inventory to reload committed stock; adding product never edits quantity.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await tester.pumpWidget(
          MaterialApp(
            theme: nexaTheme(Brightness.dark),
            home: BusinessPage(db: db, module: 'Inventory'),
          ),
        );
        await flush();
        final search = find.byKey(const Key('record-search'));
        await tester.enterText(search, '000123');
        await tester.pumpAndSettle();
        expect(find.text('Detailed product'), findsOneWidget);
        final low = find.text('Low stock only');
        await tester.ensureVisible(low);
        await tester.tap(low);
        await tester.pumpAndSettle();
        expect(find.textContaining('Low stock · 4 carton'), findsOneWidget);
        expect(find.text('Details updated $date'), findsOneWidget);
        await tester.enterText(search, date.split(' ').first);
        await tester.pumpAndSettle();
        expect(find.text('Detailed product'), findsOneWidget);
        final edit = find.byKey(ValueKey('edit-master-$id'));
        await tester.ensureVisible(edit);
        await tester.tap(edit);
        await flush();
        await field('product-buying-price', '20.00');
        await field('master-price', '12.34');
        expect(find.text('-38.30%'), findsOneWidget);
        await tester.tap(find.text('Save details'));
        await flush();
        await tester.runAsync(() async {
          final row = (await ProductCatalog(db).load()).single;
          expect(row['buying_price'], 2000);
          expect(row['qty'], 4);
          expect(row['stock_value'], 400);
          expect((await db.query('documents')).length, 1);
        });
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
