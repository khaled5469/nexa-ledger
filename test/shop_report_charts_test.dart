import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/agriculture_demo.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/report_charts.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/reports.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

ClosedReportMonth _month(DateTime date, int sales, int result,
    {bool covered = true}) {
  final totals = AccountTotals();
  if (sales > 0) {
    totals.add('1000', sales, 0);
    totals.add('4000', 0, sales);
  }
  final expenses = sales - result;
  if (expenses > 0) {
    totals.add('6000', expenses, 0);
    totals.add('1000', 0, expenses);
  }
  return ClosedReportMonth(date, totals, coveredFromStart: covered);
}

ShopStatus status(int sales, int result,
        {int priorSales = 10000, int priorResult = 2000}) =>
    ShopPerformance.assess([
      _month(DateTime(2026, 10), priorSales, priorResult),
      _month(DateTime(2026, 11), sales, result),
    ]).status;

void main() {
  sqfliteFfiInit();
  test('statuses have explicit mutually-exclusive integer cutoffs', () {
    expect(status(12000, 2500), ShopStatus.good);
    expect(status(10000, 2000), ShopStatus.stagnant);
    expect(status(10500, 2100), ShopStatus.stagnant); // exactly 5%
    expect(status(10501, 2100), ShopStatus.good);
    expect(status(10000, -201), ShopStatus.bad);
    expect(status(10000, -200), ShopStatus.balanced); // exactly -2%
    expect(status(10000, 200), ShopStatus.balanced);
    expect(status(10000, 201), ShopStatus.balanced); // profitable, result down
    expect(status(9400, 1850), ShopStatus.bad); // both materially down
    expect(status(9400, 2050), ShopStatus.balanced);
    expect(status(0, -500), ShopStatus.bad);
    expect(status(10000, 2000, priorSales: 0, priorResult: -500),
        ShopStatus.unavailable);
    expect(ShopPerformance.assess([]).status, ShopStatus.unavailable);
    expect(
        ShopPerformance.assess([
          _month(DateTime(2026, 10), 10000, 2000, covered: false),
          _month(DateTime(2026, 11), 12000, 3000)
        ]).status,
        ShopStatus.unavailable);
    expect(
        ShopPerformance.assess([
          _month(DateTime(2026, 10), 0, 0),
          _month(DateTime(2026, 11), 10000, 1000)
        ]).status,
        ShopStatus.unavailable);
    expect(
        ShopPerformance.assess([
          _month(DateTime(2026, 9), 10000, 2000),
          _month(DateTime(2026, 11), 12000, 3000),
        ]).status,
        ShopStatus.unavailable);
    final broken = AccountTotals()..add('4000', 0, 1000);
    expect(
        ShopPerformance.assess([
          _month(DateTime(2026, 10), 10000, 2000),
          ClosedReportMonth(DateTime(2026, 11), broken, coveredFromStart: true)
        ]).status,
        ShopStatus.unavailable);
  });

  test('chart ratio stays finite and signed with extremely large exact values',
      () {
    final high = BigInt.one << 200, low = -(BigInt.one << 199);
    final scale = ReportChartScale([high, low, BigInt.zero]);
    expect(scale.fraction(low), 0);
    expect(scale.fraction(high), 1);
    expect(scale.fraction(BigInt.zero), closeTo(1 / 3, 0.000002));
    expect(ReportChartScale([BigInt.zero]).fraction(BigInt.zero), 0);
  });

  Future<Database> fixture() async {
    final db = await openNexaDatabase(inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate, singleInstance: false);
    await db.insert('company', {'id': 1, 'name': 'Synthetic chart sample'});
    final p = await db.insert(
        'products', {'sku': 'SYN', 'name': 'Synthetic stock', 'price': 100});
    final l = Ledger(db);
    Future<void> date(int id, DateTime t) async =>
        db.update('documents', {'created': t.toUtc().toIso8601String()},
            where: 'id=?', whereArgs: [id]);
    await date(
        await l.recordCash(
            operation: CashOperation.ownerContribution,
            amount: 100000,
            memo: 'Synthetic'),
        DateTime(2026, 7, 1));
    await date(
        await l
            .trade(sale: false, credit: false, lines: [TradeLine(p, 1000, 30)]),
        DateTime(2026, 10, 1));
    await date(
        await l
            .trade(sale: true, credit: false, lines: [TradeLine(p, 100, 100)]),
        DateTime(2026, 10, 2));
    await date(
        await l.recordCash(
            operation: CashOperation.expense,
            amount: 5000,
            memo: 'Synthetic rent'),
        DateTime(2026, 10, 3));
    await date(
        await l
            .trade(sale: true, credit: false, lines: [TradeLine(p, 120, 100)]),
        DateTime(2026, 11, 2));
    await date(
        await l.recordCash(
            operation: CashOperation.expense,
            amount: 5400,
            memo: 'Synthetic rent'),
        DateTime(2026, 11, 3));
    // Current December is partial; must not affect closed month chart/status.
    await date(
        await l.recordCash(
            operation: CashOperation.expense,
            amount: 90000,
            memo: 'Synthetic current'),
        DateTime(2026, 12, 5));
    return db;
  }

  test(
      'one actual ledger scan separates selected period and six complete months, exact cash and results',
      () async {
    final db = await fixture();
    try {
      final s = await loadReport(db, ReportRange.month(DateTime(2026, 12, 10)),
          performanceAsOf: DateTime(2026, 12, 10));
      expect(s.closedMonths.length, 6);
      expect(s.closedMonths.last.month, DateTime(2026, 11, 1));
      expect(s.closedMonths.last.revenue, BigInt.from(12000));
      expect(s.closedMonths.last.result, BigInt.from(3000));
      expect(
          s.closedMonths[s.closedMonths.length - 2].result, BigInt.from(2000));
      expect(ShopPerformance.assess(s.closedMonths).status, ShopStatus.good);
      expect(s.period.operatingResult, BigInt.from(-90000));
      expect(s.cashReceived, BigInt.zero);
      expect(s.cashPaid, BigInt.from(90000));
      expect(s.cashMovement, s.cashReceived - s.cashPaid);
      expect(s.closing.reconciles, isTrue);
      final a = await loadReport(db, ReportRange.month(DateTime(2026, 10)),
          performanceAsOf: DateTime(2026, 12, 10));
      expect(a.cashReceived, BigInt.from(10000));
      expect(a.cashPaid, BigInt.from(35000));
      expect(a.cashMovement, BigInt.from(-25000));
      expect(ShopPerformance.assess(a.closedMonths).status, ShopStatus.good);
    } finally {
      await db.close();
    }
  });

  test('setup cash is not a cash receipt; posted movements reconcile',
      () async {
    final db = await openNexaDatabase(inMemoryDatabasePath,
        factory: databaseFactoryFfiNoIsolate, singleInstance: false);
    try {
      final l = Ledger(db);
      await l.postOpening(OpeningPlan(
          [const OpeningEntry(OpeningKind.cash, 10000)], 'Synthetic opening'));
      await l.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 4000,
          memo: 'Synthetic contribution');
      await l.recordCash(
          operation: CashOperation.expense,
          amount: 700,
          memo: 'Synthetic expense');
      final s = await loadReport(db, null);
      expect(s.openingSetupCash, BigInt.from(10000));
      expect(s.cashReceived, BigInt.from(4000));
      expect(s.cashPaid, BigInt.from(700));
      expect(s.cashMovement, s.cashReceived - s.cashPaid);
      expect(s.closing.balance('1000'), BigInt.from(13300));
    } finally {
      await db.close();
    }
  });
  test(
      'Sri Lenggeng synthetic demo charts match independent selected month reads',
      () async {
    final now = DateTime(2027, 1, 2, 8);
    final db = await openAgricultureDemo(
        factory: databaseFactoryFfiNoIsolate, asOf: now);
    try {
      final s = await loadReport(db, null, performanceAsOf: now);
      expect(s.closedMonths.length, 6);
      for (final month in s.closedMonths) {
        expect(month.comparable, isTrue);
        final separate = await loadReport(db, ReportRange.month(month.month));
        expect(month.revenue, -separate.period.balance('4000'));
        expect(month.result, separate.period.operatingResult);
        expect(month.totals.debits, separate.period.debits);
        expect(month.totals.credits, separate.period.credits);
      }
      expect(s.closedMonths.last.month, DateTime(2026, 12, 1));
      expect(ShopPerformance.assess(s.closedMonths).status,
          isNot(ShopStatus.unavailable));
    } finally {
      await db.close();
    }
  });

  testWidgets('empty data and large text stay readable at a narrow viewport',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final months = [
      for (var i = 1; i <= 6; i++)
        ClosedReportMonth(DateTime(2026, i), AccountTotals(),
            coveredFromStart: false)
    ];
    await tester.pumpWidget(MaterialApp(
      theme: nexaTheme(Brightness.dark),
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.8)),
          child: child!),
      home: Scaffold(
          body: SingleChildScrollView(
              child: ShopPerformanceCard(months: months))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Insufficient data'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('How the indicator works'), 160,
        scrollable: find.byType(Scrollable).first, maxScrolls: 40);
    await tester.tap(find.text('How the indicator works'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final theme in [Brightness.light, Brightness.dark]) {
    testWidgets(
        'actual reports render signed charts and clear status at 320px ${theme.name}',
        (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late Database db;
      await tester.runAsync(() async {
        db = await fixture();
      });
      try {
        await tester.pumpWidget(MaterialApp(
            theme: nexaTheme(theme),
            home: ReportsPage(db: db, clock: () => DateTime(2026, 12, 10))));
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)));
          await tester.pumpAndSettle();
        }
        await tester.scrollUntilVisible(
            find.byKey(const Key('shop-performance-status')), 100,
            scrollable: find.byType(Scrollable).first);
        expect(find.text('Good'), findsOneWidget);
        await tester.scrollUntilVisible(
            find.byKey(const Key('closed-month-chart')), 160,
            scrollable: find.byType(Scrollable).first);
        expect(find.byKey(const Key('closed-month-chart')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(find.text('Profit and loss chart'), 200,
            scrollable: find.byType(Scrollable).first, maxScrolls: 40);
        expect(find.text('Profit and loss chart'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Cash in / out chart'), 200,
            scrollable: find.byType(Scrollable).first, maxScrolls: 40);
        expect(find.text('Cash in / out chart'), findsOneWidget);
        await tester.scrollUntilVisible(
            find.text('Posted financial position'), 200,
            scrollable: find.byType(Scrollable).first, maxScrolls: 40);
        expect(find.text('Posted financial position'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => db.close());
      }
    });
  }
}
