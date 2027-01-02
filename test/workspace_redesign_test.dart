import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/workspace_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();
  test(
      'trade review rejects stale stock, party or changed basket without partial posting',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final product = await ProductCatalog(db)
          .add('Fixture', 'P', '5.00', const ProductDetails(barcode: '00123'));
      final customer = await MasterData(db).addParty('customer', 'Buyer', '');
      final ledger = Ledger(db);
      await ledger.trade(
          sale: false, credit: false, lines: [TradeLine(product, 5, 100)]);
      final basket = [TradeLine(product, 2, 500)];
      final review = await ledger.reviewTrade(
          sale: true, credit: true, partyId: customer, lines: basket);
      expect(review.total, 1000);
      final docsBefore = await db.query('documents');
      await expectLater(
          ledger.trade(
              sale: true,
              credit: true,
              partyId: customer,
              lines: [TradeLine(product, 1, 500)],
              review: review),
          throwsStateError);
      final expected = (await db.query('parties')).single;
      await MasterData(db).editParty(expected, 'Updated buyer', '');
      await expectLater(
          ledger.trade(
              sale: true,
              credit: true,
              partyId: customer,
              lines: basket,
              review: review),
          throwsStateError);
      expect(await db.query('documents'), docsBefore);
      final fresh = await ledger.reviewTrade(
          sale: true, credit: true, partyId: customer, lines: basket);
      await ledger.trade(
          sale: true, credit: false, lines: [TradeLine(product, 1, 500)]);
      final beforeStale = await db.query('documents'),
          stockBefore = await db.query('products'),
          journalBefore = await db.query('journal');
      await expectLater(
          ledger.trade(
              sale: true,
              credit: true,
              partyId: customer,
              lines: basket,
              review: fresh),
          throwsStateError);
      expect(await db.query('documents'), beforeStale);
      expect(await db.query('products'), stockBefore);
      expect(await db.query('journal'), journalBefore);
      final finalReview = await ledger.reviewTrade(
          sale: true, credit: true, partyId: customer, lines: basket);
      final id = await ledger.trade(
          sale: true,
          credit: true,
          partyId: customer,
          lines: basket,
          review: finalReview);
      expect(
          (await db.query('documents', where: 'id=?', whereArgs: [id]))
              .single['total'],
          1000);
      expect((await db.query('products')).single['qty'], 2);
      final summaries = await ledger.partySummaries(true);
      expect(summaries.single['outstanding'], BigInt.from(1000));
      expect(summaries.single['last_activity'], isA<String>());
      await expectLater(
          ledger.trade(
              sale: true,
              credit: true,
              partyId: customer,
              lines: basket,
              review: finalReview),
          throwsStateError);
    } finally {
      await db.close();
    }
  });
  testWidgets(
      '320px actual workspace floating menu, draft guard, search and atomic sale review in blue theme',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    late int product;
    await tester.runAsync(() async {
      db = await makeTradeDb(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate);
      await MasterData(db).createCompany('Synthetic Company');
      product = await ProductCatalog(db).add('Fixture cable', 'CAB', '5.00',
          const ProductDetails(barcode: '000123', unit: 'pcs'));
      await Ledger(db).trade(
          sale: false, credit: false, lines: [TradeLine(product, 5, 100)]);
    });
    const screenshotKey = Key('capture-root');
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

    Future<void> openMenu(String section) async {
      await tap(find.byKey(const Key('workspace-floating-menu')));
      expect(find.text('Workspace'), findsOneWidget);
      await tap(find.widgetWithText(ListTile, section).last);
    }

    Future<void> capture(String name) async {
      if (Platform.environment['NEXA_CAPTURE'] != '1') return;
      final boundary = tester.renderObject(find.byKey(screenshotKey))
          as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final img = await boundary.toImage(pixelRatio: 1);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        await File('/tmp/nexa35-$name.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        img.dispose();
      });
    }

    try {
      if (Platform.environment['NEXA_CAPTURE'] == '1') {
        await tester.runAsync(() async {
          final fonts =
              Directory('../flutter/bin/cache/artifacts/material_fonts');
          if (await fonts.exists()) {
            final text = FontLoader('Roboto');
            for (final file in [
              'Roboto-Regular.ttf',
              'Roboto-Medium.ttf',
              'Roboto-Bold.ttf'
            ]) {
              text.addFont(File('${fonts.path}/$file')
                  .readAsBytes()
                  .then((b) => ByteData.sublistView(b)));
            }
            await text.load();
            final icons = FontLoader('MaterialIcons')
              ..addFont(File('${fonts.path}/MaterialIcons-Regular.otf')
                  .readAsBytes()
                  .then((b) => ByteData.sublistView(b)));
            await icons.load();
          }
        });
      }
      await tester.pumpWidget(
          RepaintBoundary(key: screenshotKey, child: NexaLedger(db: db)));
      await flush();
      expect(find.text('Synthetic Company'), findsOneWidget);
      final menu = find.byKey(const Key('workspace-floating-menu'));
      expect(menu, findsOneWidget);
      expect(
          tester.widget<FloatingActionButton>(menu).backgroundColor, nexaBlue);
      await capture('home');
      await tap(menu);
      expect(find.text('Workspace'), findsOneWidget);
      await capture('menu');
      await tap(find.widgetWithText(ListTile, 'Inventory').last);
      expect(find.byType(BusinessPage), findsOneWidget);
      final edit = find.byKey(ValueKey('edit-master-$product'));
      await tester.scrollUntilVisible(edit, 140,
          scrollable: find.byType(Scrollable).first);
      await tap(edit);
      final productName = find.byKey(const ValueKey('master-name'));
      await tap(productName);
      await tester.enterText(productName, 'Draft cable');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await openMenu('Home');
      expect(find.text('Leave this workspace?'), findsOneWidget);
      await tap(find.text('Stay here'));
      expect(tester.widget<TextField>(productName).controller!.text,
          'Draft cable');
      await openMenu('Home');
      await tap(find.text('Leave section'));
      expect(find.text('Synthetic Company'), findsOneWidget);
      await tester.runAsync(() async {
        expect((await db.query('products')).single['name'], 'Fixture cable');
      });
      await tap(find.byTooltip('Switch light or dark theme'));
      await capture('dark-home');
      await openMenu('Sales');
      await tap(find.text('New sale'));
      expect(find.text('Walk-in customer'), findsOneWidget);
      expect(find.text('None'), findsNothing);
      await tap(find.byKey(const Key('trade-new-party')));
      expect(find.text('New customer'), findsWidgets);
      await tester.enterText(find.byKey(const ValueKey('master-name')), 'Fixture New Buyer');
      await tester.enterText(find.byKey(const ValueKey('master-code')), '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tap(find.text('Save details'));
      expect(find.text('Fixture New Buyer'), findsOneWidget);
      await tester.runAsync(() async {
        expect((await db.query('parties')).single['name'], 'Fixture New Buyer');
        expect((await db.query('documents')).length, 1);
      });
      await tap(find.byKey(const Key('trade-choose-product')));
      final search = find.byKey(const Key('trade-product-search'));
      await tester.enterText(search, '000123');
      await tester.pumpAndSettle();
      await tap(find.text('Fixture cable').last);
      await tap(find.text('Add line'));
      await capture('pos');
      await tap(find.text('Review sale'));
      expect(find.byKey(const Key('confirm-trade-post')), findsOneWidget);
      await tap(find.text('Cancel'));
      await tester.runAsync(() async {
        expect((await db.query('documents')).length, 1);
      });
      await tap(find.text('Review sale'));
      await tap(find.byKey(const Key('confirm-trade-post')));
      await tester.runAsync(() async {
        expect(
            (await db.query('documents', where: 'kind=?', whereArgs: ['sale']))
                .length,
            1);
        expect((await db.query('products')).single['qty'], 4);
        final buyer=(await db.query('parties')).single;
        expect((await db.query('documents',where:'kind=?',whereArgs:['sale'])).single['party_id'],buyer['id']);
      });
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    }
  });
  testWidgets(
      'purchase picker uses acquisition price, credit requires supplier and review posts exactly once',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    late int p, s;
    await tester.runAsync(() async {
      db = await makeTradeDb(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate);
      p = await ProductCatalog(db).add('Sample stock', 'TEST', '9.99',
          const ProductDetails(barcode: '00001'));
      s = await MasterData(db).addParty('supplier', 'Fixture Supplier', '');
    });
    Future<void> flush() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
      }
    }

    Future<void> tap(Finder f) async {
      if (f.evaluate().isEmpty)
        await tester.scrollUntilVisible(f, 140,
            scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await flush();
    }

    try {
      await tester.pumpWidget(MaterialApp(
          theme: nexaTheme(Brightness.light),
          home: BusinessPage(db: db, module: 'Purchases')));
      await flush();
      await tap(find.byKey(const Key('trade-choose-product')));
      await tester.enterText(
          find.byKey(const Key('trade-product-search')), '00001');
      await tester.pumpAndSettle();
      await tap(find.text('Sample stock'));
      final cost = find.widgetWithText(TextField, 'Cost (RM)');
      expect(tester.widget<TextField>(cost).controller!.text, isEmpty);
      await tester.enterText(cost, '2.35');
      await tester.pumpAndSettle();
      await tap(find.text('Add line'));
      await tester.scrollUntilVisible(find.byKey(const Key('payment-credit')), -130,
          scrollable: find.byType(Scrollable).first);
      await tap(find.byKey(const Key('payment-credit')));
      await tap(find.text('Review purchase'));
      expect(find.byKey(const Key('confirm-trade-post')), findsNothing);
      await tester.runAsync(() async {
        expect(await db.query('documents'), isEmpty);
      });
      final party = find.byKey(const ValueKey('trade-party-0'));
      await tester.scrollUntilVisible(party, -140,
          scrollable: find.byType(Scrollable).first);
      await tap(party);
      await tap(find.text('Fixture Supplier').last);
      await tap(find.text('Review purchase'));
      await tap(find.byKey(const Key('confirm-trade-post')));
      await tester.runAsync(() async {
        final doc = (await db.query('documents')).single;
        expect(doc['kind'], 'purchase');
        expect(doc['party_id'], s);
        expect(doc['total'], 235);
        final stock =
            (await db.query('products', where: 'id=?', whereArgs: [p])).single;
        expect(stock['qty'], 1);
        expect(stock['stock_value'], 235);
        expect(stock['price'], 999);
        expect((await Ledger(db).partySummaries(false)).single['outstanding'],
            BigInt.from(235));
      });
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    }
  });
  test('history filters use payment and reversal state while stock search remains local',(){
    final rows=<Map<String,Object?>>[
      {'id':1,'credit':0,'kind':'sale','created':'2027-01-01'},
      {'id':2,'credit':1,'kind':'sale','created':'2027-01-02','reversed_by':3},
      {'id':3,'credit':1,'kind':'sale_reversal','created':'2027-01-03','reverses_id':2},
    ];
    expect(searchBusinessRows(rows,'',inventory:false,trade:true,tradeFilter:'Cash').single['id'],1);
    expect(searchBusinessRows(rows,'',inventory:false,trade:true,tradeFilter:'Reversed').map((r)=>r['id']),[2,3]);
    final stock=<Map<String,Object?>>[{'name':'Empty','qty':0},{'name':'Stock','qty':3}];
    expect(searchBusinessRows(stock,'',inventory:true,trade:false,inStockOnly:true).single['name'],'Stock');
  });

}
