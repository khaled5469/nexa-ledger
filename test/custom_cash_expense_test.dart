import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/account_ledger.dart';
import 'package:nexaledger/custom_accounts.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/dashboard.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'trade_reversal_test.dart' show makeTradeDb;

Future<Database> fixture([String path = inMemoryDatabasePath]) async {
  final db = await openNexaDatabase(
    path,
    factory: databaseFactoryFfi,
    singleInstance: false,
  );
  await db.insert('company', {'id': 1, 'name': 'Synthetic'});
  final chart = CustomExpenseChart(db);
  await chart.create(code: 6001, name: 'Rent');
  await chart.create(code: 6002, name: 'Electricity');
  return db;
}

Future<int> expense(Database db, {String code = '6001', int amount = 1234}) =>
    Ledger(db).recordCash(
      operation: CashOperation.expense,
      amount: amount,
      memo: 'Synthetic expense',
      expenseAccount: code,
    );
void main() {
  sqfliteFfiInit();
  test(
      'ordinary cash expenses use exact selected active account, generic default and actual cash ledger only',
      () async {
    final db = await fixture();
    try {
      final ledger = Ledger(db);
      final defaultId = await ledger.recordCash(
        operation: CashOperation.expense,
        amount: 500,
        memo: 'General',
      );
      final review = await ledger.reviewCash(
        operation: CashOperation.expense,
        amount: 1234,
        memo: 'Rent paid',
        expenseAccount: '6001',
      );
      expect(review.expenseName, 'Rent');
      expect(review.date.isUtc, true);
      expect((await db.query('documents')).length, 1);
      final id = await review.post();
      await expectLater(review.post(), throwsStateError);
      final original = (await db.query(
        'documents',
        where: 'id=?',
        whereArgs: [id],
      ))
          .single;
      expect(original['created'], review.date.toIso8601String());
      expect(
        (await db.query(
          'journal',
          where: 'document_id=?',
          whereArgs: [defaultId],
        ))
            .map((r) => r['account']),
        ['6000', '1000'],
      );
      expect(
        (await db.query(
          'journal',
          where: 'document_id=?',
          whereArgs: [id],
        ))
            .map((r) => [r['account'], r['debit'], r['credit']]),
        [
          ['6001', 1234, 0],
          ['1000', 0, 1234],
        ],
      );
      final r = await loadReport(db, null);
      expect(r.period.operatingExpenses, BigInt.from(1734));
      expect(r.period.operatingResult, BigInt.from(-1734));
      expect(r.cashPaid, BigInt.from(1734));
      expect(r.cashReceived, BigInt.zero);
      expect(r.closing.reconciles, true);
      expect(
        (await loadDashboard(db)).report.period.operatingResult,
        BigInt.from(-1734),
      );
      expect((await loadAccountHistory(db, '6001')).closing, BigInt.from(1234));
      expect((await loadJournalDocument(db, id)).names['6001'], 'Rent');
      expect((await ledger.cashOperations()).first['expense_name'], 'Rent');
      expect(await db.query('document_lines'), isEmpty);
      expect(await db.query('products'), isEmpty);
      expect(await db.query('parties'), isEmpty);
    } finally {
      await db.close();
    }
  });
  test(
      'unknown/protected and nonexpense custom codes fail; archived and stale review fail without partial rows',
      () async {
    final db = await fixture();
    try {
      final ledger = Ledger(db), chart = CustomExpenseChart(db);
      for (final code in [
        '1000',
        '1100',
        '1200',
        '2000',
        '4000',
        '5000',
        '6100',
        '6009',
      ]) await expectLater(expense(db, code: code), throwsStateError);
      await expectLater(
        ledger.recordCash(
          operation: CashOperation.ownerContribution,
          amount: 100,
          memo: 'Not expense',
          expenseAccount: '6001',
        ),
        throwsArgumentError,
      );
      await expectLater(
        ledger.recordCash(
          operation: CashOperation.ownerWithdrawal,
          amount: 100,
          memo: 'Not expense',
          expenseAccount: '6001',
        ),
        throwsArgumentError,
      );
      final account = (await chart.load()).first,
          review = await ledger.reviewCash(
            operation: CashOperation.expense,
            amount: 100,
            memo: 'Rent',
            expenseAccount: '6001',
            expectedExpense: account,
          );
      await chart.setArchived(account, true);
      await expectLater(review.post(), throwsStateError);
      await expectLater(expense(db), throwsStateError);
      await chart.setArchived((await chart.load()).first, false);
      await expectLater(
        ledger.reviewCash(
          operation: CashOperation.expense,
          amount: 100,
          memo: 'Stale',
          expenseAccount: '6001',
          expectedExpense: account,
        ),
        throwsStateError,
      );
      expect(await db.query('documents'), isEmpty);
      expect(await db.query('journal'), isEmpty);
      final stale = await ledger.reviewCash(
          operation: CashOperation.expense,
          amount: 100,
          memo: 'Reviewed expense');
      await ledger.recordCash(
          operation: CashOperation.expense, amount: 200, memo: 'Other expense');
      await expectLater(stale.post(), throwsStateError);
      expect((await db.query('documents')).length, 1);
      final companyStale = await ledger.reviewCash(
          operation: CashOperation.expense,
          amount: 100,
          memo: 'Reviewed expense');
      await db.update('company', {'name': 'Changed company'}, where: 'id=1');
      await expectLater(companyStale.post(), throwsStateError);
      expect((await db.query('documents')).length, 1);
    } finally {
      await db.close();
    }
  });
  test(
      'archived expense correction uses exact original account; stale view and duplicate rejection; atomic rollback',
      () async {
    final db = await fixture();
    try {
      final ledger = Ledger(db), chart = CustomExpenseChart(db);
      final id = await expense(db);
      final original = (await ledger.cashOperations()).single,
          before = await db.query('journal');
      await chart.setArchived((await chart.load()).first, true);
      final wrong = {...original, 'expense_account': '6002'};
      await expectLater(
        ledger.reverseCash(
          originalId: id,
          reason: 'Wrong account',
          expectedOriginal: wrong,
        ),
        throwsStateError,
      );
      await db.execute(
        "CREATE TRIGGER fixture_abort BEFORE INSERT ON journal WHEN NEW.credit>0 AND NEW.account='6001' BEGIN SELECT RAISE(ABORT,'fixture'); END",
      );
      await expectLater(
        ledger.reverseCash(
          originalId: id,
          reason: 'Fixture fail',
          expectedOriginal: original,
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(await db.query('journal'), before);
      expect(await db.query('cash_reversals'), isEmpty);
      expect((await db.query('documents')).length, 1);
      await db.execute('DROP TRIGGER fixture_abort');
      final corrected = await ledger.reverseCash(
        originalId: id,
        reason: 'Correct',
        expectedOriginal: original,
      );
      expect(
        await db.query('journal', where: 'document_id=?', whereArgs: [id]),
        before,
      );
      expect(
        (await db.query(
          'journal',
          where: 'document_id=?',
          whereArgs: [corrected],
        ))
            .map((r) => [r['account'], r['debit'], r['credit']]),
        [
          ['6001', 0, 1234],
          ['1000', 1234, 0],
        ],
      );
      expect((await loadAccountHistory(db, '6001')).closing, BigInt.zero);
      expect((await loadJournalDocument(db, corrected)).names['6001'], 'Rent');
      expect((await loadJournalDocument(db, corrected)).originalDate,
          DateTime.parse(original['created'] as String));
      expect((await loadJournalDocument(db, id)).reversedByDate, isNotNull);
      expect((await ledger.cashOperations()).first['expense_name'], 'Rent');
      await expectLater(
        ledger.reverseCash(originalId: id, reason: 'Again'),
        throwsStateError,
      );
      final report = await loadReport(db, null);
      expect(report.closing.operatingResult, BigInt.zero);
      expect(report.cashPaid, BigInt.from(1234));
      expect(report.cashReceived, BigInt.from(1234));
      expect(report.cashMovement, BigInt.zero);
    } finally {
      await db.close();
    }
  });
  test(
      'v13 categorized cash snapshot restores exact rows and rejects unsupported, missing or mismatched correction; v12 legacy remains supported',
      () async {
    final dir = await Directory.systemTemp.createTemp('cash-custom13');
    final oldPath = '${dir.path}/v12.db', copy = '${dir.path}/v13.db';
    final old = await makeTradeDb(oldPath, version: 12);
    await old.insert('company', {'id': 1, 'name': 'Legacy'});
    await Ledger(old).recordCash(
      operation: CashOperation.expense,
      amount: 100,
      memo: 'Legacy expense',
    );
    await old.close();
    final db = await fixture('${dir.path}/main.db'), target = await fixture();
    try {
      final legacy = await RestoreSnapshot.read(
        oldPath,
        factory: databaseFactoryFfi,
      );
      expect(legacy.version, 12);
      await legacy.replace(target);
      expect(
        (await loadReport(target, null)).period.operatingExpenses,
        BigInt.from(100),
      );
      expect(await target.query('custom_expense_accounts'), isEmpty);
      final id = await expense(db);
      await CustomExpenseChart(db)
          .setArchived((await CustomExpenseChart(db).load()).first, true);
      final correction =
          await Ledger(db).reverseCash(originalId: id, reason: 'Correct');
      await db.execute('VACUUM INTO ?', [copy]);
      final snap = await RestoreSnapshot.read(
        copy,
        factory: databaseFactoryFfi,
      );
      expect(snap.version, 13);
      await snap.replace(target);
      final before = {
        for (final table in RestoreSnapshot.columns.keys)
          table: await target.query(table, orderBy: 'id'),
      };
      for (final t in before.keys)
        expect(before[t], await db.query(t, orderBy: 'id'));
      final reversed = snap.tables['journal']!.singleWhere(
        (r) => r['document_id'] == correction && r['account'] == '6001',
      );
      reversed['account'] = '6002';
      await expectLater(snap.replace(target), throwsFormatException);
      reversed['account'] = '6001';
      final source = snap.tables['journal']!.singleWhere(
        (r) => r['document_id'] == id && r['account'] == '6001',
      );
      source['account'] = '1100';
      await expectLater(snap.replace(target), throwsFormatException);
      source['account'] = '6001';
      snap.tables['custom_expense_accounts']!.removeAt(0);
      await expectLater(snap.replace(target), throwsFormatException);
      for (final t in before.keys)
        expect(await target.query(t, orderBy: 'id'), before[t]);
    } finally {
      await db.close();
      await target.close();
      await dir.delete(recursive: true);
    }
  });
}
