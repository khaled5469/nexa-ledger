import 'package:flutter/material.dart';
import 'workspace_ui.dart';

import 'ledger.dart';
import 'record_dates.dart';

class StockCountPage extends StatefulWidget {
  const StockCountPage({
    super.key,
    required this.ledger,
    required this.productId,
  });
  final Ledger ledger;
  final int productId;
  @override
  State<StockCountPage> createState() => _StockCountPageState();
}

class _StockCountPageState extends State<StockCountPage> {
  final form = GlobalKey<FormState>();
  final count = TextEditingController(),
      cost = TextEditingController(),
      reason = TextEditingController();
  Map<String, Object?>? product;
  List<Map<String, Object?>> history = [];
  bool busy = false, loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    count.dispose();
    cost.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    if (mounted)
      setState(() {
        loading = true;
        error = null;
      });
    try {
      final rows = await widget.ledger.db.query(
        'products',
        where: 'id=?',
        whereArgs: [widget.productId],
      );
      final events = await widget.ledger.stockCounts(widget.productId);
      if (!mounted) return;
      if (rows.length != 1) throw StateError('Product unavailable');
      setState(() {
        product = rows.single;
        history = events;
        count.text = product!['qty'].toString();
        cost.clear();
        reason.clear();
        loading = false;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          loading = false;
          error = 'Could not load stock. Refresh and try again.';
          product = null;
        });
    }
  }

  int? get counted => int.tryParse(count.text.trim());
  int get oldQty => product?['qty'] as int? ?? 0;
  int get oldValue => product?['stock_value'] as int? ?? 0;
  bool get increase => (counted ?? oldQty) > oldQty;
  StockCountPlan? get plan {
    try {
      if (counted == null || product == null) return null;
      return StockCountPlan(
        beforeQty: oldQty,
        beforeValue: oldValue,
        afterQty: counted!,
        addedUnitCost: increase ? parseMoney(cost.text) : 0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> post() async {
    if (busy || loading || !form.currentState!.validate()) return;
    final reviewed = plan, note = reason.text.trim();
    if (reviewed == null) return;
    setState(() => busy = true);
    try {
      final accept = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('Post stock adjustment?'),
          content: Text(
            '${reviewed.beforeQty} → ${reviewed.afterQty} units\nStock value: ${money(reviewed.beforeValue)} → ${money(reviewed.afterValue)}\nInventory loss / (gain): ${money(-reviewed.valueChange)}\n\nReason: $note\nThis records an audit entry and does not move cash.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Post count'),
            ),
          ],
        ),
      );
      if (accept != true || !mounted) return;
      await widget.ledger.recordStockCount(
        productId: widget.productId,
        expectedQty: reviewed.beforeQty,
        expectedValue: reviewed.beforeValue,
        countedQty: reviewed.afterQty,
        addedUnitCost: reviewed.addedUnitCost,
        reason: note,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Stock count posted.')));
      await reload();
    } catch (_) {
      if (mounted)
        setState(
          () => error =
              'Could not post. Stock may have changed; refresh before retrying.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = product, p = plan;
    return Scaffold(
        floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.inventory,enabled:!busy&&!loading),
      appBar: AppBar(
        title: const Text('Physical stock count'),
        actions: [
          IconButton(
            onPressed: busy || loading ? null : reload,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh stock',
          ),
        ],
      ),
      body: ListView(
        padding: nexaPagePadding(context),
        children: [
          const NexaPageIntro(kicker:'Inventory / audited adjustment',title:'Stock adjustment',subtitle:'Reconcile actual stock without rewriting history.'),
          if (loading) const LinearProgressIndicator(),
          if (error != null) Text(error!),
          if (row != null) ...[
            Text(
              row['name'].toString(),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(
              '${row['sku']} · $oldQty units · ${money(oldValue)} stock value',
            ),
            const SizedBox(height: 12),
            const Text(
              'Use only for physical count discrepancies, not purchases, sales or opening stock. Corrections are recorded, never silently overwritten.',
            ),
            const SizedBox(height: 12),
            Form(
              key: form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    key: const Key('counted-stock'),
                    controller: count,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Physically counted units',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (_) => counted == null ||
                            counted! < 0 ||
                            counted! > 100000000 ||
                            counted == oldQty
                        ? 'Enter a changed whole-unit count'
                        : null,
                  ),
                  if (increase) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('count-cost'),
                      controller: cost,
                      enabled: !busy,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Verified added unit cost (RM)',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                      validator: (v) {
                        try {
                          if (parseMoney(v ?? '') > 0 &&
                              parseMoney(v ?? '') <= 999999999) return null;
                        } catch (_) {}
                        return 'Enter a verified positive cost';
                      },
                    ),
                    const Text(
                      'Use actual acquisition cost, not selling price.',
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextFormField(
                    key: const Key('count-reason'),
                    controller: reason,
                    enabled: !busy,
                    maxLength: 250,
                    decoration: const InputDecoration(
                      labelText: 'Count reason',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Reason required'
                        : null,
                  ),
                  if (p != null)
                    Text(
                      'New value: ${money(p.afterValue)} · Inventory loss / (gain): ${money(-p.valueChange)}',
                    ),
                  FilledButton(
                    onPressed: busy || loading ? null : post,
                    child: const Text('Review & post count'),
                  ),
                ],
              ),
            ),
            const Divider(),
            Text(
              'Count history',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (history.isEmpty) const Text('No stock adjustments yet.'),
            for (final item in history)
              ListTile(
                title: Text(
                  '${item['before_qty']} → ${item['after_qty']} units',
                ),
                subtitle: Text(
                  '${recordDate(item['created'])}\n${item['memo']}\n${money(item['before_value'] as int)} → ${money(item['after_value'] as int)}',
                ),
              ),
          ],
        ],
      ),
    );
  }
}
