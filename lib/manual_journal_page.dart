import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'manual_journal.dart';
import 'custom_accounts.dart';
import 'workspace_ui.dart';

String manualDate(DateTime date) {
  final d = date.toLocal();
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

Future<bool> confirmManualJournal(
  BuildContext context,
  ManualJournalReview review,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          review.originalId == null ? 'Review journal' : 'Review full reversal',
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(manualDate(review.date)),
              Text(review.memo),
              const Divider(),
              for (final l in review.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    '${review.names[l.account]}\n${l.debit > 0 ? 'Debit ${money(l.debit)}' : 'Credit ${money(l.credit)}'}',
                  ),
                ),
              const Divider(),
              Text('Total debit ${money(review.total)}'),
              Text('Total credit ${money(review.total)}'),
              const SizedBox(height: 8),
              Text(
                review.originalId == null
                    ? 'This posts permanently to the ledger. It does not move money or update stock, invoices or contacts. Verify the date and amounts.'
                    : 'This posts the exact opposite of every original line today. The original remains in your history.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-manual-journal'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              review.originalId == null ? 'Post journal' : 'Post reversal',
            ),
          ),
        ],
      ),
    ) ==
    true;

class _LineInput {
  _LineInput(this.account, this.debit);
  String account;
  bool debit;
  final amount = TextEditingController();
  void dispose() => amount.dispose();
}

class ManualJournalPage extends StatefulWidget {
  const ManualJournalPage({super.key, required this.db});
  final Database db;
  @override
  State<ManualJournalPage> createState() => _ManualJournalPageState();
}

class _ManualJournalPageState extends State<ManualJournalPage> {
  final memo = TextEditingController();
  final lines = [_LineInput('6000', true), _LineInput('1000', false)];
  DateTime date = DateTime.now();
  bool busy = false;
  String? error;
  List<CustomExpenseAccount>? custom;
  bool chartError = false;
  @override
  void initState() {
    super.initState();
    loadChart();
  }

  Future<void> loadChart() async {
    try {
      final value = await CustomExpenseChart(widget.db).load();
      if (mounted) setState(() => custom = value);
    } catch (_) {
      if (mounted) setState(() => chartError = true);
    }
  }

  @override
  void dispose() {
    memo.dispose();
    for (final line in lines) line.dispose();
    super.dispose();
  }

  int amount(_LineInput line) => parseMoney(line.amount.text);
  Future<void> review() async {
    if (busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final entered = [
        for (final line in lines)
          ManualJournalLine(
            line.account,
            line.debit ? amount(line) : 0,
            line.debit ? 0 : amount(line),
          ),
      ];
      final plan = await ManualJournalReview.prepare(
        widget.db,
        date: date,
        memo: memo.text,
        lines: entered,
      );
      if (!mounted) return;
      if (!await confirmManualJournal(context, plan) || !mounted) return;
      await plan.post();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Journal posted.')));
      Navigator.pop(context);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'Journal not posted. Company data may have changed. Review again.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allowed = eligibleManualAccounts(custom ?? const []),
        names = chartNames(custom ?? const []);
    var debits = BigInt.zero, credits = BigInt.zero;
    for (final l in lines) {
      try {
        final n = BigInt.from(amount(l));
        if (l.debit) {
          debits += n;
        } else {
          credits += n;
        }
      } catch (_) {}
    }
    String sen(BigInt v) =>
        'RM ${v ~/ BigInt.from(100)}.${(v % BigInt.from(100)).toString().padLeft(2, '0')}';
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('New manual journal')),
        body: ListView(
          padding: nexaPagePadding(context),
          children: [
            const NexaPageIntro(
              kicker: 'Finance / journals',
              title: 'Record a journal',
              subtitle: 'For non-trade accounting corrections or transactions. Choose the actual accounting date.',
            ),
            const Text(
              'Use Sales, Purchases, Stock or Contacts for related entries. Cash must reflect actual cash received or paid, not a transfer between bookkeeping categories.',
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('manual-date'),
              onPressed: busy
                  ? null
                  : () async {
                      final selected = await showDatePicker(
                        context: context,
                        initialDate: date,
                        firstDate: DateTime(1900),
                        lastDate: DateTime.now(),
                      );
                      if (selected != null && mounted)
                        setState(() => date = selected);
                    },
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text('Posting date ${manualDate(date)}'),
            ),
            TextField(
              key: const Key('manual-memo'),
              controller: memo,
              enabled: !busy,
              maxLength: 250,
              decoration: const InputDecoration(
                labelText: 'Description / reason',
              ),
            ),
            for (final (i, line) in lines.indexed)
              NexaSectionCard(
                key: ObjectKey(line),
                title: '${line.debit ? 'Debit' : 'Credit'} account',
                children: [
                  DropdownButtonFormField<String>(
                    key: ValueKey('manual-account-$i'),
                    initialValue: line.account,
                    isExpanded: true,
                    items: [
                      for (final code in allowed)
                        DropdownMenuItem(
                          value: code,
                          child: Text(
                            '$code · ${names[code]}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (v) => setState(() => line.account = v!),
                    decoration: const InputDecoration(labelText: 'Account'),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<bool>(
                    key: ValueKey('manual-side-$i'),
                    initialValue: line.debit,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: true, child: Text('Debit')),
                      DropdownMenuItem(value: false, child: Text('Credit')),
                    ],
                    onChanged: busy
                        ? null
                        : (v) => setState(() => line.debit = v!),
                    decoration: const InputDecoration(labelText: 'Side'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: ValueKey('manual-amount-$i'),
                    controller: line.amount,
                    enabled: !busy,
                    onChanged: (_) => setState(() {}),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    inputFormatters: [LengthLimitingTextInputFormatter(12)],
                    decoration: const InputDecoration(labelText: 'Amount (RM)'),
                  ),
                  if (lines.length > 2)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              lines.remove(line);
                              WidgetsBinding.instance.addPostFrameCallback(
                                (_) => line.dispose(),
                              );
                            }),
                      child: const Text('Remove line'),
                    ),
                ],
              ),
            if (lines.length < allowed.length)
              OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () => setState(
                        () => lines.add(
                          _LineInput(
                            allowed.firstWhere(
                              (c) => !lines.any((l) => l.account == c),
                              orElse: () => allowed.first,
                            ),
                            true,
                          ),
                        ),
                      ),
                icon: const Icon(Icons.add),
                label: const Text('Add account line'),
              ),
            NexaSectionCard(
              title: 'Journal totals',
              children: [
                Text('Debit ${sen(debits)}'),
                Text('Credit ${sen(credits)}'),
                Text(
                  debits == credits && debits > BigInt.zero
                      ? 'Totals match'
                      : 'Enter matching positive totals',
                ),
              ],
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (chartError)
              const Text(
                'Expense accounts unavailable. Close and reopen the journal.',
              ),
            if (custom == null && !chartError) const LinearProgressIndicator(),
            FilledButton(
              key: const Key('review-manual-journal'),
              onPressed: busy || custom == null ? null : review,
              child: Text(busy ? 'Please wait…' : 'Review journal'),
            ),
          ],
        ),
      ),
    );
  }
}
