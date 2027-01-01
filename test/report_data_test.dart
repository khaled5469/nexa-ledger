import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/report_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late Ledger ledger;
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(
            singleInstance: false,
            version: 4,
            onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
            onCreate: (db, _) async {
              await migrateLedger(db);
              await migrateCashOperations(db);
              await migrateCashReversals(db);
            }));
    ledger = Ledger(db);
  });
  tearDown(() async => db.close());
  Future<void> date(int id, DateTime when) =>
      db.update('documents', {'created': when.toUtc().toIso8601String()},
          where: 'id=?', whereArgs: [id]);
  test(
      'period result distinct from cumulative closing balance, exact boundaries and opening cash',
      () async {
    final range = ReportRange(DateTime(2027, 1, 1), DateTime(2027, 1, 31));
    final capital = await ledger.recordCash(
        operation: CashOperation.ownerContribution,
        amount: 10000,
        memo: 'Older capital');
    await date(capital, range.start.subtract(const Duration(microseconds: 1)));
    final expense = await ledger.recordCash(
        operation: CashOperation.expense, amount: 1200, memo: 'Period expense');
    await date(expense, range.start);
    final drawing = await ledger.recordCash(
        operation: CashOperation.ownerWithdrawal,
        amount: 500,
        memo: 'Period drawing');
    await date(
        drawing, range.endExclusive.subtract(const Duration(microseconds: 1)));
    final future = await ledger.recordCash(
        operation: CashOperation.expense, amount: 100, memo: 'Next period');
    await date(future, range.endExclusive);
    final s = await loadReport(db, range);
    expect(s.opening.balance('1000'), BigInt.from(10000));
    expect(s.period.operatingResult, BigInt.from(-1200));
    expect(s.cashMovement, BigInt.from(-1700));
    expect(s.closing.balance('1000'), BigInt.from(8300));
    expect(s.closing.assets, s.closing.liabilities + s.closing.equity);
    expect(s.closing.debits, s.closing.credits);
    final all = await loadReport(db, null);
    expect(all.closing.balance('1000'), BigInt.from(8200));
    expect(all.period.operatingResult, BigInt.from(-1300));
  });
  test(
      'reversal recorded later corrects later period without erasing original period',
      () async {
    final jan = ReportRange.month(DateTime(2027, 1, 5)),
        feb = ReportRange.month(DateTime(2027, 2, 5));
    final id = await ledger.recordCash(
        operation: CashOperation.expense, amount: 987, memo: 'Original');
    await date(id, jan.start);
    final reversal =
        await ledger.reverseCash(originalId: id, reason: 'Correction');
    await date(reversal, feb.start);
    final a = await loadReport(db, jan), b = await loadReport(db, feb);
    expect(a.period.operatingResult, BigInt.from(-987));
    expect(b.period.operatingResult, BigInt.from(987));
    expect(b.closing.operatingResult, BigInt.zero);
    expect(b.closing.debits, b.closing.credits);
  });
  test('exact large monetary formatting and empty date range', () async {
    expect(reportMoney(BigInt.parse('900719925474099312345')),
        'RM 9007199254740993123.45');
    expect(reportMoney(BigInt.from(-1)), 'RM -0.01');
    expect(() => ReportRange(DateTime(2027, 2, 2), DateTime(2027, 2, 1)),
        throwsArgumentError);
    final s = await loadReport(db, ReportRange.month(DateTime(2027, 2, 1)));
    expect(s.period.operatingResult, BigInt.zero);
  });
}
