import 'package:sqflite/sqflite.dart';

import 'custom_accounts.dart';

/// Manual journals deliberately cannot alter any trade, stock, or contact
/// control account. The cash account represents actual recorded cash only.
const manualJournalAccounts = {'1000', '3000', '3100', '6000'};
Set<String> eligibleManualAccounts(
  Iterable<CustomExpenseAccount> custom, {
  bool includeArchived = false,
}) => {
  ...manualJournalAccounts,
  for (final a in custom)
    if (includeArchived || !a.archived) a.code,
};
const manualJournalKinds = ['manual_journal', 'manual_journal_reversal'];
const manualJournalLimit = 999999999;

Future<void> migrateManualJournals(DatabaseExecutor db) => db.execute(
  'CREATE TABLE manual_journal_reversals(id INTEGER PRIMARY KEY REFERENCES documents(id), original_id INTEGER NOT NULL UNIQUE REFERENCES documents(id), CHECK(id>original_id))',
);

String manualJournalMemo(String raw) {
  final memo = raw.trim();
  if (memo.isEmpty ||
      memo.length > 250 ||
      RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]')
          .hasMatch(memo)) {
    throw ArgumentError(
      'Enter a clear reason or description (1–250 characters)',
    );
  }
  return memo;
}

class ManualJournalLine {
  const ManualJournalLine(this.account, this.debit, this.credit);
  final String account;
  final int debit, credit;
  ManualJournalLine get reversed => ManualJournalLine(account, credit, debit);
  Map<String, Object?> toRow(int document) => {
    'document_id': document,
    'account': account,
    'debit': debit,
    'credit': credit,
  };
  static ManualJournalLine read(Map<String, Object?> row) => ManualJournalLine(
    row['account'] as String,
    row['debit'] as int,
    row['credit'] as int,
  );
}

/// Shared by posting and restore. No netting of duplicates; each row must
/// contain one positive side. Exact integer sen only, no floating arithmetic.
int validateManualJournal(
  Iterable<ManualJournalLine> lines, {
  Set<String> eligible = manualJournalAccounts,
}) {
  final codes = <String>{};
  var debit = BigInt.zero, credit = BigInt.zero;
  for (final l in lines) {
    if (!eligible.contains(l.account) ||
        !codes.add(l.account) ||
        l.debit < 0 ||
        l.credit < 0 ||
        (l.debit == 0) == (l.credit == 0) ||
        l.debit > manualJournalLimit ||
        l.credit > manualJournalLimit) {
      throw ArgumentError(
        'Select unique eligible accounts with one positive debit or credit per line.',
      );
    }
    debit += BigInt.from(l.debit);
    credit += BigInt.from(l.credit);
  }
  if (codes.length < 2 ||
      debit != credit ||
      debit > BigInt.from(manualJournalLimit)) {
    throw ArgumentError(
      'Debits and credits must match within the supported amount limit.',
    );
  }
  return debit.toInt();
}

bool matchingManualLines(
  List<ManualJournalLine> a,
  List<ManualJournalLine> b,
) =>
    a.length == b.length &&
    a.every(
      (l) => b.any(
        (r) =>
            r.account == l.account &&
            r.debit == l.debit &&
            r.credit == l.credit,
      ),
    );

/// A single-use immutable review. Bind it to the actual company and latest
/// posted document (even when the same screen is left open over another edit).
class ManualJournalReview {
  ManualJournalReview._(
    this._db,
    this._company,
    this._latest,
    this.date,
    this.memo,
    this.lines,
    this.total,
    this.originalId,
    this._original,
    this._custom,
  );
  final Database _db;
  final Map<String, Object?> _company;
  final List<Map<String, Object?>> _latest;
  final DateTime date;
  final String memo;
  final List<ManualJournalLine> lines;
  final int total;
  final int? originalId;
  final Map<String, Object?>? _original;
  final List<CustomExpenseAccount> _custom;
  Map<String, String> get names => chartNames(_custom);
  bool _attempted = false;

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) =>
      a.length == b.length &&
      a.entries.every((e) => b.containsKey(e.key) && b[e.key] == e.value);
  static Future<Map<String, Object?>> _companyRow(DatabaseExecutor tx) async {
    final rows = await tx.query('company', limit: 2);
    if (rows.length != 1) throw StateError('Set up a company first.');
    return rows.single;
  }

  static Future<List<Map<String, Object?>>> _latestRow(DatabaseExecutor tx) =>
      tx.query('documents', orderBy: 'id DESC', limit: 1);
  static DateTime _postingDate(DateTime chosen, DateTime now) {
    final day = DateTime(chosen.year, chosen.month, chosen.day),
        today = DateTime(now.year, now.month, now.day);
    if (day.isBefore(DateTime(1900)) || day.isAfter(today))
      throw ArgumentError('Choose today or a past posting date.');
    return (day == today ? now : DateTime(day.year, day.month, day.day, 12))
        .toUtc();
  }

  static Future<ManualJournalReview> prepare(
    Database db, {
    required DateTime date,
    required String memo,
    required List<ManualJournalLine> lines,
  }) async {
    final copy = List<ManualJournalLine>.unmodifiable(lines),
        note = manualJournalMemo(memo),
        stamp = _postingDate(date, DateTime.now());
    return db.transaction((tx) async {
      final custom = await readCustomExpenses(tx);
      final total = validateManualJournal(
        copy,
        eligible: eligibleManualAccounts(custom),
      );
      return ManualJournalReview._(
        db,
        await _companyRow(tx),
        await _latestRow(tx),
        stamp,
        note,
        copy,
        total,
        null,
        null,
        custom,
      );
    });
  }

  static Future<ManualJournalReview> prepareReversal(
    Database db, {
    required int originalId,
    required String reason,
    required DateTime expectedDate,
    required String expectedMemo,
    required List<ManualJournalLine> expectedLines,
  }) async {
    final note = manualJournalMemo(reason),
        copy = List<ManualJournalLine>.unmodifiable(expectedLines);
    return db.transaction((tx) async {
      final custom = await readCustomExpenses(tx),
          eligible = eligibleManualAccounts(custom, includeArchived: true);
      validateManualJournal(copy, eligible: eligible);
      final originals = await tx.query(
        'documents',
        where: 'id=? AND kind=?',
        whereArgs: [originalId, 'manual_journal'],
      );
      if (originals.length != 1)
        throw StateError('Only an original manual journal can be reversed.');
      final original = originals.single;
      if (original['created'] != expectedDate.toUtc().toIso8601String() ||
          original['memo'] != expectedMemo ||
          original['party_id'] != null ||
          original['credit'] != 0)
        throw StateError('Original changed. Review again.');
      if ((await tx.query(
        'manual_journal_reversals',
        where: 'original_id=?',
        whereArgs: [originalId],
      )).isNotEmpty)
        throw StateError('Journal already reversed.');
      final entries = (await tx.query(
        'journal',
        where: 'document_id=?',
        whereArgs: [originalId],
      )).map(ManualJournalLine.read).toList();
      final total = validateManualJournal(entries, eligible: eligible);
      if (original['total'] != total || !matchingManualLines(copy, entries))
        throw StateError('Original journal changed. Review again.');
      final now = DateTime.now().toUtc();
      if (now.isBefore(expectedDate))
        throw StateError('Device clock is earlier than the original posting.');
      return ManualJournalReview._(
        db,
        await _companyRow(tx),
        await _latestRow(tx),
        now,
        note,
        List.unmodifiable(entries.map((l) => l.reversed)),
        total,
        originalId,
        original,
        custom,
      );
    });
  }

  Future<int> post() async {
    if (_attempted) throw StateError('Review already used.');
    _attempted = true;
    return _db.transaction((tx) async {
      final latest = await _latestRow(tx);
      final custom = await readCustomExpenses(tx);
      if (!sameCustomExpenses(custom, _custom))
        throw StateError('Chart changed. Review again.');
      final eligible = eligibleManualAccounts(
        custom,
        includeArchived: originalId != null,
      );
      if (!_same(_company, await _companyRow(tx)) ||
          latest.length != _latest.length ||
          (latest.isNotEmpty && !_same(latest.single, _latest.single)))
        throw StateError('Company or journal changed. Review again.');
      if (originalId != null) {
        final originals = await tx.query(
          'documents',
          where: 'id=?',
          whereArgs: [originalId],
        );
        if (originals.length != 1 ||
            !_same(originals.single, _original!) ||
            (await tx.query(
              'manual_journal_reversals',
              where: 'original_id=?',
              whereArgs: [originalId],
            )).isNotEmpty)
          throw StateError('Original changed or already reversed.');
        final actual = (await tx.query(
          'journal',
          where: 'document_id=?',
          whereArgs: [originalId],
        )).map(ManualJournalLine.read).toList();
        if (validateManualJournal(actual, eligible: eligible) != total ||
            !matchingManualLines(actual, lines.map((l) => l.reversed).toList()))
          throw StateError('Original journal changed.');
      }
      if (validateManualJournal(lines, eligible: eligible) != total)
        throw StateError('Journal does not reconcile.');
      final id = await tx.insert('documents', {
        'kind': originalId == null
            ? 'manual_journal'
            : 'manual_journal_reversal',
        'created': date.toIso8601String(),
        'total': total,
        'credit': 0,
        'memo': memo,
      });
      if (originalId != null)
        await tx.insert('manual_journal_reversals', {
          'id': id,
          'original_id': originalId,
        });
      for (final l in lines) {
        await tx.insert('journal', l.toRow(id));
      }
      return id;
    });
  }
}
