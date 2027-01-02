import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'custom_accounts.dart';
import 'report_data.dart';

/// General-ledger views are projections of immutable posted journal entries.
/// All monetary aggregates remain exact BigInt even after many large postings.
const accountGroups = <String, String>{
  '1000': 'Assets',
  '1100': 'Assets',
  '1200': 'Assets',
  '2000': 'Liabilities',
  '3000': 'Equity',
  '3100': 'Equity',
  '4000': 'Revenue',
  '5000': 'Cost of sales',
  '6000': 'Expenses',
  '6100': 'Inventory adjustment',
};
const documentLabels = <String, String>{
  'sale': 'Sale',
  'purchase': 'Purchase',
  'receipt': 'Customer receipt',
  'payment': 'Supplier payment',
  'capital': 'Owner contribution',
  'drawing': 'Owner drawings',
  'expense': 'Operating expense',
  'cash_reversal': 'Cash movement reversal',
  'manual_journal': 'Manual journal',
  'manual_journal_reversal': 'Manual journal reversal',
  'stock_count': 'Stock count',
  'opening_cash': 'Opening cash',
  'opening_receivable': 'Opening receivable',
  'opening_payable': 'Opening payable',
  'opening_inventory': 'Opening inventory',
  'receipt_reversal': 'Receipt reversal',
  'payment_reversal': 'Payment reversal',
  'sale_reversal': 'Sale reversal',
  'purchase_reversal': 'Purchase reversal',
};
String ledgerDocumentLabel(String kind) =>
    documentLabels[kind] ?? 'Other posting';
String ledgerBalanceText(BigInt net) => net == BigInt.zero
    ? 'RM 0.00'
    : '${reportMoney(net.abs())} ${net.isNegative ? 'Cr' : 'Dr'}';

class LedgerAccountTotal {
  const LedgerAccountTotal(
    this.code,
    this.debit,
    this.credit,
    this.lastDate, {
    this.custom,
  });
  final CustomExpenseAccount? custom;
  String get name => custom?.name ?? accounts[code]!;
  String get group => custom != null ? 'Expenses' : accountGroups[code]!;
  final String code;
  final BigInt debit, credit;
  final DateTime? lastDate;
  BigInt get net => debit - credit;
}

class LedgerAccountOverview {
  const LedgerAccountOverview(this.accounts, this.totalDebit, this.totalCredit);
  final List<LedgerAccountTotal> accounts;
  final BigInt totalDebit, totalCredit;
  bool get balances => totalDebit == totalCredit;
}

class _Accumulator {
  BigInt debit = BigInt.zero, credit = BigInt.zero;
  DateTime? lastDate;
  void add(int d, int c, DateTime date) {
    debit += BigInt.from(d);
    credit += BigInt.from(c);
    if (lastDate == null || date.isAfter(lastDate!)) lastDate = date;
  }
}

class JournalLineView {
  const JournalLineView(this.account, this.debit, this.credit);
  final String account;
  final int debit, credit;
}

JournalLineView _line(Map<String, Object?> r, Map<String, String> names) {
  final code = r['account'], d = r['debit'], c = r['credit'];
  if (code is! String ||
      !names.containsKey(code) ||
      d is! int ||
      c is! int ||
      d < 0 ||
      c < 0 ||
      (d == 0) == (c == 0)) {
    throw const FormatException('Invalid journal row');
  }
  return JournalLineView(code, d, c);
}

DateTime _postingDate(Object? value) {
  final date = value is String ? DateTime.tryParse(value) : null;
  if (date == null) throw const FormatException('Invalid posting date');
  return date;
}

Future<LedgerAccountOverview> loadLedgerAccountOverview(Database db) =>
    db.transaction((tx) async {
      final custom = await readCustomExpenses(tx), names = chartNames(custom);
      final customByCode = {for (final a in custom) a.code: a};
      final acc = {for (final c in names.keys) c: _Accumulator()};
      var cursor = 0;
      while (true) {
        final rows = await tx.rawQuery(
          '''
      SELECT j.id,j.account,j.debit,j.credit,d.created,d.kind FROM journal j
      LEFT JOIN documents d ON d.id=j.document_id
      WHERE j.id>? ORDER BY j.id LIMIT 2000
    ''',
          [cursor],
        );
        if (rows.isEmpty) break;
        for (final r in rows) {
          cursor = r['id'] as int;
          final line = _line(r, names), date = _postingDate(r['created']);
          if (customByCode.containsKey(line.account) &&
              !customExpensePostingKinds.contains(r['kind']))
            throw const FormatException(
              'Custom expense posting has unsupported document type.',
            );
          acc[line.account]!.add(line.debit, line.credit, date);
        }
      }
      final list = [
        for (final e in acc.entries)
          LedgerAccountTotal(
            e.key,
            e.value.debit,
            e.value.credit,
            e.value.lastDate,
            custom: customByCode[e.key],
          ),
      ];
      return LedgerAccountOverview(
        List.unmodifiable(list),
        list.fold(BigInt.zero, (BigInt n, a) => n + a.debit),
        list.fold(BigInt.zero, (BigInt n, a) => n + a.credit),
      );
    }, exclusive: false);

class AccountPosting {
  const AccountPosting({
    required this.documentId,
    required this.date,
    required this.kind,
    required this.memo,
    required this.party,
    required this.debit,
    required this.credit,
    required this.running,
  });
  final int documentId;
  final DateTime date;
  final String kind, memo;
  final String? party;
  final BigInt debit, credit, running;
}

class AccountHistory {
  const AccountHistory({
    required this.opening,
    required this.debit,
    required this.credit,
    required this.entries,
    this.custom,
  });
  final CustomExpenseAccount? custom;
  final BigInt opening, debit, credit;
  final List<AccountPosting> entries;
  BigInt get closing => opening + debit - credit;
}

class _PostingGroup {
  _PostingGroup(this.id, this.date, this.kind, this.memo, this.party);
  final int id;
  final DateTime date;
  final String kind, memo;
  final String? party;
  BigInt debit = BigInt.zero, credit = BigInt.zero;
}

Future<AccountHistory> loadAccountHistory(
  Database db,
  String code, {
  ReportRange? range,
}) =>
    db.transaction((tx) => _loadAccountHistory(tx, code, range: range),
        exclusive: false);

Future<AccountHistory> _loadAccountHistory(
  DatabaseExecutor tx,
  String code, {
  ReportRange? range,
}) async {
    final custom = await readCustomExpenses(tx), names = chartNames(custom);
    if (!names.containsKey(code)) throw ArgumentError('Unknown account');
    final expense = custom.where((a) => a.code == code).firstOrNull;
    var cursor = 0,
        opening = BigInt.zero,
        debit = BigInt.zero,
        credit = BigInt.zero;
    final groups = <int, _PostingGroup>{};
    while (true) {
      final rows = await tx.rawQuery(
        '''
        SELECT j.id,j.document_id,j.account,j.debit,j.credit,d.created,d.kind,d.memo,p.name AS party_name
        FROM journal j LEFT JOIN documents d ON d.id=j.document_id
        LEFT JOIN parties p ON p.id=d.party_id
        WHERE j.account=? AND j.id>? ORDER BY j.id LIMIT 2000
      ''',
        [code, cursor],
      );
      if (rows.isEmpty) break;
      for (final r in rows) {
        cursor = r['id'] as int;
        final line = _line(r, names),
            date = _postingDate(r['created']),
            d = BigInt.from(line.debit),
            c = BigInt.from(line.credit);
        if (expense != null && !customExpensePostingKinds.contains(r['kind']))
          throw const FormatException(
            'Custom expense posting has unsupported document type.',
          );
        if (range != null && date.isBefore(range.start)) {
          opening += d - c;
          continue;
        }
        if (range != null && !date.isBefore(range.endExclusive)) continue;
        final id = r['document_id'] as int,
            kind = r['kind'] as String,
            memo = r['memo'] as String,
            party = r['party_name'] as String?;
        final g = groups.putIfAbsent(
          id,
          () => _PostingGroup(id, date, kind, memo, party),
        );
        g.debit += d;
        g.credit += c;
        debit += d;
        credit += c;
      }
    }
    final chronological = groups.values.toList()
      ..sort((a, b) {
        final date = a.date.compareTo(b.date);
        return date != 0 ? date : a.id.compareTo(b.id);
      });
    var running = opening;
    final entries = <AccountPosting>[];
    for (final g in chronological) {
      running += g.debit - g.credit;
      entries.add(
        AccountPosting(
          documentId: g.id,
          date: g.date,
          kind: g.kind,
          memo: g.memo,
          party: g.party,
          debit: g.debit,
          credit: g.credit,
          running: running,
        ),
      );
    }
    return AccountHistory(
      opening: opening,
      debit: debit,
      credit: credit,
      entries: List.unmodifiable(entries.reversed),
      custom: expense,
    );
}

class JournalDocument {
  const JournalDocument({
    required this.date,
    required this.kind,
    required this.memo,
    required this.party,
    required this.lines,
    required this.debits,
    required this.credits,
    this.reversedByDate,
    this.originalDate,
    this.names = accounts,
  });
  final Map<String, String> names;
  final DateTime date;
  final String kind, memo;
  final String? party;
  final List<JournalLineView> lines;
  final BigInt debits, credits;
  final DateTime? reversedByDate, originalDate;
  bool get balances => lines.isNotEmpty && debits == credits;
}

Future<JournalDocument> loadJournalDocument(
  Database db,
  int id,
) =>
    db.transaction((tx) async {
      final documents = await tx.rawQuery(
        'SELECT d.created,d.kind,d.memo,p.name AS party_name FROM documents d LEFT JOIN parties p ON p.id=d.party_id WHERE d.id=?',
        [id],
      );
      if (documents.length != 1)
        throw StateError('Posting no longer available');
      final doc = documents.single;
      final rows = await tx.query(
        'journal',
        where: 'document_id=?',
        whereArgs: [id],
        orderBy: 'id',
      );
      final custom = await readCustomExpenses(tx), names = chartNames(custom);
      final lines = rows.map((r) => _line(r, names)).toList(growable: false);
      if (!customExpensePostingKinds.contains(doc['kind']) &&
          lines.any((l) => !accounts.containsKey(l.account)))
        throw const FormatException(
          'Custom expense posting has unsupported document type.',
        );
      DateTime? reversedByDate, originalDate;
      final manual = doc['kind'] == 'manual_journal' ||
          doc['kind'] == 'manual_journal_reversal';
      final cash = const ['capital', 'drawing', 'expense', 'cash_reversal']
          .contains(doc['kind']);
      if (manual || cash) {
        final reversalTable =
            manual ? 'manual_journal_reversals' : 'cash_reversals';
        final links = await tx.rawQuery(
          'SELECT o.created AS original_date,r.created AS reversal_date FROM $reversalTable m JOIN documents o ON o.id=m.original_id JOIN documents r ON r.id=m.id WHERE m.original_id=? OR m.id=?',
          [id, id],
        );
        if (links.isNotEmpty) {
          if (doc['kind'] != 'manual_journal_reversal' &&
              doc['kind'] != 'cash_reversal')
            reversedByDate = _postingDate(links.single['reversal_date']);
          else
            originalDate = _postingDate(links.single['original_date']);
        }
      }
      return JournalDocument(
        names: names,
        reversedByDate: reversedByDate,
        originalDate: originalDate,
        date: _postingDate(doc['created']),
        kind: doc['kind'] as String,
        memo: doc['memo'] as String,
        party: doc['party_name'] as String?,
        lines: lines,
        debits:
            lines.fold(BigInt.zero, (BigInt n, l) => n + BigInt.from(l.debit)),
        credits: lines.fold(
          BigInt.zero,
          (BigInt n, l) => n + BigInt.from(l.credit),
        ),
      );
    }, exclusive: false);

class JournalRegisterLine {
  const JournalRegisterLine(this.account, this.name, this.debit, this.credit);
  final String account, name;
  final int debit, credit;
  List<Object> get fingerprint => [account, name, debit, credit];
}

/// An immutable whole-posting projection, not an editable transaction list.
/// Totals are gross debits and credits, not cash flow or profit.
class JournalRegisterEntry {
  const JournalRegisterEntry({
    required this.documentId,
    required this.date,
    required this.kind,
    required this.memo,
    required this.party,
    required this.debit,
    required this.credit,
    required this.accountNames,
    required this.lines,
  });
  final int documentId;
  final DateTime date;
  final String kind, memo;
  final String? party;
  final BigInt debit, credit;
  final List<String> accountNames;
  final List<JournalRegisterLine> lines;
  bool get balances => debit > BigInt.zero && debit == credit;
}

class JournalRegisterView {
  JournalRegisterView(Iterable<JournalRegisterEntry> items)
    : entries = List.unmodifiable(items),
      debit = items.fold(BigInt.zero, (BigInt n, e) => n + e.debit),
      credit = items.fold(BigInt.zero, (BigInt n, e) => n + e.credit);
  final List<JournalRegisterEntry> entries;
  final BigInt debit, credit;
  bool get balances => debit == credit && entries.every((e) => e.balances);

  JournalRegisterView filtered({
    ReportRange? range,
    String? kind,
    String query = '',
  }) {
    final words = query
        .toLowerCase()
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty);
    return JournalRegisterView(
      entries.where((e) {
        if (range != null &&
            (e.date.isBefore(range.start) ||
                !e.date.isBefore(range.endExclusive))) {
          return false;
        }
        if (kind != null && e.kind != kind) return false;
        final local = e.date.toLocal();
        String two(int n) => n.toString().padLeft(2, '0');
        final date =
            '${two(local.day)}/${two(local.month)}/${local.year} '
            '${local.year}-${two(local.month)}-${two(local.day)}';
        final text =
            '${ledgerDocumentLabel(e.kind)} ${e.memo} ${e.party ?? ''} '
                    '${e.accountNames.join(' ')} $date'
                .toLowerCase();
        return words.every(text.contains);
      }),
    );
  }
}

class _RegisterGroup {
  _RegisterGroup(this.id, this.date, this.kind, this.memo, this.party);
  final int id;
  final DateTime date;
  final String kind, memo;
  final String? party;
  final accounts = <String>{};
  final lines = <JournalRegisterLine>[];
  BigInt debit = BigInt.zero, credit = BigInt.zero;
}

/// Scan by journal row ID in one read transaction; aggregate using BigInt and
/// keep each complete document together. Zero-value stock counts do not have
/// a financial journal and therefore do not appear. No writes or SQL SUM.
Future<JournalRegisterView> loadJournalRegister(Database db) =>
    db.transaction(_loadJournalRegister, exclusive: false);

Future<JournalRegisterView> _loadJournalRegister(DatabaseExecutor tx) async {
      final names = chartNames(await readCustomExpenses(tx));
      final groups = <int, _RegisterGroup>{};
      var cursor = 0;
      while (true) {
        final rows = await tx.rawQuery(
          '''
          SELECT j.id,j.document_id,j.account,j.debit,j.credit,d.created,d.kind,d.memo,p.name AS party_name
          FROM journal j LEFT JOIN documents d ON d.id=j.document_id
          LEFT JOIN parties p ON p.id=d.party_id
          WHERE j.id>? ORDER BY j.id LIMIT 2000
        ''',
          [cursor],
        );
        if (rows.isEmpty) break;
        for (final row in rows) {
          cursor = row['id'] as int;
          final line = _line(row, names);
          final kind = row['kind'];
          if (kind is! String ||
              row['memo'] is! String ||
              row['document_id'] is! int) {
            throw const FormatException('Invalid journal document');
          }
          if (!accounts.containsKey(line.account) &&
              !customExpensePostingKinds.contains(kind)) {
            throw const FormatException(
              'Custom expense posting has unsupported document type.',
            );
          }
          final id = row['document_id'] as int;
          final posting = groups.putIfAbsent(
            id,
            () => _RegisterGroup(
              id,
              _postingDate(row['created']),
              kind,
              row['memo'] as String,
              row['party_name'] as String?,
            ),
          );
          posting.debit += BigInt.from(line.debit);
          posting.credit += BigInt.from(line.credit);
          posting.accounts.add('${line.account} ${names[line.account]}');
          posting.lines.add(JournalRegisterLine(line.account, names[line.account]!, line.debit, line.credit));
        }
      }
      final sorted = groups.values.toList()
        ..sort((a, b) {
          final date = b.date.compareTo(a.date);
          return date != 0 ? date : b.id.compareTo(a.id);
        });
      return JournalRegisterView([
        for (final d in sorted)
          JournalRegisterEntry(
            documentId: d.id,
            date: d.date,
            kind: d.kind,
            memo: d.memo,
            party: d.party,
            debit: d.debit,
            credit: d.credit,
            accountNames: List.unmodifiable(d.accounts),
            lines: List.unmodifiable(d.lines),
          ),
      ]);
}

/// Obtain the whole-ledger balance and selected dated account history within
/// one SQLite read transaction, rather than checking two different snapshots.
Future<({AccountHistory history, bool balanced})> loadAccountExportSnapshot(
        Database db, String code, {ReportRange? range}) =>
    db.transaction((tx) async {
      final journal = await _loadJournalRegister(tx);
      final history = await _loadAccountHistory(tx, code, range: range);
      return (history: history, balanced: journal.balances);
    }, exclusive: false);
