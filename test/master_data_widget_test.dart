import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/master_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  testWidgets(
    '320px real app edits company, product and contact; cancel and stale leave records unchanged',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Database db;
      late int p, c;
      await tester.runAsync(() async {
        db = await makeTradeDb(
          inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate,
        );
        final master = MasterData(db);
        await master.createCompany('Company before');
        p = await master.addProduct('Product before', 'SKU', '3.00');
        c = await master.addParty('customer', 'Contact before', '123');
      });
      Future<void> flush() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pumpAndSettle();
        }
      }

      Future<void> tapVisible(Finder finder) async {
        await tester.scrollUntilVisible(
          finder,
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await flush();
      }

      Future<void> editName(String text) async {
        final field = find.byKey(const ValueKey('master-name'));
        await tester.ensureVisible(field);
        await tester.enterText(field, text);
        await tester.tap(find.text('Save details'));
        await flush();
      }

      try {
        await tester.pumpWidget(MaterialApp(home: CompanyHome(db: db)));
        await flush();
        await tester.tap(find.byKey(const Key('edit-company')));
        await flush();
        await editName('Company after');
        expect(find.text('Company after'), findsOneWidget);
        await tapVisible(find.text('Inventory').last);
        expect(find.byType(BusinessPage), findsOneWidget);
        await tapVisible(find.byKey(ValueKey('edit-master-$p')));
        await editName('Product after');
        expect(find.text('Product after'), findsOneWidget);
        await tapVisible(find.byKey(ValueKey('edit-master-$p')));
        await tester.enterText(
          find.byKey(const ValueKey('master-name')),
          'Cancelled product',
        );
        await tester.tap(find.text('Cancel'));
        await flush();
        expect(find.text('Product after'), findsOneWidget);
        await tester.pageBack();
        await flush();
        await tapVisible(find.text('Customers'));
        await tapVisible(find.byKey(ValueKey('edit-master-$c')));
        await editName('Contact after');
        expect(find.text('Contact after'), findsOneWidget);
        await tapVisible(find.byKey(ValueKey('edit-master-$c')));
        await tester.runAsync(() async {
          final row = (await db.query('parties')).single;
          await MasterData(db).editParty(row, 'Other update', '123');
        });
        await editName('Stale change');
        expect(find.textContaining('Contact details changed'), findsOneWidget);
        await tester.tap(find.text('Close and reload'));
        await flush();
        expect(find.text('Other update'), findsOneWidget);
        await tester.runAsync(() async {
          expect((await db.query('products')).single['name'], 'Product after');
          expect((await db.query('parties')).single['name'], 'Other update');
          expect((await db.query('company')).single['name'], 'Company after');
          expect(await db.query('journal'), isEmpty);
        });
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    },
  );
}
