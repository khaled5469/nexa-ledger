import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/statement.dart';
import 'package:sqflite/sqflite.dart';

class FakeStatementDb implements Database {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeStatementLedger extends Ledger {
  FakeStatementLedger() : super(FakeStatementDb());
  final rows = <Map<String, Object?>>[
    {
      'id': 1,
      'kind': 'opening_receivable',
      'total': 5000,
      'created': '2027-01-02',
      'memo': 'Initial',
    },
    {
      'id': 2,
      'kind': 'receipt',
      'total': 2000,
      'created': '2027-01-02',
      'reversed_by': null,
    },
  ];
  @override
  Future<List<Map<String, Object?>>> statement(int partyId) async =>
      rows.map((r) => Map<String, Object?>.of(r)).toList();
  @override
  Future<int> reverseSettlement({
    required int partyId,
    required int originalId,
    required int expectedAmount,
    required String reason,
  }) async {
    expect(partyId, 7);
    expect(originalId, 2);
    expect(expectedAmount, 2000);
    rows[1]['reversed_by'] = 3;
    rows.add({
      'id': 3,
      'kind': 'receipt_reversal',
      'total': 2000,
      'created': '2027-01-02',
      'reverses_id': 2,
      'memo': reason,
    });
    return 3;
  }

  @override
  Future<int> settle({required int partyId, required int amount}) async {
    rows.add({
      'id': 4,
      'kind': 'receipt',
      'total': amount,
      'created': '2027-01-02',
    });
    return 4;
  }
}

void main() {
  testWidgets(
    'at 320px review, cancel, required reason, corrected outstanding and retained audit',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final ledger = FakeStatementLedger();
      await tester.pumpWidget(
        MaterialApp(
          home: StatementPage(
            ledger: ledger,
            partyId: 7,
            name: 'Sample buyer',
            customer: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Outstanding: RM 30.00'), findsOneWidget);
      final action = find.byKey(const ValueKey('reverse-settlement-2'));
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Reverse receipt?'), findsOneWidget);
      await tester.tap(find.text('Post reversal'));
      await tester.pumpAndSettle();
      expect(find.text('Reason required'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ledger.rows.length, 2);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('settlement-reason')),
        'Incorrect receipt',
      );
      await tester.tap(find.text('Post reversal'));
      await tester.pumpAndSettle();
      expect(find.text('Outstanding: RM 50.00'), findsOneWidget);
      expect(find.text('Reversed by #3'), findsOneWidget);
      expect(find.byKey(const ValueKey('reverse-settlement-2')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('settlement-amount')));
      await tester.enterText(
        find.byKey(const Key('settlement-amount')),
        '5.00',
      );
      await tester.tap(find.text('Review receipt'));
      await tester.pumpAndSettle();
      expect(find.text('Post receipt?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(ledger.rows.length, 3);
      await tester.tap(find.text('Review receipt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Post settlement'));
      await tester.pumpAndSettle();
      expect(find.text('Outstanding: RM 45.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
