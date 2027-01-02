import 'package:flutter/material.dart';

import 'workspace_ui.dart';
import 'ledger.dart';
import 'custom_accounts.dart';
import 'record_dates.dart';

class CashOperationsPage extends StatefulWidget {
  const CashOperationsPage({super.key, required this.ledger});
  final Ledger ledger;
  @override
  State<CashOperationsPage> createState() => _CashOperationsPageState();
}

class _CashOperationsPageState extends State<CashOperationsPage> {
  final amount = TextEditingController(), memo = TextEditingController();
  final form = GlobalKey<FormState>();
  CashOperation operation = CashOperation.expense;
  String expenseCode = '6000';
  late Future<List<Map<String, Object?>>> records;
  List<CustomExpenseAccount>? choices;
  bool chartFailed = false, busy = false;
  static const names = {
    CashOperation.expense: 'Operating expense',
    CashOperation.ownerContribution: 'Owner contribution',
    CashOperation.ownerWithdrawal: 'Owner drawing',
  };
  static const kinds = {
    'expense': 'Operating expense',
    'capital': 'Owner contribution',
    'drawing': 'Owner drawing',
  };

  String date(Object? value) {
    final text = recordDate(value);
    return text == 'Date not recorded' ? text : text.split(' ').first;
  }

  String accountLabel(Map<String, Object?> row) =>
      row['expense_account'] == null
      ? ''
      : '${row['expense_account']} · ${row['expense_name'] ?? 'Account unavailable'}';
  @override
  void initState() {
    super.initState();
    records = widget.ledger.cashOperations();
    loadChart();
  }

  @override
  void dispose() {
    amount.dispose();
    memo.dispose();
    super.dispose();
  }

  Future<void> loadChart() async {
    try {
      final next = await widget.ledger.activeCashExpenses();
      if (mounted)
        setState(() {
          choices = next;
          chartFailed = false;
          if (expenseCode != '6000' && !next.any((a) => a.code == expenseCode))
            expenseCode = '6000';
        });
    } catch (_) {
      if (mounted) setState(() => chartFailed = true);
    }
  }

  Future<void> post() async {
    if (busy ||
        !form.currentState!.validate() ||
        operation == CashOperation.expense && (choices == null || chartFailed))
      return;
    FocusScope.of(context).unfocus();
    final note = memo.text.trim(),
        value = parseMoney(amount.text),
        selected = operation;
    final code = selected == CashOperation.expense ? expenseCode : '6000';
    final expected = code == '6000'
        ? null
        : choices?.where((a) => a.code == code).firstOrNull;
    setState(() => busy = true);
    try {
      final review = await widget.ledger.reviewCash(
        operation: selected,
        amount: value,
        memo: note,
        expenseAccount: code,
        expectedExpense: expected,
      );
      if (!mounted) return;
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Post cash movement?'),
          scrollable: true,
          content: Text(
            '${date(review.date)}\n${names[selected]}\n${selected == CashOperation.expense ? '${review.expenseAccount} · ${review.expenseName}\n' : ''}${money(review.amount)}\n${review.memo}\n\nA posted entry is permanent. This records cash already received or paid; it does not transfer money.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm-cash-movement'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Post'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      await review.post();
      if (!mounted) return;
      amount.clear();
      memo.clear();
      final next = widget.ledger.cashOperations();
      setState(() {
        records = next;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cash movement posted · ${date(review.date)}')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Cash movement could not be posted. Account may have changed. Review again.',
            ),
          ),
        );
        await loadChart();
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reverse(Map<String, Object?> row) async {
    if (busy || row['kind'] == 'cash_reversal' || row['reversed_by'] != null)
      return;
    final original = Map<String, Object?>.unmodifiable(row),
        label = accountLabel(original);
    var reason = '';
    final key = GlobalKey<FormState>();
    setState(() => busy = true);
    try {
      final note = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Reverse posted movement?'),
          scrollable: true,
          content: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${date(original['created'])}\n${kinds[original['kind']]}\n${label.isNotEmpty ? '$label\n' : ''}${money(original['total'] as int)}\n${original['memo']}\n\nPost the exact opposite today. This preserves the original and its account, even if archived. It does not move money.',
                ),
                TextFormField(
                  onChanged: (v) => reason = v,
                  maxLength: 250,
                  decoration: const InputDecoration(
                    labelText: 'Correction reason',
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Reason required' : null,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (key.currentState!.validate())
                  Navigator.pop(context, reason.trim());
              },
              child: const Text('Post reversal'),
            ),
          ],
        ),
      );
      if (note == null || !mounted) return;
      await widget.ledger.reverseCash(
        originalId: original['id'] as int,
        reason: note,
        expectedOriginal: original,
      );
      if (mounted) {
        final next = widget.ledger.cashOperations();
        setState(() {
          records = next;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cash movement reversed. Original retained.'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => records = widget.ledger.cashOperations());
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not reverse movement. No records changed.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Cash operations')),
      floatingActionButton: nexaWorkspaceMenu(
        context,
        WorkspaceSection.finance,
        enabled: !busy,
      ),
      body: ListView(
        padding: nexaPagePadding(context),
        children: [
          const NexaPageIntro(
            kicker: 'Finance / cash operations',
            title: 'Cash operations',
            subtitle: 'Capital, expenses and owner drawings.',
          ),
          const Text(
            'Record actual cash movements only. Sales, stock purchases and customer/supplier settlements are posted in their own modules. Owner drawings are not business expenses.',
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Form(
                key: form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<CashOperation>(
                      key: const Key('cash-operation-type'),
                      initialValue: operation,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Movement type',
                        border: OutlineInputBorder(),
                      ),
                      items: names.entries
                          .map(
                            (e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(e.value),
                            ),
                          )
                          .toList(),
                      onChanged: busy
                          ? null
                          : (v) {
                              if (v != null) setState(() => operation = v);
                            },
                    ),
                    if (operation == CashOperation.expense) ...[
                      const SizedBox(height: 12),
                      if (chartFailed)
                        OutlinedButton(
                          onPressed: busy ? null : loadChart,
                          child: const Text(
                            'Expense accounts unavailable. Retry',
                          ),
                        )
                      else if (choices == null)
                        const LinearProgressIndicator()
                      else
                        DropdownButtonFormField<String>(
                          key: ValueKey('cash-expense-account-$expenseCode'),
                          initialValue: expenseCode,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Expense account',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: '6000',
                              child: Text(
                                '6000 · General operating expenses',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            for (final a in choices!)
                              DropdownMenuItem(
                                value: a.code,
                                child: Text(
                                  '${a.code} · ${a.name}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: busy
                              ? null
                              : (v) {
                                  if (v != null)
                                    setState(() => expenseCode = v);
                                },
                        ),
                    ],
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: amount,
                      enabled: !busy,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Amount (RM)',
                        border: OutlineInputBorder(),
                      ),
                      validator: (s) {
                        try {
                          final n = parseMoney(s ?? '');
                          if (n > 0 && n <= 999999999) return null;
                        } catch (_) {}
                        return 'Enter a positive amount up to RM 9,999,999.99';
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: memo,
                      enabled: !busy,
                      maxLength: 250,
                      decoration: const InputDecoration(
                        labelText: 'Description / reference',
                        border: OutlineInputBorder(),
                      ),
                      validator: (s) =>
                          s == null || s.trim().isEmpty || s.trim().length > 250
                          ? 'Description required (1–250 characters)'
                          : null,
                    ),
                    FilledButton(
                      onPressed:
                          busy ||
                              operation == CashOperation.expense &&
                                  (choices == null || chartFailed)
                          ? null
                          : post,
                      child: Text(busy ? 'Please wait…' : 'Review & post'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Divider(),
          Text(
            'Posted cash movements',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          FutureBuilder<List<Map<String, Object?>>>(
            future: records,
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Text('Could not read posted movements.');
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              final data = snapshot.data!;
              if (data.isEmpty) return const Text('No cash movements yet.');
              return Column(
                children: [
                  for (final row in data)
                    ListTile(
                      key: ValueKey('cash-movement-${row['id']}'),
                      title: Text(
                        row['kind'] == 'cash_reversal'
                            ? 'Reversal · ${kinds[row['original_kind']] ?? 'Cash movement'}'
                            : kinds[row['kind']] ?? 'Cash movement',
                      ),
                      subtitle: Text(
                        [
                          date(row['created']),
                          if (accountLabel(row).isNotEmpty) accountLabel(row),
                          row['memo'].toString(),
                          if (row['reversed_by'] != null)
                            'Reversed ${date(row['reversal_date'])}'
                          else if (row['kind'] == 'cash_reversal')
                            'Reverses ${date(row['original_date'])}'
                          else
                            'Tap to reverse',
                        ].join('\n'),
                      ),
                      trailing: Text(
                        money(
                          (row['kind'] == 'cash_reversal'
                                  ? (row['original_kind'] == 'capital' ? -1 : 1)
                                  : (row['kind'] == 'capital' ? 1 : -1)) *
                              (row['total'] as int),
                        ),
                      ),
                      onTap:
                          busy ||
                              row['kind'] == 'cash_reversal' ||
                              row['reversed_by'] != null
                          ? null
                          : () => reverse(row),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}
