import 'package:flutter/material.dart';
import 'ledger.dart';
import 'master_data.dart';
import 'stock_count.dart';
import 'workspace_ui.dart';

/// The catalogue opens here for normal additions. Physical count discrepancies
/// are a separate audited flow; buying stock is always a posted purchase.
class RestockPage extends StatefulWidget {
  const RestockPage({super.key, required this.ledger, required this.productId});
  final Ledger ledger;
  final int productId;
  @override
  State<RestockPage> createState() => _RestockPageState();
}

class _RestockPageState extends State<RestockPage> {
  final form = GlobalKey<FormState>();
  final units = TextEditingController(),
      buy = TextEditingController(),
      sell = TextEditingController();
  RestockProductSnapshot? product;
  List<Map<String, Object?>> suppliers = [];
  bool loading = true, busy = false, credit = false;
  int? supplierId;
  String? error;

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    units.dispose();
    buy.dispose();
    sell.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    if (mounted)
      setState(() {
        loading = true;
        error = null;
      });
    try {
      final current = await widget.ledger.loadRestockProduct(widget.productId);
      final contacts = await widget.ledger.db
          .query('parties', where: "kind='supplier'", orderBy: 'name');
      if (!mounted) return;
      setState(() {
        product = current;
        suppliers = contacts;
        units.clear();
        buy.text =
            current.buyingPrice == null ? '' : priceInput(current.buyingPrice!);
        sell.text = priceInput(current.sellingPrice);
        credit = false;
        supplierId = null;
        loading = false;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          product = null;
          loading = false;
          error = 'Could not load stock. Refresh and try again.';
        });
    }
  }

  int? get addition {
    final n = int.tryParse(units.text.trim());
    final p = product;
    return p != null &&
            n != null &&
            n > 0 &&
            n <= 1000000 &&
            p.quantity + n <= 100000000
        ? n
        : null;
  }

  int? _price(TextEditingController field, {bool positive = false}) {
    try {
      final n = parseMoney(field.text);
      return n <= 999999999 && (!positive || n > 0) ? n : null;
    } catch (_) {
      return null;
    }
  }

  bool get draftChanged {
    final p = product;
    return p != null &&
        (units.text.trim().isNotEmpty ||
            buy.text !=
                (p.buyingPrice == null ? '' : priceInput(p.buyingPrice!)) ||
            sell.text != priceInput(p.sellingPrice) ||
            credit ||
            supplierId != null);
  }

  Future<void> physicalCount() async {
    if (busy || loading) return;
    if (draftChanged) {
      final leave = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                title: const Text('Leave the add-stock draft?'),
                content: const Text(
                    'No purchase has been posted. Physical counts correct discrepancies and do not record purchases.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Keep draft')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Open physical count'))
                ],
              ));
      if (leave != true || !mounted) return;
    }
    setState(() => busy = true);
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => StockCountPage(
              ledger: widget.ledger, productId: widget.productId)));
      if (mounted) await reload();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String average(int stockValue, int qty) {
    if (qty <= 0) return '—';
    final q = BigInt.from(qty), v = BigInt.from(stockValue);
    return money(((v * BigInt.two + q) ~/ (q * BigInt.two)).toInt());
  }

  Future<void> review() async {
    if (busy || loading || product == null || !form.currentState!.validate())
      return;
    FocusScope.of(context).unfocus();
    final before = product!,
        qty = addition,
        cost = _price(buy, positive: true),
        price = _price(sell);
    if (qty == null || cost == null || price == null) return;
    final isCredit = credit, party = supplierId;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final plan = await widget.ledger.reviewRestock(
          expected: before,
          addedQuantity: qty,
          buyingPrice: cost,
          sellingPrice: price,
          credit: isCredit,
          supplierId: party);
      if (!mounted) return;
      final accepted = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                scrollable: true,
                title: const Text('Confirm added stock?'),
                content: Text(
                  '${plan.before.name}\n${plan.before.quantity} + ${plan.addedQuantity} = ${plan.newQuantity} ${plan.before.unit}\n\nBuying price: ${money(plan.buyingPrice)} / ${plan.before.unit}\nSelling price: ${money(plan.sellingPrice)} / ${plan.before.unit}\nPurchase total: ${money(plan.total)}\nInventory book value: ${money(plan.before.bookValue)} → ${money(plan.newBookValue)}\nAverage carrying cost: ${average(plan.newBookValue, plan.newQuantity)} (rounded)\n\n${plan.credit ? "Credit purchase · increases supplier payable" : "Cash purchase · reduces cash"}\nSupplier: ${plan.supplier?['name'] ?? "Unnamed cash supplier"}\n\nThis posts a purchase and updates the buying price reference. Posted sales, past purchase prices and costs are unchanged.',
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      key: const Key('confirm-restock'),
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Confirm add stock'))
                ],
              ));
      if (accepted != true || !mounted) return;
      await widget.ledger.postRestock(plan);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Stock purchase posted.')));
      await reload();
    } on StateError catch (e) {
      if (mounted)
        setState(() => error = '${e.message} No new records posted.');
    } on ArgumentError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } catch (_) {
      if (mounted)
        setState(() => error =
            'Could not add stock. No new records posted. Refresh before retrying.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget projectedCard(RestockProductSnapshot p) {
    final q = addition, cost = _price(buy, positive: true);
    final newQty = q == null ? null : p.quantity + q;
    // Use the posting cap and exact arithmetic before rendering an amount.
    final projected = q == null || cost == null
        ? null
        : BigInt.from(p.bookValue) + BigInt.from(q) * BigInt.from(cost);
    final validValue =
        projected != null && projected <= BigInt.from(9000000000000000);
    final theme = Theme.of(context), colors = theme.colorScheme;
    return Card(
        color: colors.primaryContainer,
        child: Padding(
            padding: const EdgeInsets.all(14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Projected new total stock',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(color: colors.onPrimaryContainer)),
              Text('${p.quantity} + ${q ?? "—"} = ${newQty ?? "—"} ${p.unit}',
                  key: const Key('restock-total-quantity'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.onPrimaryContainer)),
              const SizedBox(height: 6),
              if (q == null)
                const Text('Enter how many new units you are buying.'),
              if (q != null && cost != null)
                Text('Purchase total: ${money(q * cost)}',
                    key: const Key('restock-purchase-total')),
              if (validValue) ...[
                Text('New inventory book value: ${money(projected.toInt())}'),
                Text(
                    'Average carrying cost: ${average(projected.toInt(), newQty!)} / ${p.unit} (rounded)'),
              ] else if (projected != null)
                Text('Projected value exceeds the supported stock limit.',
                    style: TextStyle(color: colors.error)),
            ])));
  }

  @override
  Widget build(BuildContext context) {
    final p = product, colors = Theme.of(context).colorScheme;
    return PopScope(
        canPop: !busy,
        child: Scaffold(
          appBar: AppBar(title: const Text('Add stock'), actions: [
            IconButton(
                onPressed: busy || loading ? null : reload,
                icon: const Icon(Icons.refresh),
                tooltip: 'Refresh stock')
          ]),
          floatingActionButton: nexaWorkspaceMenu(
              context, WorkspaceSection.inventory,
              enabled: !busy && !loading),
          body: ListView(padding: nexaPagePadding(context), children: [
            const NexaPageIntro(
                kicker: 'Inventory / stock purchase',
                title: 'Add stock',
                subtitle: 'Buy new units and see the total before confirming.'),
            if (loading) const LinearProgressIndicator(),
            if (error != null && p == null)
              Text(error!, style: TextStyle(color: colors.error)),
            if (p != null) ...[
              Text(p.name, style: Theme.of(context).textTheme.titleLarge),
              Text('${p.sku} · Current stock: ${p.quantity} ${p.unit}'),
              Text('Current inventory book value: ${money(p.bookValue)}'),
              const SizedBox(height: 12),
              Form(
                  key: form,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        NexaSectionCard(
                            title: 'Add units',
                            icon: Icons.add_box_outlined,
                            children: [
                              TextFormField(
                                  key: const Key('restock-quantity'),
                                  controller: units,
                                  enabled: !busy && !loading,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                      labelText: 'Quantity to add (${p.unit})'),
                                  onChanged: (_) => setState(() {}),
                                  validator: (_) => addition == null
                                      ? 'Enter a positive quantity within stock limits'
                                      : null),
                            ]),
                        NexaSectionCard(
                            title: 'Product prices',
                            icon: Icons.sell_outlined,
                            children: [
                              TextFormField(
                                  key: const Key('restock-buy-price'),
                                  controller: buy,
                                  enabled: !busy && !loading,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: const InputDecoration(
                                      labelText: 'Buying price per unit (RM)'),
                                  onChanged: (_) => setState(() {}),
                                  validator: (_) => _price(buy,
                                              positive: true) ==
                                          null
                                      ? 'Enter the actual positive purchase cost'
                                      : null),
                              const Text(
                                  'Enter the actual cost for these new units. This also updates the buying price reference, not past costs.'),
                              const SizedBox(height: 10),
                              TextFormField(
                                  key: const Key('restock-sell-price'),
                                  controller: sell,
                                  enabled: !busy && !loading,
                                  readOnly: p.sellingPriceLocked,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: InputDecoration(
                                      labelText: 'Selling price per unit (RM)',
                                      suffixIcon: p.sellingPriceLocked
                                          ? const Icon(Icons.lock_outline)
                                          : null),
                                  onChanged: (_) => setState(() {}),
                                  validator: (_) => _price(sell) == null
                                      ? 'Enter a valid selling price'
                                      : null),
                              if (p.sellingPriceLocked)
                                const Text(
                                    'Selling price is locked after a posted sale.')
                              else
                                const Text(
                                    'Selling price can be edited until the first posted sale.'),
                            ]),
                        projectedCard(p),
                        NexaSectionCard(
                            title: 'Payment',
                            icon: Icons.payments_outlined,
                            children: [
                              Wrap(spacing: 8, children: [
                                ChoiceChip(
                                    label: const Text('Cash'),
                                    selected: !credit,
                                    onSelected: busy
                                        ? null
                                        : (_) =>
                                            setState(() => credit = false)),
                                ChoiceChip(
                                    label: const Text('Credit'),
                                    selected: credit,
                                    onSelected: busy
                                        ? null
                                        : (_) => setState(() => credit = true)),
                              ]),
                              const SizedBox(height: 8),
                              DropdownButtonFormField<int>(
                                  key: ValueKey(
                                      'restock-supplier-${supplierId ?? 0}-$credit'),
                                  initialValue: supplierId,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                      labelText: credit
                                          ? 'Supplier (required)'
                                          : 'Supplier (optional)'),
                                  items: [
                                    DropdownMenuItem<int>(
                                        value: null,
                                        child: Text(credit
                                            ? 'Choose supplier'
                                            : 'Unnamed cash supplier')),
                                    for (final supplier in suppliers)
                                      DropdownMenuItem<int>(
                                          value: supplier['id'] as int,
                                          child: Text(
                                              supplier['name'].toString(),
                                              overflow: TextOverflow.ellipsis))
                                  ],
                                  onChanged: busy
                                      ? null
                                      : (id) => setState(() => supplierId = id),
                                  validator: (id) => credit && id == null
                                      ? 'Choose a supplier for credit'
                                      : null),
                              Text(credit
                                  ? 'Credit purchase increases supplier payable.'
                                  : 'Cash purchase reduces cash and increases inventory.'),
                            ]),
                        if (error != null)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(error!,
                                  style: TextStyle(color: colors.error))),
                        FilledButton(
                            key: const Key('review-restock'),
                            onPressed: busy || loading ? null : review,
                            child: const Text('Review add stock')),
                      ])),
              const SizedBox(height: 12),
              NexaSectionCard(
                  title: 'Physical count',
                  icon: Icons.playlist_add_check,
                  children: [
                    const Text(
                        'Use only to reconcile discrepancies in actual stock. New purchases belong above.'),
                    OutlinedButton(
                        key: const Key('open-physical-count'),
                        onPressed: busy || loading ? null : physicalCount,
                        child: const Text('Open physical stock count')),
                  ]),
            ],
          ]),
        ));
  }
}
