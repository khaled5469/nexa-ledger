import 'package:sqflite/sqflite.dart';

import 'ledger.dart';

/// Calendar boundaries use local calendar dates, not a fixed 24-hour duration.
class ReportRange {
  ReportRange(DateTime first, DateTime last)
      : start = DateTime(first.year, first.month, first.day),
        endExclusive = DateTime(last.year, last.month, last.day + 1) {
    if (!endExclusive.isAfter(start)) {
      throw ArgumentError('Invalid report dates');
    }
  }
  final DateTime start, endExclusive;
  DateTime get last =>
      DateTime(endExclusive.year, endExclusive.month, endExclusive.day - 1);
  factory ReportRange.month(DateTime now) => ReportRange(
        DateTime(now.year, now.month, 1),
        DateTime(now.year, now.month + 1, 0),
      );
  factory ReportRange.year(DateTime now) =>
      ReportRange(DateTime(now.year, 1, 1), DateTime(now.year, 12, 31));
}

class AccountTotals {
  final Map<String, BigInt> _net = {};
  BigInt debits = BigInt.zero, credits = BigInt.zero;
  BigInt balance(String account) => _net[account] ?? BigInt.zero;
  BigInt get operatingResult =>
      -balance('4000') - balance('5000') - balance('6000') - balance('6100');
  BigInt get assets => balance('1000') + balance('1100') + balance('1200');
  BigInt get liabilities => -balance('2000');
  BigInt get equity => -balance('3000') - balance('3100') + operatingResult;
  void add(String account, int debit, int credit) {
    if (!accounts.containsKey(account) ||
        debit < 0 ||
        credit < 0 ||
        (debit == 0 && credit == 0) ||
        (debit > 0 && credit > 0)) {
      throw const FormatException('Invalid report journal entry');
    }
    final d = BigInt.from(debit), c = BigInt.from(credit);
    debits += d;
    credits += c;
    _net[account] = balance(account) + d - c;
  }
}

class ReportSnapshot {
  ReportSnapshot({
    required this.opening,
    required this.period,
    required this.closing,
    BigInt? openingSetupCash,
  }) : openingSetupCash = openingSetupCash ?? BigInt.zero;
  final AccountTotals opening, period, closing;
  final BigInt openingSetupCash;
  BigInt get cashMovement => period.balance('1000') - openingSetupCash;
}

/// Read one consistent SQLite snapshot, in bounded pages. Parse timestamps
/// exactly in Dart (including UTC offsets and microseconds). Do not use
/// SQLite floating-point date conversion or aggregate monetary values in SQL.
Future<ReportSnapshot> loadReport(Database db, ReportRange? range) =>
    db.transaction((tx) => readReport(tx, range), exclusive: false);

/// Caller supplies an existing consistent read transaction.
Future<ReportSnapshot> readReport(
  DatabaseExecutor tx,
  ReportRange? range,
) async {
  final opening = AccountTotals(),
      period = AccountTotals(),
      closing = AccountTotals();
  var cursor = 0;
  var openingSetupCash = BigInt.zero;
  while (true) {
    final rows = await tx.rawQuery(
      '''
        SELECT j.id, j.account, j.debit, j.credit, d.created, d.kind
        FROM journal j LEFT JOIN documents d ON d.id=j.document_id
        WHERE j.id>? ORDER BY j.id LIMIT 2000
      ''',
      [cursor],
    );
    if (rows.isEmpty) break;
    for (final row in rows) {
      cursor = row['id'] as int;
      final dt = DateTime.tryParse(row['created']?.toString() ?? '');
      if (dt == null) throw const FormatException('Invalid posting timestamp');
      if (range != null && !dt.isBefore(range.endExclusive)) continue;
      final account = row['account'] as String,
          debit = row['debit'] as int,
          credit = row['credit'] as int;
      closing.add(account, debit, credit);
      if (range != null && dt.isBefore(range.start)) {
        opening.add(account, debit, credit);
      } else {
        period.add(account, debit, credit);
        if (row['kind'] == 'opening_cash' && account == '1000')
          openingSetupCash += BigInt.from(debit) - BigInt.from(credit);
      }
    }
  }
  return ReportSnapshot(
      opening: opening,
      period: period,
      closing: closing,
      openingSetupCash: openingSetupCash);
}

String reportMoney(BigInt sen) {
  final magnitude = sen.abs(), hundred = BigInt.from(100);
  return 'RM ${sen.isNegative ? '-' : ''}${magnitude ~/ hundred}.${(magnitude % hundred).toString().padLeft(2, '0')}';
}
