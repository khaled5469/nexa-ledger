import 'package:sqflite/sqflite.dart';

import 'custom_accounts.dart';
import 'manual_journal.dart';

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
  AccountTotals({this.custom = const []});
  final List<CustomExpenseAccount> custom;
  late final Map<String, String> accountNames = chartNames(custom);
  late final Set<String> customCodes = {for (final a in custom) a.code};
  final Map<String, BigInt> _net = {};
  BigInt debits = BigInt.zero, credits = BigInt.zero;
  BigInt cashDebits = BigInt.zero, cashCredits = BigInt.zero;
  bool hasOperatingEntries = false;
  bool get reconciles => debits == credits && assets == liabilities + equity;
  BigInt get revenue => -balance('4000');
  BigInt balance(String account) => _net[account] ?? BigInt.zero;
  BigInt get operatingExpenses =>
      customCodes.fold(balance('6000'), (sum, code) => sum + balance(code));
  BigInt get operatingResult =>
      -balance('4000') - balance('5000') - operatingExpenses - balance('6100');
  BigInt get assets => balance('1000') + balance('1100') + balance('1200');
  BigInt get liabilities => -balance('2000');
  BigInt get equity => -balance('3000') - balance('3100') + operatingResult;
  void add(String account, int debit, int credit) {
    if (!accountNames.containsKey(account) ||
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
    if (account == '1000') {
      cashDebits += d;
      cashCredits += c;
    }
    if (const {'4000', '5000', '6000', '6100'}.contains(account) ||
        customCodes.contains(account)) {
      hasOperatingEntries = true;
    }
  }
}

class ReportSnapshot {
  ReportSnapshot({
    required this.opening,
    required this.period,
    required this.closing,
    BigInt? openingSetupCash,
    this.closedMonths = const [],
  }) : openingSetupCash = openingSetupCash ?? BigInt.zero;
  final AccountTotals opening, period, closing;
  final BigInt openingSetupCash;

  /// Optional independently dated performance chart, not affected by the
  /// selected report range.
  final List<ClosedReportMonth> closedMonths;
  BigInt get cashReceived => period.cashDebits - openingSetupCash;
  BigInt get cashPaid => period.cashCredits;
  BigInt get cashMovement => period.balance('1000') - openingSetupCash;
}

/// Read one consistent SQLite snapshot, in bounded pages. Parse timestamps
/// exactly in Dart (including UTC offsets and microseconds). Do not use
/// SQLite floating-point date conversion or aggregate monetary values in SQL.
Future<ReportSnapshot> loadReport(
  Database db,
  ReportRange? range, {
  DateTime? performanceAsOf,
}) =>
    db.transaction(
      (tx) => readReport(tx, range, performanceAsOf: performanceAsOf),
      exclusive: false,
    );

/// Caller supplies an existing consistent read transaction.
Future<ReportSnapshot> readReport(
  DatabaseExecutor tx,
  ReportRange? range, {
  DateTime? performanceAsOf,
}) async {
  final custom = await readCustomExpenses(tx);
  final opening = AccountTotals(custom: custom),
      period = AccountTotals(custom: custom),
      closing = AccountTotals(custom: custom);
  var cursor = 0;
  var openingSetupCash = BigInt.zero;
  final asOf = performanceAsOf?.toLocal();
  // Local calendar month boundaries; never include the current partial
  // month in a trend and never pad before the first recorded posting with
  // inferred business activity.
  final monthTotals = <DateTime, AccountTotals>{
    if (asOf != null)
      for (var offset = 6; offset >= 1; offset--)
        DateTime(asOf.year, asOf.month - offset, 1): AccountTotals(
          custom: custom,
        ),
  };
  DateTime? firstPostingDay;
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
      final account = row['account'] as String,
          debit = row['debit'] as int,
          credit = row['credit'] as int;
      if (period.customCodes.contains(account) &&
          !manualJournalKinds.contains(row['kind']))
        throw const FormatException(
          'Custom expense posting has unsupported document type.',
        );
      if (asOf != null) {
        final local = dt.toLocal(),
            day = DateTime(local.year, local.month, local.day),
            month = DateTime(local.year, local.month, 1);
        if (!dt.isAfter(asOf) &&
            (firstPostingDay == null || day.isBefore(firstPostingDay))) {
          firstPostingDay = day;
        }
        monthTotals[month]?.add(account, debit, credit);
      }
      if (range != null && !dt.isBefore(range.endExclusive)) continue;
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
    openingSetupCash: openingSetupCash,
    closedMonths: List.unmodifiable([
      for (final month in monthTotals.entries)
        ClosedReportMonth(
          month.key,
          month.value,
          coveredFromStart:
              firstPostingDay != null && !firstPostingDay.isAfter(month.key),
        ),
    ]),
  );
}

String reportMoney(BigInt sen) {
  final magnitude = sen.abs(), hundred = BigInt.from(100);
  return 'RM ${sen.isNegative ? '-' : ''}${magnitude ~/ hundred}.${(magnitude % hundred).toString().padLeft(2, '0')}';
}

/// A completed local calendar month. The journal must already start by its
/// first date, and operating entries must be recorded, before this month can
/// be used as a like-for-like performance comparison. Recording coverage is
/// evidence, not proof that every transaction was entered.
class ClosedReportMonth {
  const ClosedReportMonth(
    this.month,
    this.totals, {
    required this.coveredFromStart,
  });
  final DateTime month;
  final AccountTotals totals;
  final bool coveredFromStart;
  bool get comparable =>
      coveredFromStart && totals.hasOperatingEntries && totals.reconciles;
  BigInt get revenue => totals.revenue;
  BigInt get result => totals.operatingResult;
}

enum ShopStatus { good, bad, balanced, stagnant, unavailable }

extension ShopStatusLabel on ShopStatus {
  String get label => switch (this) {
        ShopStatus.good => 'Good',
        ShopStatus.bad => 'Bad',
        ShopStatus.balanced => 'Balanced',
        ShopStatus.stagnant => 'Stagnant',
        ShopStatus.unavailable => 'Insufficient data',
      };
}

/// Deterministic illustrative indicators, not an accounting score or a claim
/// of business health. All decisions use exact integer ratios, not rounded
/// displayed percentages or floating-point balances.
class ShopPerformance {
  const ShopPerformance(this.status, this.reason, {this.latest, this.previous});
  final ShopStatus status;
  final String reason;
  final ClosedReportMonth? latest, previous;

  factory ShopPerformance.assess(List<ClosedReportMonth> months) {
    if (months.length < 2) {
      return const ShopPerformance(
        ShopStatus.unavailable,
        'Two consecutive completed months of posted operating activity are required.',
      );
    }
    final latest = months.last, previous = months[months.length - 2];
    ShopPerformance result(ShopStatus s, String reason) =>
        ShopPerformance(s, reason, latest: latest, previous: previous);
    if (DateTime(previous.month.year, previous.month.month + 1, 1) !=
        latest.month) {
      return result(
        ShopStatus.unavailable,
        'The two latest completed months must be consecutive.',
      );
    }
    if (!latest.totals.reconciles || !previous.totals.reconciles) {
      return result(
        ShopStatus.unavailable,
        'One comparison month does not reconcile. Check the ledger.',
      );
    }
    if (!latest.comparable || !previous.comparable) {
      return result(
        ShopStatus.unavailable,
        'Both months need recorded operating activity and records starting by their first date.',
      );
    }
    final hundred = BigInt.from(100), five = BigInt.from(5);
    final sales = latest.revenue,
        profit = latest.result,
        priorSales = previous.revenue,
        priorProfit = previous.result;
    if (priorSales <= BigInt.zero) {
      return result(
        ShopStatus.unavailable,
        'Positive net sales in the previous month are required for a comparison.',
      );
    }
    final nearBreakEven =
        sales > BigInt.zero && profit.abs() * hundred <= sales * BigInt.two;
    // Precedence: material loss; near break-even; then comparable trends.
    if (profit < BigInt.zero && !nearBreakEven) {
      return result(
        ShopStatus.bad,
        'Operating loss outside the 2% break-even band (or no positive net sales).',
      );
    }
    if (nearBreakEven) {
      return result(
        ShopStatus.balanced,
        'Operating result is within ±2% of this month’s positive net sales.',
      );
    }
    if (sales <= BigInt.zero) {
      return result(
        ShopStatus.unavailable,
        'Positive net sales in both months are needed to compare growth.',
      );
    }
    final salesDelta = sales - priorSales, profitDelta = profit - priorProfit;
    bool flat(BigInt delta, BigInt base) =>
        base != BigInt.zero && delta.abs() * hundred <= base.abs() * five;
    bool materiallyDown(BigInt delta, BigInt base) =>
        delta < BigInt.zero &&
        (base == BigInt.zero || delta.abs() * hundred > base.abs() * five);
    final salesDown = materiallyDown(salesDelta, priorSales),
        profitDown = materiallyDown(profitDelta, priorProfit);
    if (salesDown && profitDown) {
      return result(
        ShopStatus.bad,
        'Net sales and operating result both fell by more than 5% from the prior month.',
      );
    }
    if (salesDown || profitDown) {
      return result(
        ShopStatus.balanced,
        'Profitable, but one of net sales or operating result fell materially. Trends are mixed.',
      );
    }
    if (profit > BigInt.zero &&
        flat(salesDelta, priorSales) &&
        flat(profitDelta, priorProfit)) {
      return result(
        ShopStatus.stagnant,
        'Profitable beyond the break-even band, but sales and operating result both changed by at most 5%.',
      );
    }
    if (profit > BigInt.zero) {
      return result(
        ShopStatus.good,
        'Profitable beyond the break-even band, with at least one materially improving measure and neither materially falling.',
      );
    }
    return result(
      ShopStatus.unavailable,
      'No meaningful operating trend can be determined.',
    );
  }
}
