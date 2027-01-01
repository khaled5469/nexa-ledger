import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import 'catalog.dart';
import 'master_data.dart';
import 'ledger.dart';
import 'record_dates.dart';

class ProductEditorPage extends StatefulWidget {
  const ProductEditorPage({super.key, required this.db, this.initial});
  final Database db;
  final Map<String, Object?>? initial;
  @override
  State<ProductEditorPage> createState() => _ProductEditorPageState();
}

class _ProductEditorPageState extends State<ProductEditorPage> {
  late final details = ProductDetails.fromRow(widget.initial ?? {});
  late final name = TextEditingController(
    text: widget.initial?['name'] as String? ?? '',
  );
  late final sku = TextEditingController(
    text: widget.initial?['sku'] as String? ?? '',
  );
  late final price = TextEditingController(
    text: widget.initial == null
        ? ''
        : priceInput(widget.initial!['price'] as int),
  );
  late final category = TextEditingController(text: details.category),
      brand = TextEditingController(text: details.brand),
      barcode = TextEditingController(text: details.barcode),
      unit = TextEditingController(text: details.unit),
      description = TextEditingController(text: details.description),
      reorder = TextEditingController(
        text: details.reorderLevel == 0 ? '' : details.reorderLevel.toString(),
      );
  bool busy = false, stale = false;
  String? error;
  @override
  void dispose() {
    for (final c in [
      name,
      sku,
      price,
      category,
      brand,
      barcode,
      unit,
      description,
      reorder,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (busy || stale) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final detail = ProductDetails.parse(
        category: category.text,
        brand: brand.text,
        barcode: barcode.text,
        unit: unit.text,
        description: description.text,
        reorder: reorder.text,
      );
      final catalog = ProductCatalog(widget.db);
      final initial = widget.initial;
      if (initial == null) {
        await catalog.add(name.text, sku.text, price.text, detail);
      } else {
        await catalog.edit(initial, name.text, sku.text, price.text, detail);
      }
      if (mounted) {
        setState(() => busy = false);
        Navigator.pop(context, true);
      }
    } on StateError catch (e) {
      if (mounted)
        setState(() {
          stale = true;
          error = '${e.message} No records changed.';
        });
    } on ArgumentError catch (e) {
      if (mounted) setState(() => error = e.message.toString());
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'Could not save product details. No records changed.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(
    TextEditingController c,
    String label,
    String key, {
    String? hint,
    bool numeric = false,
    bool integer = false,
  }) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: TextField(
          key: ValueKey(key),
          controller: c,
          enabled: !busy && !stale,
          keyboardType: numeric
              ? TextInputType.numberWithOptions(decimal: !integer)
              : TextInputType.text,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
      );
  Widget section(String title, IconData icon, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              ...children,
            ],
          ),
        ),
      );
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme, initial = widget.initial;
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(initial == null ? 'New product' : 'Edit product'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              initial == null ? 'Create a product' : 'Product details',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            const Text(
              'Name, SKU and selling price are required. Other details are optional.',
            ),
            const SizedBox(height: 16),
            if (initial != null) ...[
              Text('Created: ${recordDate(initial['created_at'])}'),
              Text('Details updated: ${recordDate(initial['updated_at'])}'),
              const SizedBox(height: 12),
            ] else ...[
              const Text('Creation date is recorded automatically when saved.'),
              const SizedBox(height: 12),
            ],
            if (initial != null)
              Card(
                color: colors.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Current stock · ${initial['qty']}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        'Book value ${money(initial['stock_value'] as int)}',
                      ),
                      const Text(
                        'Stock and acquisition cost change only through audited stock transactions.',
                      ),
                    ],
                  ),
                ),
              ),
            section('Identification', Icons.qr_code_2, [
              field(name, 'Product name *', 'master-name'),
              field(sku, 'SKU *', 'master-code'),
              field(
                barcode,
                'Barcode',
                'product-barcode',
                hint: 'Optional · keep leading zeros',
              ),
            ]),
            section('Price & stock', Icons.sell_outlined, [
              field(
                price,
                'Selling price (RM) *',
                'master-price',
                numeric: true,
              ),
              field(
                unit,
                'Stock unit label',
                'product-unit',
                hint: 'unit, box, carton…',
              ),
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Label only; all quantities are whole units. No automatic pack conversion.',
                ),
              ),
              field(
                reorder,
                'Reorder level',
                'product-reorder',
                numeric: true,
                integer: true,
                hint: '0 = no low-stock alert',
              ),
            ]),
            section('Organization', Icons.category_outlined, [
              field(category, 'Category', 'product-category'),
              field(brand, 'Brand', 'product-brand'),
              field(
                description,
                'Description',
                'product-description',
                hint: 'Size, model or specification',
              ),
            ]),
            const Text(
              'Current names and SKUs may update document labels. Posted quantities, prices and values are never changed here.',
            ),
            const SizedBox(height: 16),
          ],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Material(
            color: colors.surface,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        error!,
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed:
                              busy ? null : () => Navigator.pop(context, false),
                          child: Text(stale ? 'Close and reload' : 'Cancel'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          onPressed: busy || stale ? null : save,
                          child: Text(
                            busy
                                ? 'Saving…'
                                : initial == null
                                    ? 'Add product'
                                    : 'Save details',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
