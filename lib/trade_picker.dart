import 'package:flutter/material.dart';

import 'catalog.dart';
import 'ledger.dart';

/// Full-screen local catalogue. Selecting a card returns its stable ID only;
/// basket quantities, acquisition cost and ledger posting remain in the POS.
class TradeProductPicker extends StatefulWidget {
  const TradeProductPicker({
    super.key,
    required this.products,
    required this.sale,
  });
  final List<Map<String, Object?>> products;
  final bool sale;
  @override
  State<TradeProductPicker> createState() => _TradeProductPickerState();
}

class _TradeProductPickerState extends State<TradeProductPicker> {
  final query = TextEditingController();
  final scroll = ScrollController();
  bool availableOnly = false;

  @override
  void dispose() {
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  void updateFilter() {
    setState(() {});
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  bool canChoose(Map<String, Object?> row) =>
      !widget.sale || (row['qty'] as int) > 0;

  String stockLabel(Map<String, Object?> row, ProductDetails details) {
    final stock = row['qty'] as int;
    return stock == 0
        ? 'Out of stock'
        : '${isLowStock(row) ? "Low stock · " : ""}$stock ${details.unit} available';
  }

  void choose(Map<String, Object?> row) {
    if (canChoose(row)) Navigator.pop(context, row['id'] as int);
  }

  Future<void> showDetails(Map<String, Object?> row) async {
    final details = ProductDetails.fromRow(row);
    final selected = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(row['name'].toString()),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("SKU: ${row['sku']}"),
            if (details.barcode.isNotEmpty) Text('Barcode: ${details.barcode}'),
            if (details.brand.isNotEmpty) Text('Brand: ${details.brand}'),
            if (details.category.isNotEmpty)
              Text('Category: ${details.category}'),
            Text('Unit: ${details.unit}'),
            Text(stockLabel(row, details)),
            if (widget.sale)
              Text('Selling price: ${money(row['price'] as int)}'),
            if (details.description.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Description',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(details.description),
            ],
            if (!widget.sale)
              const Text('Enter the actual acquisition cost after choosing.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: canChoose(row)
                ? () => Navigator.pop(context, true)
                : null,
            child: const Text('Select product'),
          ),
        ],
      ),
    );
    if (selected == true && mounted) choose(row);
  }

  Widget productCard(Map<String, Object?> row) {
    final details = ProductDetails.fromRow(row);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final enabled = canChoose(row);
    final stock = row['qty'] as int;
    final meta = [
      details.brand,
      details.category,
    ].where((s) => s.isNotEmpty).join(' · ');
    final alert = stock == 0 || isLowStock(row);
    return Card(
      key: ValueKey('trade-grid-product-${row['id']}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: InkWell(
              key: ValueKey('trade-select-product-${row['id']}'),
              onTap: enabled ? () => choose(row) : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.inventory_2_outlined,
                        size: 20,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      row['name'].toString(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'SKU: ${row['sku']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    if (meta.isNotEmpty)
                      Text(
                        meta,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    const Spacer(),
                    if (widget.sale)
                      Text(
                        money(row['price'] as int),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.primary,
                        ),
                      ),
                    Text(
                      stockLabel(row, details),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: alert ? colors.error : colors.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            height: 48,
            child: TextButton.icon(
              key: ValueKey('trade-product-details-${row['id']}'),
              onPressed: () => showDetails(row),
              icon: const Icon(Icons.info_outline, size: 16),
              label: const Text(
                'Details',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = query.text
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty);
    final rows = widget.products
        .where((r) {
          if (availableOnly && (r['qty'] as int) <= 0) return false;
          final text = [
            r['name'],
            r['sku'],
            r['barcode'],
            r['category'],
            r['brand'],
            r['unit'],
            r['description'],
          ].whereType<Object>().join(' ').toLowerCase();
          return tokens.every(text.contains);
        })
        .toList(growable: false);
    final theme = Theme.of(context);
    return Scaffold(
      key: const Key('trade-full-screen-picker'),
      appBar: AppBar(title: const Text('Choose product')),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
              child: TextField(
                key: const Key('trade-product-search'),
                controller: query,
                onChanged: (_) => updateFilter(),
                decoration: InputDecoration(
                  labelText: 'Name, SKU or barcode',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear product search',
                          onPressed: () {
                            query.clear();
                            updateFilter();
                          },
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 4,
                children: [
                  Text(
                    'PRODUCT CATALOGUE',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (widget.sale)
                    FilterChip(
                      key: const Key('trade-in-stock-filter'),
                      label: const Text('In stock'),
                      selected: availableOnly,
                      onSelected: (value) {
                        availableOnly = value;
                        updateFilter();
                      },
                    ),
                  if (!widget.sale)
                    const Text('Enter acquisition cost after choosing.'),
                ],
              ),
            ),
            Expanded(
              child: rows.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'No matching products',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final scale =
                            MediaQuery.textScalerOf(context).scale(14) / 14;
                        final usable = constraints.maxWidth - 28;
                        final columns = ((usable + 10) / (140 * scale + 10))
                            .floor()
                            .clamp(1, 5)
                            .toInt();
                        return GridView.builder(
                          key: const Key('trade-product-grid'),
                          controller: scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(14, 3, 14, 16),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                                mainAxisExtent:
                                    286.0 +
                                    (scale - 1).clamp(0.0, 4.0).toDouble() *
                                        174.0,
                              ),
                          itemCount: rows.length,
                          itemBuilder: (context, i) => productCard(rows[i]),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
