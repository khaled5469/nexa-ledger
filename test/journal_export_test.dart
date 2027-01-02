import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/account_ledger.dart';
import 'package:nexaledger/accounting.dart';
import 'package:nexaledger/journal_export.dart';
import 'package:nexaledger/ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'trade_reversal_test.dart' show makeTradeDb;

void main() {
  sqfliteFfiInit();

  test(
      'CSV text quotes and prevents spreadsheet formula execution; exact sen remains decimal',
      () {
    expect(journalCsvText('A, "B"'), '"A, ""B"""');
    for (final value in [
      '=1+1',
      ' +1',
      '-1',
      '@sum(A1)',
      '\tplain',
      '\ntext',
      '\ufeff=1'
    ]) {
      expect(journalCsvText(value).startsWith('"\''), true, reason: value);
    }
    expect(journalCsvMoney(BigInt.from(9000000000000001)), '90000000000000.01');
    expect(journalCsvMoney(BigInt.zero), '0.00');
  });

  test(
      'filtered whole journal CSV exports all matching lines beyond page limit, not other postings',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final ledger = Ledger(db);
      for (var i = 0; i < 51; i++) {
        await ledger.recordCash(
            operation: CashOperation.ownerContribution,
            amount: 10001,
            memo: 'Fixture, "capital"');
      }
      await ledger.recordCash(
          operation: CashOperation.expense, amount: 555, memo: 'Do not export');
      final before = await db.query('journal');
      final view = (await loadJournalRegister(db)).filtered(query: 'fixture');
      expect(view.entries.length, 51);
      expect(view.debit, BigInt.from(510051));
      var shares = 0;
      await shareJournalCsv(db, view, query: 'fixture',
          shareBytes: (bytes, name, subject) async {
        shares++;
        final csv = utf8.decode(bytes);
        expect(name, 'NexaLedger-general-journal.csv');
        expect(subject, contains('private'));
        expect(
            csv.split('\r\n').where((s) => s.contains('Fixture')).length, 102);
        expect(csv, contains('"Fixture, ""capital"""'));
        expect(csv, contains('100.01,0.00'));
        expect(csv, contains('0.00,100.01'));
        expect(csv, isNot(contains('Do not export')));
        expect(csv, startsWith('Posting date (local)'));
      });
      expect(shares, 1);
      expect(await db.query('journal'), before);
    } finally {
      await db.close();
    }
  });

  test(
      'stale or unbalanced whole journal is not shared; same total changed account line rejected',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final ledger = Ledger(db);
      final id = await ledger.recordCash(
          operation: CashOperation.expense, amount: 1250, memo: '=Unsafe memo');
      final original =
          (await loadJournalRegister(db)).filtered(query: 'Unsafe');
      expect(
          utf8.decode(buildJournalCsv(original)), contains('"\'=Unsafe memo"'));
      var shares = 0;
      Future<void> callback(Uint8List b, String n, String s) async {
        shares++;
      }

      await db.update('documents', {'memo': 'Unsafe changed'},
          where: 'id=?', whereArgs: [id]);
      await expectLater(
          shareJournalCsv(db, original, query: 'Unsafe', shareBytes: callback),
          throwsStateError);
      final current = (await loadJournalRegister(db)).filtered(query: 'Unsafe');
      await db.update('journal', {'account': '3100'},
          where: 'document_id=? AND account=?', whereArgs: [id, '6000']);
      await expectLater(
          shareJournalCsv(db, current, query: 'Unsafe', shareBytes: callback),
          throwsStateError);
      final updated = (await loadJournalRegister(db)).filtered(query: 'Unsafe');
      await db.update('journal', {'credit': 1249},
          where: 'document_id=? AND account=?', whereArgs: [id, '1000']);
      await expectLater(
          shareJournalCsv(db, updated, query: 'Unsafe', shareBytes: callback),
          throwsStateError);
      expect(shares, 0);
    } finally {
      await db.close();
    }
  });

  test(
      'unbalanced hidden postings or departed review never open the share sheet',
      () async {
    final db = await makeTradeDb(inMemoryDatabasePath);
    try {
      final ledger = Ledger(db);
      await ledger.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10000,
          memo: 'Selected fixture');
      final hidden = await ledger.recordCash(
          operation: CashOperation.expense,
          amount: 100,
          memo: 'Hidden fixture');
      final reviewed =
          (await loadJournalRegister(db)).filtered(query: 'Selected fixture');
      var shares = 0;
      Future<void> callback(Uint8List b, String n, String s) async {
        shares++;
      }

      await shareJournalCsv(db, reviewed,
          query: 'Selected fixture',
          shareBytes: callback,
          stillHere: () => false);
      expect(shares, 0);
      await db.update('journal', {'credit': 99},
          where: 'document_id=? AND account=?', whereArgs: [hidden, '1000']);
      expect(
          (await loadJournalRegister(db))
              .filtered(query: 'Selected fixture')
              .balances,
          true);
      await expectLater(
          shareJournalCsv(db, reviewed,
              query: 'Selected fixture', shareBytes: callback),
          throwsStateError);
      expect(shares, 0);
    } finally {
      await db.close();
    }
  });

  testWidgets(
      '320px actual export review cancel and confirm shares selected CSV',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late Database db;
    var shares = 0;
    String? csv;
    await tester.runAsync(() async {
      db = await makeTradeDb(inMemoryDatabasePath,
          factory: databaseFactoryFfiNoIsolate);
      final ledger = Ledger(db);
      await ledger.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 10000,
          memo: 'Unselected startup');
      await ledger.recordCash(
          operation: CashOperation.expense,
          amount: 1250,
          memo: 'Selected utilities');
    });
    Future<void> flush() async {
      for (var i = 0; i < 7; i++) {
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

    try {
      await tester.pumpWidget(MaterialApp(
          home: GeneralJournalRegisterPage(
              db: db,
              shareBytes: (bytes, name, subject) async {
                shares++;
                csv = utf8.decode(bytes);
              })));
      await flush();
      final search = find.byKey(const Key('journal-register-search'));
      await tester.enterText(search, 'Selected utilities');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final export = find.byKey(const Key('journal-register-export'));
      await tester.scrollUntilVisible(export, 120,
          scrollable: find.byType(Scrollable).first);
      await tap(export);
      expect(find.text('Share journal CSV?'), findsOneWidget);
      await tap(find.text('Cancel'));
      expect(shares, 0);
      await tap(export);
      await tap(find.text('Share CSV'));
      expect(shares, 1);
      expect(csv, contains('Selected utilities'));
      expect(csv, isNot(contains('Unselected startup')));
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => db.close());
    }
  });
}
