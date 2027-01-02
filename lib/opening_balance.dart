import 'package:flutter/material.dart';
import 'workspace_ui.dart';
import 'ledger.dart';
import 'report_data.dart';

const openingLabels = {
  OpeningKind.cash: 'Cash already held',
  OpeningKind.receivable: 'Customer owes you',
  OpeningKind.payable: 'You owe supplier',
  OpeningKind.inventory: 'Existing inventory',
};

class OpeningBalancePage extends StatefulWidget {
  const OpeningBalancePage({super.key, required this.ledger});
  final Ledger ledger;
  @override
  State<OpeningBalancePage> createState() => _OpeningBalancePageState();
}

class _OpeningBalancePageState extends State<OpeningBalancePage> {
  final entries = <OpeningEntry>[];
  final amount = TextEditingController(),
      quantity = TextEditingController(),
      reason = TextEditingController();
  List<Map<String, Object?>> products = [], parties = [], history = [];
  OpeningKind kind = OpeningKind.cash;
  int? entity;
  bool loading = true, available = false, busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    amount.dispose();
    quantity.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final can = await widget.ledger.canPostOpening();
      final p = await widget.ledger.db.query('products', orderBy: 'name');
      final a = await widget.ledger.db.query('parties', orderBy: 'name');
      final h = await widget.ledger.db.rawQuery("""
     SELECT d.*,p.name AS party_name,s.qty AS opening_qty,s.product_id,pr.name AS product_name,pr.sku
     FROM documents d LEFT JOIN parties p ON p.id=d.party_id
     LEFT JOIN opening_stock s ON s.id=d.id LEFT JOIN products pr ON pr.id=s.product_id
     WHERE d.kind IN ('opening_cash','opening_receivable','opening_payable','opening_inventory')
     ORDER BY d.id
   """);
      if (mounted)
        setState(() {
          products = p;
          parties = a;
          history = h;
          available = can;
          loading = false;
          error = null;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          loading = false;
          available = false;
          error = 'Opening records could not be read. No data changed.';
        });
    }
  }

  List<Map<String, Object?>> get choices => kind == OpeningKind.inventory
      ? products
      : parties
          .where((p) =>
              p['kind'] ==
              (kind == OpeningKind.receivable ? 'customer' : 'supplier'))
          .toList();
  String entityName(OpeningEntry e) {
    if (e.kind == OpeningKind.cash) return openingLabels[e.kind]!;
    final list = e.kind == OpeningKind.inventory ? products : parties;
    final row = list.firstWhere((r) => r['id'] == e.entityId,
        orElse: () => {'name': 'Missing record'});
    return '${openingLabels[e.kind]} · ${row['name']}';
  }

  void add() {
    try {
      final entry = OpeningEntry(kind, parseMoney(amount.text),
          entityId: kind == OpeningKind.cash ? null : entity,
          qty: kind == OpeningKind.inventory
              ? int.parse(quantity.text.trim())
              : 0);
      if (kind != OpeningKind.cash && !choices.any((r) => r['id'] == entity))
        throw ArgumentError('Select an existing record');
      OpeningPlan([...entries, entry], 'Draft');
      setState(() {
        entries.add(entry);
        amount.clear();
        quantity.clear();
        entity = null;
        error = null;
      });
    } catch (_) {
      setState(() => error =
          'Enter a valid amount, existing record and quantity where required. Each record can appear only once.');
    }
  }

  Future<void> review() async {
    if (busy) return;
    if (amount.text.trim().isNotEmpty || quantity.text.trim().isNotEmpty) {
      setState(() =>
          error = 'Add or clear the unfinished opening item before reviewing.');
      return;
    }
    final OpeningPlan plan;
    try {
      plan = OpeningPlan(entries, reason.text);
    } catch (_) {
      setState(() =>
          error = 'Enter a description and at least one valid opening item.');
      return;
    }
    setState(() => busy = true);
    try {
      final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                title: const Text('Post opening balances?'),
                scrollable: true,
                content: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                          'This is a one-time starting position at today’s posting date, not new income, expense or purchase. It cannot be edited or posted again. Confirm only after reconciling your existing books and exporting a backup.'),
                      const SizedBox(height: 12),
                      for (final k in OpeningKind.values)
                        Text(
                            '${openingLabels[k]}: ${reportMoney(plan.total(k))}'),
                      Text('Net opening equity: ${reportMoney(plan.equity)}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      Text('${plan.entries.length} items · ${plan.reason}'),
                    ]),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Post opening balances'))
                ],
              ));
      if (confirmed != true || !mounted) return;
      await widget.ledger.postOpening(plan);
      if (mounted) {
        entries.clear();
        await load();
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Opening balances posted.')));
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Opening was not posted: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = entries.isEmpty ? null : OpeningPlan(entries, 'Draft');
    return Scaffold(
        appBar: AppBar(title: const Text('Opening balances')),
        floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.finance,enabled:!busy&&!loading),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: nexaPagePadding(context), children: [
                const NexaPageIntro(kicker:"Finance / setup",title:"Opening balances",subtitle:"One-time starting position before trading."),
                if (error != null)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(error!,
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error))),
                if (!available) ...[
                  const Text(
                      'Opening setup is locked once any ledger document has been posted. Existing records are not changed.'),
                  if (history.isEmpty && error == null)
                    const Text('No opening batch recorded.'),
                  for (final row in history)
                    ListTile(
                        title: Text(
                            "${row['kind'].toString().replaceAll('opening_', 'Opening ')} #${row['id']}"),
                        subtitle: Text(
                            "${row['party_name'] ?? row['product_name'] ?? ''} ${row['opening_qty'] != null ? '· ${row['opening_qty']} units' : ''}\n${row['created']}\n${row['memo']}"),
                        trailing: Text(money(row['total'] as int))),
                ] else ...[
                  const Text(
                      'Set your starting cash, amounts owed by customers/to suppliers, and stock carrying values. Create your product and contact records first. Only available before the first posting.'),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<OpeningKind>(
                      key: const Key('opening-kind'),
                      initialValue: kind,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: 'Opening item'),
                      items: [
                        for (final k in OpeningKind.values)
                          DropdownMenuItem(
                              value: k, child: Text(openingLabels[k]!))
                      ],
                      onChanged: busy
                          ? null
                          : (v) {
                              if (v != null)
                                setState(() {
                                  kind = v;
                                  entity = null;
                                  amount.clear();
                                  quantity.clear();
                                });
                            }),
                  if (kind != OpeningKind.cash)
                    DropdownButtonFormField<int>(
                        key: ValueKey(
                            'opening-entity-${kind.name}-${entity ?? 0}'),
                        initialValue: entity,
                        isExpanded: true,
                        decoration: InputDecoration(
                            labelText: kind == OpeningKind.inventory
                                ? 'Product'
                                : 'Contact'),
                        items: [
                          for (final r in choices)
                            DropdownMenuItem(
                                value: r['id'] as int,
                                child: Text(
                                    kind == OpeningKind.inventory
                                        ? "${r['sku']} · ${r['name']}"
                                        : r['name'].toString(),
                                    overflow: TextOverflow.ellipsis))
                        ],
                        onChanged:
                            busy ? null : (v) => setState(() => entity = v)),
                  if (kind != OpeningKind.cash && choices.isEmpty)
                    const Text(
                        'No matching records. Return to Inventory, Customers or Suppliers to create one.'),
                  if (kind == OpeningKind.inventory)
                    TextField(
                        key: const Key('opening-quantity'),
                        controller: quantity,
                        enabled: !busy,
                        keyboardType: TextInputType.number,
                        decoration:
                            const InputDecoration(labelText: 'Whole units')),
                  TextField(
                      key: const Key('opening-amount'),
                      controller: amount,
                      enabled: !busy,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                          labelText: kind == OpeningKind.inventory
                              ? 'Total carrying value (RM)'
                              : 'Amount (RM)',
                          helperText: kind == OpeningKind.inventory
                              ? 'Total value, not selling price or unit cost.'
                              : null)),
                  OutlinedButton(
                      onPressed: busy ? null : add,
                      child: const Text('Add opening item')),
                  for (var i = 0; i < entries.length; i++)
                    ListTile(
                        title: Text(entityName(entries[i])),
                        subtitle: Text(
                            '${entries[i].kind == OpeningKind.inventory ? '${entries[i].qty} units · ' : ''}${money(entries[i].amount)}'),
                        trailing: IconButton(
                            tooltip: 'Remove draft line',
                            onPressed: busy
                                ? null
                                : () => setState(() => entries.removeAt(i)),
                            icon: const Icon(Icons.delete_outline))),
                  if (draft != null)
                    Text('Net opening equity: ${reportMoney(draft.equity)}',
                        style: Theme.of(context).textTheme.titleMedium),
                  TextField(
                      key: const Key('opening-reason'),
                      controller: reason,
                      maxLength: 250,
                      enabled: !busy,
                      decoration: const InputDecoration(
                          labelText: 'Description / source of balances')),
                  FilledButton(
                      onPressed: busy || entries.isEmpty ? null : review,
                      child: const Text('Review opening balances')),
                ],
              ]));
  }
}
