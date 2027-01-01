import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/cash_operations.dart';
import 'package:nexaledger/ledger.dart';
import 'package:sqflite/sqflite.dart';
class UnusedDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
class RecordingLedger extends Ledger {
  RecordingLedger():super(UnusedDatabase());
  final rows=<Map<String,Object?>>[];
  @override
  Future<List<Map<String,Object?>>> cashOperations() async => List.of(rows);
  @override
  Future<int> recordCash({required CashOperation operation,required int amount,required String memo}) async {
    rows.add({'id':1,'kind':operation==CashOperation.expense?'expense':'capital','total':amount,'memo':memo,'created':'2027-01-01T12:00:00Z'});return 1;
  }
}
void main() {
  testWidgets('cash form validates, confirms, cancels and submits correct operation', (tester) async {
    final ledger=RecordingLedger();
    await tester.pumpWidget(MaterialApp(home:CashOperationsPage(ledger:ledger)));await tester.pumpAndSettle();
    await tester.tap(find.text('Review & post'));await tester.pumpAndSettle();expect(find.text('Description required (1–250 characters)'),findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0),'24.50');await tester.enterText(find.byType(TextFormField).at(1),'Sample expense');
    await tester.tap(find.text('Review & post'));await tester.pumpAndSettle();expect(find.text('Post cash movement?'),findsOneWidget);
    await tester.tap(find.text('Cancel'));await tester.pumpAndSettle();expect(ledger.rows,isEmpty);
    await tester.tap(find.text('Review & post'));await tester.pumpAndSettle();await tester.tap(find.text('Post'));await tester.pumpAndSettle();
    expect(ledger.rows.single['total'],2450);expect(ledger.rows.single['memo'],'Sample expense');expect(ledger.rows.single['kind'],'expense');
  });
}
