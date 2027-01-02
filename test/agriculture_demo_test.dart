import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/agriculture_demo.dart';
import 'package:nexaledger/agriculture_demo_save.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/invoice.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final factory = databaseFactoryFfiNoIsolate;
  final asOf = DateTime(2027, 1, 2, 8);
  sqfliteFfiInit();

  test(
    'five-year agriculture demo reconciles; real and demo handles never mix',
    () async {
      final real = await openNexaDatabase(
        inMemoryDatabasePath,
        factory: factory,
        singleInstance: false,
      );
      await MasterData(real).createCompany('Fixture real company');
      await ProductCatalog(real)
          .add('Actual fixture', 'REAL', '1.25', const ProductDetails());
      final demo = await openAgricultureDemo(factory: factory, asOf: asOf);
      final temp = await Directory.systemTemp.createTemp('nexa-demo-verify-');
      try {
        expect(identical(real, demo), isFalse);
        expect(
          (await demo.query('company')).single['name'],
          agricultureDemoCompany,
        );
        final products = await ProductCatalog(demo).load();
        expect(products.length, 32);
        expect(
          products.map((r) => r['name']),
          containsAll([
            'Benih Cili Padi',
            'Cocopeat Block 5kg',
            'Baja NPK 15-15-15 25kg',
            'Cangkul Kebun',
            'Paip PE 16mm',
          ]),
        );
        expect(products.where((r) => r['qty'] == 0), isNotEmpty);
        expect(products.where(isLowStock), isNotEmpty);
        expect(
          products.every((r) => r['barcode'].toString().startsWith('DEMO')),
          isTrue,
        );
        final docs = await demo.query('documents', orderBy: 'id');
        expect(docs.length, greaterThan(800));
        final dates = docs
            .map((r) => DateTime.parse(r['created'] as String).toLocal())
            .toList();
        expect(dates.first.year, 2022);
        expect(dates.last.year, 2027);
        expect(dates.every((d) => !d.isAfter(asOf)), isTrue);
        for (var i = 1; i < dates.length; i++) {
          expect(dates[i].isBefore(dates[i - 1]), isFalse);
        }
        final kinds = docs.map((r) => r['kind']).toSet();
        expect(
          kinds,
          containsAll([
            'sale',
            'purchase',
            'receipt',
            'payment',
            'capital',
            'drawing',
            'expense',
          ]),
        );
        final journals = await Ledger(demo).balances();
        int net(String account) {
          final row = journals.firstWhere((r) => r['account'] == account);
          return (row['debit'] as int) - (row['credit'] as int);
        }

        expect(
          journals.fold<int>(
            0,
            (sum, r) => sum + (r['debit'] as int) - (r['credit'] as int),
          ),
          0,
        );
        expect(
          net('1200'),
          products.fold<int>(0, (sum, r) => sum + (r['stock_value'] as int)),
        );
        expect(net('1000'), greaterThan(0));
        expect(net('1100'), greaterThan(0));
        expect(net('2000'), lessThan(0));
        final snapshotPath = '${temp.path}/sample.db';
        await demo.execute('VACUUM INTO ?', [snapshotPath]);
        final snapshot = await RestoreSnapshot.read(
          snapshotPath,
          factory: factory,
        );
        expect(snapshot.company, agricultureDemoCompany);
        expect(snapshot.documents, docs.length);
        final demoPath = File('${temp.path}/$agricultureDemoSaveName');
        await writeAgricultureDemoSave(demo, demoPath);
        final verified =
            await AgricultureDemoSave.read(demoPath.path, factory: factory);
        expect(verified.documentCount, docs.length);
        await expectLater(RestoreSnapshot.read(demoPath.path, factory: factory),
            throwsA(anything));
        await expectLater(verified.replaceDemo(real), throwsStateError);
        await expectLater(
            writeAgricultureDemoSave(
                real, File('${temp.path}/should-not-exist')),
            throwsStateError);
        final deliverable = Platform.environment['NEXA_DEMO_SAVE_PATH'];
        if (deliverable != null) await demoPath.copy(deliverable);
        final tampered = jsonDecode(await demoPath.readAsString()) as Map;
        tampered['sha256'] = List.filled(64, '0').join();
        final badFile = await File('${temp.path}/bad.nexademo')
            .writeAsString(jsonEncode(tampered));
        await expectLater(
            AgricultureDemoSave.read(badFile.path, factory: factory),
            throwsFormatException);
        final saleId = docs.lastWhere((d) => d['kind'] == 'sale')['id'] as int;
        expect(
            (await loadInvoice(demo, saleId)).company, 'DEMO - Sri Lenggeng');

        // Exercise normal mutation on the sample without touching the real DB.
        await Ledger(demo).recordCash(
          operation: CashOperation.expense,
          amount: 123,
          memo: 'Practice expense',
        );
        expect(
          (await real.query('company')).single['name'],
          'Fixture real company',
        );
        expect((await real.query('products')).single['sku'], 'REAL');
        expect(await real.query('documents'), isEmpty);
        await verified.replaceDemo(demo);
        expect((await demo.query('documents')).length, docs.length);
        expect((await real.query('products')).single['sku'], 'REAL');
      } finally {
        await demo.close();
        await real.close();
        await temp.delete(recursive: true);
      }
    },
  );

  testWidgets(
    'actual company home opens isolated demo; banner follows routes; exit preserves real DB',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Directory temp;
      late Database real;
      await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp('nexa-demo-ui-');
        real = await openNexaDatabase(
          '${temp.path}/real.db',
          factory: factory,
          singleInstance: false,
        );
        await MasterData(real).createCompany('Private fixture only');
        await ProductCatalog(real)
            .add('Real product', 'REAL', '10', const ProductDetails());
      });
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 300; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)),
          );
          await tester.pump(const Duration(milliseconds: 80));
          if (finder.evaluate().isNotEmpty) {
            await tester.pump(const Duration(milliseconds: 500));
            return;
          }
        }
        fail('Workspace did not load: $finder');
      }

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(finder);
        await tester.pump(const Duration(milliseconds: 500));
      }

      try {
        await tester.pumpWidget(NexaLedger(db: real, demoFactory: factory));
        await waitFor(find.text('Private fixture only'));
        await tap(find.byKey(const Key('agri-demo-toggle')));
        await waitFor(find.text(agricultureDemoCompany));
        expect(find.byKey(const Key('agri-demo-banner')), findsOneWidget);
        expect(find.text('Private fixture only'), findsNothing);
        final demo = tester.widget<CompanyHome>(find.byType(CompanyHome)).db;
        expect(identical(demo, real), isFalse);
        await tester.runAsync(() async {
          expect(await real.query('documents'), isEmpty);
          expect((await demo.query('products')).length, 32);
          await Ledger(demo).recordCash(
            operation: CashOperation.expense,
            amount: 200,
            memo: 'UI demo test only',
          );
        });
        final menu = find.byKey(const Key('workspace-floating-menu'));
        await tap(menu);
        await tap(find.widgetWithText(ListTile, 'Inventory').last);
        await waitFor(find.byType(BusinessPage));
        await waitFor(find.byKey(const Key('inventory-list-sliver')));
        await tester.scrollUntilVisible(find.text('Baja Buah 1kg'), 140,
            scrollable: find.byType(Scrollable).first);
        await waitFor(find.text('Baja Buah 1kg'));
        expect(find.byKey(const Key('agri-demo-banner')), findsOneWidget);
        expect(find.text('Real product'), findsNothing);
        await tap(find.byTooltip('Back'));
        await waitFor(find.text(agricultureDemoCompany));
        await tap(find.byKey(const Key('agri-demo-save')));
        await waitFor(find.byKey(const Key('load-agri-demo')));
        expect(find.byKey(const Key('export-agri-demo')), findsOneWidget);
        expect(find.byKey(const Key('agri-demo-banner')), findsOneWidget);
        await tap(find.byTooltip('Back'));
        await waitFor(find.byKey(const Key('agri-demo-toggle')));
        await tap(find.byKey(const Key('agri-demo-toggle')));
        expect(find.text('Exit agriculture demo?'), findsOneWidget);
        await tap(find.text('Stay in demo'));
        expect(tester.widget<CompanyHome>(find.byType(CompanyHome)).isDemo,
            isTrue);
        await tap(find.byKey(const Key('agri-demo-toggle')));
        await tap(find.text('Exit demo'));
        await waitFor(find.text('Private fixture only'));
        expect(find.byKey(const Key('agri-demo-banner')), findsNothing);
        expect(tester.widget<CompanyHome>(find.byType(CompanyHome)).db, real);
        await tester.runAsync(() async {
          expect(await real.query('documents'), isEmpty);
          expect((await real.query('products')).single['sku'], 'REAL');
        });
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async {
          await real.close();
          await temp.delete(recursive: true);
        });
      }
    },
  );
  testWidgets(
      'demo import confirmation replaces only the practice DB and closes the save route',
      (tester) async {
    late Database demo;
    late Directory temp;
    late String path;
    late int count;
    await tester.runAsync(() async {
      temp = await Directory.systemTemp.createTemp('demo-save-route-');
      demo = await openAgricultureDemo(factory: factory, asOf: asOf);
      path = '${temp.path}/$agricultureDemoSaveName';
      count = (await demo.query('documents')).length;
      await writeAgricultureDemoSave(demo, File(path));
      await Ledger(demo).recordCash(
          operation: CashOperation.expense,
          amount: 123,
          memo: 'Practice before restore');
    });
    Future<void> waitFor(Finder f) async {
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 80));
        if (f.evaluate().isNotEmpty) {
          await tester.pump(const Duration(milliseconds: 500));
          return;
        }
      }
      fail('Import route did not settle: $f');
    }

    try {
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                      body: Center(
                          child: TextButton(
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => AgricultureDemoSavePage(
                                  db: demo,
                                  factory: factory,
                                  pickFile: () async => path,
                                ))),
                    child: const Text('Open demo save'),
                  ))))));
      await tester.tap(find.text('Open demo save'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('load-agri-demo')));
      await tester.pump();
      await waitFor(find.text('Replace demo practice records?'));
      await tester.tap(find.text('Load demo save'));
      await tester.pump();
      await waitFor(find.text('Open demo save'));
      expect(find.byType(AgricultureDemoSavePage), findsNothing);
      await tester.runAsync(() async {
        expect((await demo.query('documents')).length, count);
      });
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await demo.close();
        await temp.delete(recursive: true);
      });
    }
  });
}
