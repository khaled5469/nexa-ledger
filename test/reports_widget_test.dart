import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/reports.dart';
import 'package:sqflite/sqflite.dart';

class UnusedDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('reports switch real period and distinguish cumulative figures',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <ReportRange?>[];
    Future<ReportSnapshot> load(ReportRange? range) async {
      requests.add(range);
      final open = AccountTotals(),
          period = AccountTotals(),
          close = AccountTotals();
      period.add('6000', range == null ? 100 : 200, 0);
      period.add('1000', 0, range == null ? 100 : 200);
      close.add('1000', 5000, 0);
      close.add('3000', 0, 5000);
      close.add('6000', range == null ? 100 : 200, 0);
      close.add('1000', 0, range == null ? 100 : 200);
      if (range != null) {
        open.add('1000', 5000, 0);
        open.add('3000', 0, 5000);
      }
      return ReportSnapshot(opening: open, period: period, closing: close);
    }

    await tester.pumpWidget(MaterialApp(
        home: ReportsPage(
            db: UnusedDatabase(),
            loader: load,
            clock: () => DateTime(2027, 1, 12))));
    await tester.pumpAndSettle();
    expect(requests.single, isNull);
    expect(find.text('Profit and loss · selected period'), findsOneWidget);
    await tester.tap(find.text('This month'));
    await tester.pumpAndSettle();
    expect(requests.last!.start, DateTime(2027, 1, 1));
    expect(requests.last!.endExclusive, DateTime(2027, 2, 1));
    expect(find.text('This month'), findsOneWidget);
    await tester.tap(find.text('This year'));
    await tester.pumpAndSettle();
    expect(requests.last!.endExclusive, DateTime(2028, 1, 1));
    await tester.tap(find.text('All time'));
    await tester.pumpAndSettle();
    expect(requests.last, isNull);
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    expect(find.text('Custom report dates'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests.last, isNull);
    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('report-start')), '15/02/2027');
    await tester.enterText(find.byKey(const Key('report-end')), '01/02/2027');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(find.text('End date precedes start'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('report-end')), '28/02/2027');
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(requests.last!.start, DateTime(2027, 2, 15));
    expect(requests.last!.endExclusive, DateTime(2027, 3, 1));
  });
}
