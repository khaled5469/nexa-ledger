import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/opening_balance.dart';
import 'package:sqflite/sqflite.dart';

class OpeningFakeDb implements Database {
  @override
  Future<List<Map<String, Object?>>> query(String table,
          {bool? distinct,
          List<String>? columns,
          String? where,
          List<Object?>? whereArgs,
          String? groupBy,
          String? having,
          String? orderBy,
          int? limit,
          int? offset}) async =>
      [];
  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql,
          [List<Object?>? arguments]) async =>
      [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class OpeningFakeLedger extends Ledger {
  OpeningFakeLedger() : super(OpeningFakeDb());
  OpeningPlan? posted;
  @override
  Future<bool> canPostOpening() async => posted == null;
  @override
  Future<List<int>> postOpening(OpeningPlan plan) async {
    posted = plan;
    return [1];
  }
}

void main() {
  testWidgets(
      'opening cash draft review cancel then post, locked at narrow width',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ledger = OpeningFakeLedger();
    await tester
        .pumpWidget(MaterialApp(home: OpeningBalancePage(ledger: ledger)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('opening-amount')), '321.09');
    await tester.tap(find.text('Add opening item'));
    await tester.pumpAndSettle();
    expect(find.text('Net opening equity: RM 321.09'), findsOneWidget);
    final reason = find.byKey(const Key('opening-reason'));
    await tester.ensureVisible(reason);
    await tester.enterText(reason, 'Synthetic sample');
    final review = find.text('Review opening balances');
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('Post opening balances?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(ledger.posted, isNull);
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Post opening balances'));
    await tester.pumpAndSettle();
    expect(ledger.posted!.entries.single.amount, 32109);
    expect(
        find.text(
            'Opening setup is locked once any ledger document has been posted. Existing records are not changed.'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
