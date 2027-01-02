import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/stock_count.dart';
import 'package:sqflite/sqflite.dart';

class FakeStockDatabase implements Database {
  final stock = <String, Object?>{
    'id': 1,
    'sku': 'S1',
    'name': 'Sample product',
    'qty': 10,
    'stock_value': 1000,
    'price': 240,
  };
  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async => [Map.of(stock)];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeStockLedger extends Ledger {
  FakeStockLedger(this.fake) : super(fake);
  final FakeStockDatabase fake;
  final events = <Map<String, Object?>>[];
  @override
  Future<List<Map<String, Object?>>> stockCounts(int productId) async =>
      List.of(events);
  @override
  Future<int> recordStockCount({
    required int productId,
    required int expectedQty,
    required int expectedValue,
    required int countedQty,
    required int addedUnitCost,
    required String reason,
  }) async {
    final plan = StockCountPlan(
      beforeQty: expectedQty,
      beforeValue: expectedValue,
      afterQty: countedQty,
      addedUnitCost: addedUnitCost,
    );
    events.add({
      'id': 1,
      'before_qty': expectedQty,
      'after_qty': countedQty,
      'before_value': expectedValue,
      'after_value': plan.afterValue,
      'memo': reason,
    });
    fake.stock['qty'] = countedQty;
    fake.stock['stock_value'] = plan.afterValue;
    return 1;
  }
}

void main() {
  testWidgets(
    'count form confirms, cancels, requires added cost, posts and reloads stock',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final ledger = FakeStockLedger(FakeStockDatabase());
      await tester.pumpWidget(
        MaterialApp(home: StockCountPage(ledger: ledger, productId: 1)),
      );
      await tester.pumpAndSettle();
      expect(find.text('S1 · 10 units · RM 10.00 stock value'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('counted-stock')), '12');
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('count-reason')),
        'Found stock',
      );
      final review = find.text('Review & post count');
      await tester.scrollUntilVisible(review,150,scrollable:find.byType(Scrollable).first);
      await tester.ensureVisible(review);await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();
      expect(find.text('Enter a verified positive cost'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('count-cost')),-120,scrollable:find.byType(Scrollable).first);
      await tester.ensureVisible(find.byKey(const Key('count-cost')));await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('count-cost')), '1.50');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(review,150,scrollable:find.byType(Scrollable).first);
      await tester.ensureVisible(review);await tester.pumpAndSettle();
      await tester.tap(review);
      await tester.pumpAndSettle();
      expect(find.text('Post stock adjustment?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ledger.events, isEmpty);
      await tester.ensureVisible(review);await tester.pumpAndSettle();await tester.tap(review);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Post count'));
      await tester.pumpAndSettle();
      expect(ledger.events.single['after_value'], 1300);
      expect(ledger.events.single['memo'], 'Found stock');
      expect(ledger.fake.stock['qty'], 12);
    },
  );
}
