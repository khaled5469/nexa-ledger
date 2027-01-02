import 'package:flutter/material.dart';
import 'catalog.dart';
import 'ledger.dart';

class TradeProductPicker extends StatefulWidget {
  const TradeProductPicker(
      {super.key, required this.products, required this.sale});
  final List<Map<String, Object?>> products;
  final bool sale;
  @override
  State<TradeProductPicker> createState() => _TradeProductPickerState();
}

class _TradeProductPickerState extends State<TradeProductPicker> {
  final query = TextEditingController();
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = query.text
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty);
    final rows = widget.products.where((r) {
      final text = [
        r['name'],
        r['sku'],
        r['barcode'],
        r['category'],
        r['brand']
      ].whereType<Object>().join(' ').toLowerCase();
      return tokens.every(text.contains);
    }).toList(growable: false);
    return Dialog(
        child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: 480,
                maxHeight: MediaQuery.sizeOf(context).height * .65),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text('Choose product',
                              style: Theme.of(context).textTheme.titleLarge)),
                      IconButton(
                          tooltip: 'Close product picker',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close)),
                    ]),
                    TextField(
                        key: const Key('trade-product-search'),
                        controller: query,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                            labelText: 'Name, SKU or barcode',
                            prefixIcon: Icon(Icons.search))),
                    const SizedBox(height: 8),
                    Flexible(
                        child: ListView(shrinkWrap: true, children: [
                      if (rows.isEmpty)
                        const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('No matching products')),
                      for (final p in rows)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 4),
                          enabled: !widget.sale || (p['qty'] as int) > 0,
                          leading: CircleAvatar(
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .primaryContainer,
                              child: Icon(Icons.inventory_2_outlined,
                                  color:
                                      Theme.of(context).colorScheme.primary)),
                          title: Text(p['name'].toString(),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(
                              "${p['sku']} · ${p['qty']} ${ProductDetails.fromRow(p).unit} available" +
                                  (widget.sale
                                      ? "\n${money(p['price'] as int)}"
                                      : '')),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: !widget.sale || (p['qty'] as int) > 0
                              ? () => Navigator.pop(context, p['id'] as int)
                              : null,
                        ),
                    ])),
                  ]),
            )));
  }
}
