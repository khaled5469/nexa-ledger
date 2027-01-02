import 'dart:convert';
import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import 'account_ledger.dart';
import 'invoice.dart' show invoiceLocalDate;
import 'journal_export.dart';
import 'ledger.dart';
import 'report_data.dart';

String _accountName(String code, AccountHistory history) {
  final name = history.custom?.name ?? accounts[code];
  if (name == null ||
      (history.custom != null && history.custom!.code != code)) {
    throw StateError('Account no longer available.');
  }
  return name;
}

String _date(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

String accountCsvRange(ReportRange? range) => range == null
    ? 'All dates'
    : '${_date(range.start)} – ${_date(range.last)}';

String _signedMoney(BigInt sen) =>
    '${sen.isNegative ? '-' : ''}${journalCsvMoney(sen.abs())}';

String accountHistoryFingerprint(
        String code, AccountHistory value, ReportRange? range) =>
    jsonEncode([
      code,
      _accountName(code, value),
      value.custom?.row,
      range?.start.toUtc().toIso8601String(),
      range?.endExclusive.toUtc().toIso8601String(),
      value.opening.toString(),
      value.debit.toString(),
      value.credit.toString(),
      for (final p in value.entries)
        [
          p.documentId,
          p.date.toUtc().toIso8601String(),
          p.kind,
          p.memo,
          p.party,
          p.debit.toString(),
          p.credit.toString(),
          p.running.toString(),
        ],
    ]);

/// Export chronological posting groups exactly as the selected account history
/// represents them. Opening and closing rows are balances, not transactions.
/// Positive running amounts are debit balances and negative amounts are credit.
Uint8List buildAccountHistoryCsv(String code, AccountHistory history,
    {ReportRange? range}) {
  final name = _accountName(code, history);
  final period = accountCsvRange(range);
  final body = StringBuffer(
    '\ufeffRecord type,Posting date (local),Posting key,Account code,Account name,Period,Posting type,Memo,Party,Debit (MYR),Credit (MYR),Balance (MYR; Dr positive Cr negative)\r\n',
  );
  void row(String type, String date, String key, String kind, String memo,
      String party, String debit, String credit, BigInt balance) {
    body.write([
      journalCsvText(type),
      journalCsvText(date),
      journalCsvText(key),
      journalCsvText(code),
      journalCsvText(name),
      journalCsvText(period),
      journalCsvText(kind),
      journalCsvText(memo),
      journalCsvText(party),
      debit,
      credit,
      _signedMoney(balance),
    ].join(','));
    body.write('\r\n');
  }

  var running = history.opening;
  var totalDebit = BigInt.zero, totalCredit = BigInt.zero;
  if (range == null && running != BigInt.zero) {
    throw StateError('All-date opening balance must be zero.');
  }
  row('Opening balance', '', '', '', '', '', '', '', running);
  final seen = <int>{};
  AccountPosting? previous;
  for (final p in history.entries.reversed) {
    final prior = previous;
    if (p.documentId <= 0 ||
        !seen.add(p.documentId) ||
        p.debit.isNegative ||
        p.credit.isNegative ||
        p.debit + p.credit == BigInt.zero ||
        (range != null &&
            (p.date.isBefore(range.start) ||
                !p.date.isBefore(range.endExclusive))) ||
        (prior != null &&
            (p.date.isBefore(prior.date) ||
                (p.date.isAtSameMomentAs(prior.date) &&
                    p.documentId <= prior.documentId)))) {
      throw StateError('Invalid account history projection.');
    }
    totalDebit += p.debit;
    totalCredit += p.credit;
    running += p.debit - p.credit;
    if (running != p.running) {
      throw StateError('Running balance does not reconcile.');
    }
    row(
        'Posting',
        invoiceLocalDate(p.date),
        'J-${p.documentId}',
        ledgerDocumentLabel(p.kind),
        p.memo,
        p.party ?? '',
        journalCsvMoney(p.debit),
        journalCsvMoney(p.credit),
        running);
    previous = p;
  }
  if (totalDebit != history.debit ||
      totalCredit != history.credit ||
      running != history.closing) {
    throw StateError('Account totals do not reconcile.');
  }
  row('Closing balance', '', '', '', '', '', '', '', running);
  return Uint8List.fromList(utf8.encode(body.toString()));
}

Future<void> shareAccountHistoryCsv(
    Database db, String code, AccountHistory reviewed,
    {ReportRange? range,
    JournalCsvShare? shareBytes,
    bool Function()? stillHere}) async {
  final fingerprint = accountHistoryFingerprint(code, reviewed, range);
  Future<AccountHistory> checked() async {
    // Refuse if any posting is unbalanced, even outside this account/period.
    final snapshot = await loadAccountExportSnapshot(db, code, range: range);
    final current = snapshot.history;
    if (!snapshot.balanced ||
        accountHistoryFingerprint(code, current, range) != fingerprint) {
      throw StateError('Ledger changed or is unbalanced. Refresh and review.');
    }
    return current;
  }

  final current = await checked();
  final bytes = buildAccountHistoryCsv(code, current, range: range);
  await checked();
  if (stillHere != null && !stillHere()) return;
  const filename = 'NexaLedger-account-ledger.csv';
  const subject = 'NexaLedger account ledger (private)';
  if (shareBytes != null) {
    await shareBytes(bytes, filename, subject);
    return;
  }
  await Share.shareXFiles(
    [XFile.fromData(bytes, mimeType: 'text/csv', name: filename)],
    fileNameOverrides: [filename],
    subject: subject,
  );
}
