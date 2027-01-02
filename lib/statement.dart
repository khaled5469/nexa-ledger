import 'package:flutter/material.dart';
import 'workspace_ui.dart';

import 'ledger.dart';
import 'record_dates.dart';
import 'report_data.dart';

class StatementPage extends StatefulWidget {
  const StatementPage({
    super.key,
    required this.ledger,
    required this.partyId,
    required this.name,
    required this.customer,
  });
  final Ledger ledger;
  final int partyId;
  final String name;
  final bool customer;
  @override
  State<StatementPage> createState() => _StatementPageState();
}

class _StatementPageState extends State<StatementPage> {
  final amount = TextEditingController();
  late Future<List<Map<String, Object?>>> data;
  bool busy = false;
  String get settlementLabel =>
      widget.customer ? 'receipt' : 'supplier payment';
  @override
  void initState() {
    super.initState();
    data = widget.ledger.statement(widget.partyId);
  }

  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  void message(String text) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void reload() {
    if (mounted) {
      final next = widget.ledger.statement(widget.partyId);
      setState(() {
        data = next;
      });
    }
  }

  Future<void> pay(BigInt balance) async {
    if (busy) return;
    final int value;
    try {
      value = parseMoney(amount.text);
      if (value <= 0 || value > 999999999 || BigInt.from(value) > balance)
        throw ArgumentError();
    } catch (_) {
      message('Enter a positive amount within the outstanding balance.');
      return;
    }
    setState(() => busy = true);
    try {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Post $settlementLabel?'),
          scrollable: true,
          content: Text(
            '${widget.name}\n${money(value)}\nOutstanding after posting: ${reportMoney(balance - BigInt.from(value))}\n\nRecord only an actual settlement. This posts to your local ledger; it does not transfer money.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Post settlement'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      await widget.ledger.settle(partyId: widget.partyId, amount: value);
      if (mounted) {
        amount.clear();
        reload();
        message('Settlement posted.');
      }
    } catch (e) {
      message(
        'Settlement could not be posted. Refresh and check the outstanding amount.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> reverse(Map<String, Object?> row) async {
    if (busy ||
        row['kind'] != (widget.customer ? 'receipt' : 'payment') ||
        row['reversed_by'] != null) return;
    var reason = '';
    final form = GlobalKey<FormState>(),
        id = row['id'] as int,
        value = row['total'] as int;
    setState(() => busy = true);
    try {
      final note = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Reverse $settlementLabel?'),
          scrollable: true,
          content: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '#$id · ${money(value)}\n${widget.name}\n\nAn equal opposite cash entry restores ${money(value)} to outstanding. The original stays in the statement. Use only to correct an incorrect posting or record a real reversal. No money is transferred.',
                ),
                TextFormField(
                  key: const Key('settlement-reason'),
                  maxLength: 250,
                  onChanged: (v) => reason = v,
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
                if (form.currentState!.validate())
                  Navigator.pop(context, reason.trim());
              },
              child: const Text('Post reversal'),
            ),
          ],
        ),
      );
      if (note == null || !mounted) return;
      final correction = await widget.ledger.reverseSettlement(
        partyId: widget.partyId,
        originalId: id,
        expectedAmount: value,
        reason: note,
      );
      reload();
      message('Reversal #$correction posted.');
    } catch (_) {
      reload();
      message('Could not reverse settlement. No records changed.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String title(Map<String, Object?> row) {
    final labels = {
      'sale': 'Credit sale',
      'purchase': 'Credit purchase',
      'receipt': 'Receipt',
      'payment': 'Supplier payment',
      'opening_receivable': 'Opening receivable',
      'opening_payable': 'Opening payable',
      'receipt_reversal': 'Receipt reversal',
      'payment_reversal': 'Payment reversal',
      'sale_reversal': 'Sale reversal',
      'purchase_reversal': 'Purchase reversal',
    };
    final label = labels[row['kind']] ?? row['kind'];
    return [
      'sale',
      'purchase',
      'sale_reversal',
      'purchase_reversal',
    ].contains(row['kind'])
        ? label.toString()
        : "$label #${row['id']}";
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.name)),
        floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.more,enabled:!busy),
        body: FutureBuilder<List<Map<String, Object?>>>(
          future: data,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done)
              return const Center(child: CircularProgressIndicator());
            if (snapshot.hasError || !snapshot.hasData)
              return Center(
                child: OutlinedButton(
                  onPressed: reload,
                  child: const Text('Statement unavailable. Retry'),
                ),
              );
            var balance = BigInt.zero;
            final entries = <Widget>[];
            try {
              for (final r in snapshot.data!) {
                final change = partyBalanceChange(r, widget.customer);
                balance += change;
                if (balance < BigInt.zero)
                  throw StateError('Unexpected negative balance');
                final isOriginal =
                        r['kind'] == (widget.customer ? 'receipt' : 'payment'),
                    reversed = r['reversed_by'] != null;
                entries.add(
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            title(r),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            reportMoney(change),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(
                            "${recordDate(r['created'])} · Balance ${reportMoney(balance)}",
                          ),
                          if (reversed)
                            Text(
                              r['kind'] == 'sale' || r['kind'] == 'purchase'
                                  ? "Reversed on ${recordDate(r['reversed_by_date'])}"
                                  : "Reversed by #${r['reversed_by']}",
                            ),
                          if (r['reverses_id'] != null)
                            Text(
                              r['kind'] == 'sale_reversal' ||
                                      r['kind'] == 'purchase_reversal'
                                  ? "Reverses posting on ${recordDate(r['reverses_date'])} · ${r['memo']}"
                                  : "Reverses #${r['reverses_id']} · ${r['memo']}",
                            ),
                          if (isOriginal && !reversed)
                            OutlinedButton(
                              key: ValueKey("reverse-settlement-${r['id']}"),
                              onPressed: busy ? null : () => reverse(r),
                              child: const Text('Reverse settlement'),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              }
            } catch (_) {
              return const Center(
                child: Text('Statement does not reconcile. No changes made.'),
              );
            }
            return ListView(
              padding: nexaPagePadding(context),
              children: [
                NexaPageIntro(kicker:widget.customer?'Contacts / receivables':'Contacts / payables',title:'Account statement',subtitle:'Posted activity and settlements.'),
                Card(color:Theme.of(context).colorScheme.primaryContainer,child:Padding(padding:const EdgeInsets.all(16),child:Text(
                  'Outstanding: ${reportMoney(balance)}',
                  style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800),
                ))),
                TextField(
                  key: const Key('settlement-amount'),
                  controller: amount,
                  enabled: !busy,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Payment amount (RM)',
                  ),
                ),
                FilledButton(
                  onPressed: busy || balance <= BigInt.zero
                      ? null
                      : () => pay(balance),
                  child: Text(
                    widget.customer
                        ? 'Review receipt'
                        : 'Review supplier payment',
                  ),
                ),
                const Divider(),
                ...entries,
              ],
            );
          },
        ),
      );
}
