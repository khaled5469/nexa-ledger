import 'dart:convert';
import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

import 'account_ledger.dart';
import 'invoice.dart' show invoiceLocalDate;
import 'report_data.dart';

typedef JournalCsvShare = Future<void> Function(Uint8List, String, String);

/// Quote every text cell, retaining commas and line breaks. Prefix text
/// that spreadsheet software could interpret as a formula; never apply
/// this text escaping to our internally generated monetary decimals.
String journalCsvText(String value) {
  final leading = value.replaceFirst(
    RegExp(r'^[\s\u0000-\u001f\u007f-\u009f\ufeff]+'),
    '',
  );
  final unsafe =
      value.startsWith('\t') ||
      value.startsWith('\r') ||
      value.startsWith('\n') ||
      RegExp(r'^[=+@\-]').hasMatch(leading);
  final safe = unsafe ? "'$value" : value;
  return '"${safe.replaceAll('"', '""')}"';
}

String journalCsvMoney(BigInt sen) {
  if (sen.isNegative) throw const FormatException('Negative journal side');
  return '${sen ~/ BigInt.from(100)}.${(sen % BigInt.from(100)).toString().padLeft(2, '0')}';
}

/// Compare the exact displayed posting scope and its complete underlying
/// journal lines. A same-total changed memo, account or split is stale too.
String journalRegisterFingerprint(JournalRegisterView value) => jsonEncode([
  for (final e in value.entries)
    [
      e.documentId,
      e.date.toUtc().toIso8601String(),
      e.kind,
      e.memo,
      e.party,
      e.debit.toString(),
      e.credit.toString(),
      for (final line in e.lines) line.fingerprint,
    ],
]);

/// Date-first journal lines. Posting key is an immutable internal grouping
/// reference, not an entry count or printed invoice number.
Uint8List buildJournalCsv(JournalRegisterView view) {
  if (view.entries.isEmpty || !view.balances) {
    throw StateError('A nonempty balanced journal selection is required.');
  }
  // Use CRLF consistently; text cells escape quotes and preserve newlines.
  final body = StringBuffer(
    '\ufeffPosting date (local),Posting key,Posting type,Memo,Party,Account code,Account name,Debit (MYR),Credit (MYR)\r\n',
  );
  for (final e in view.entries) {
    if (e.lines.isEmpty ||
        e.lines.fold(BigInt.zero, (s, l) => s + BigInt.from(l.debit)) !=
            e.debit ||
        e.lines.fold(BigInt.zero, (s, l) => s + BigInt.from(l.credit)) !=
            e.credit) {
      throw StateError('Journal lines do not reconcile.');
    }
    for (final l in e.lines) {
      if (l.debit < 0 || l.credit < 0 || (l.debit == 0) == (l.credit == 0)) {
        throw StateError('Invalid journal line.');
      }
      body.write(
        [
          journalCsvText(invoiceLocalDate(e.date)),
          journalCsvText('J-${e.documentId}'),
          journalCsvText(ledgerDocumentLabel(e.kind)),
          journalCsvText(e.memo),
          journalCsvText(e.party ?? ''),
          journalCsvText(l.account),
          journalCsvText(l.name),
          journalCsvMoney(BigInt.from(l.debit)),
          journalCsvMoney(BigInt.from(l.credit)),
        ].join(','),
      );
      body.write('\r\n');
    }
  }
  return Uint8List.fromList(utf8.encode(body.toString()));
}

Future<void> shareJournalCsv(
  Database db,
  JournalRegisterView reviewed, {
  ReportRange? range,
  String? kind,
  String query = '',
  JournalCsvShare? shareBytes,
  bool Function()? stillHere,
}) async {
  final full = await loadJournalRegister(db);
  final current = full.filtered(range: range, kind: kind, query: query);
  if (!full.balances ||
      journalRegisterFingerprint(current) !=
          journalRegisterFingerprint(reviewed)) {
    throw StateError(
      'Journal changed or is unbalanced. Refresh and review again.',
    );
  }
  final bytes = buildJournalCsv(current);
  // Revalidate after generating the file; never share a stale review.
  final latest = await loadJournalRegister(db);
  if (!latest.balances ||
      journalRegisterFingerprint(
            latest.filtered(range: range, kind: kind, query: query),
          ) !=
          journalRegisterFingerprint(reviewed)) {
    throw StateError('Journal changed. Refresh and review again.');
  }
  if (stillHere != null && !stillHere()) return;
  const name = 'NexaLedger-general-journal.csv',
      subject = 'NexaLedger general journal (private)';
  if (shareBytes != null) {
    await shareBytes(bytes, name, subject);
    return;
  }
  await Share.shareXFiles(
    [XFile.fromData(bytes, mimeType: 'text/csv', name: name)],
    fileNameOverrides: [name],
    subject: subject,
  );
}
