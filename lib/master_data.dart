// Master data is deliberately separate from all accounting postings.
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import 'ledger.dart';

String masterText(
  String value,
  String label, {
  int limit = 500,
  bool optional = false,
}) {
  final trimmed = value.trim();
  if ((!optional && trimmed.isEmpty) ||
      trimmed.length > limit ||
      RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]')
          .hasMatch(trimmed)) {
    throw ArgumentError(
      '$label must be ${optional ? "at most $limit" : "1–$limit"} characters, without control characters.',
    );
  }
  return trimmed;
}

int masterPrice(String input) {
  final price = parseMoney(input);
  if (price > 999999999)
    throw ArgumentError('Selling price exceeds the transaction limit.');
  return price;
}

String priceInput(int cents) =>
    '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

class MasterData {
  const MasterData(this.db);
  final Database db;

  Future<void> createCompany(String name) async {
    await db.insert('company', {
      'id': 1,
      'name': masterText(name, 'Company name'),
    });
  }

  Future<void> renameCompany(String expected, String name) async {
    final next = masterText(name, 'Company name');
    if (await db.update(
          'company',
          {'name': next},
          where: 'id=1 AND name=?',
          whereArgs: [expected],
        ) !=
        1) {
      throw StateError('Company changed. Reload before editing.');
    }
  }

  Map<String, Object?> productFields(String name, String sku, String price) => {
    'name': masterText(name, 'Product name'),
    'sku': masterText(sku, 'SKU'),
    'price': masterPrice(price),
  };

  Map<String, Object?> partyFields(String name, String phone) => {
    'name': masterText(name, 'Name'),
    'phone': masterText(phone, 'Phone', limit: 250, optional: true),
  };

  Future<int> addProduct(String name, String sku, String price) =>
      db.transaction((txn) async {
        final fields = productFields(name, sku, price);
        await _uniqueSku(txn, fields['sku'] as String);
        return txn.insert('products', fields);
      });

  Future<void> _uniqueSku(DatabaseExecutor txn, String sku, {int? id}) async {
    if ((await txn.query(
      'products',
      columns: ['id'],
      where: id == null ? 'sku=?' : 'sku=? AND id!=?',
      whereArgs: [sku, if (id != null) id],
    )).isNotEmpty) {
      throw ArgumentError('SKU already exists.');
    }
  }

  Future<void> editProduct(
    Map<String, Object?> expected,
    String name,
    String sku,
    String price,
  ) async {
    final fields = productFields(name, sku, price);
    await db.transaction((txn) async {
      final id = expected['id'] as int;
      await _uniqueSku(txn, fields['sku'] as String, id: id);
      if (fields['price'] != expected['price'] && await productHasPostedSale(txn, id)) {
        throw StateError('Selling price is locked after a posted sale.');
      }
      if (await txn.update(
            'products',
            fields,
            where: 'id=? AND name=? AND sku=? AND price=?',
            whereArgs: [
              id,
              expected['name'],
              expected['sku'],
              expected['price'],
            ],
          ) !=
          1) {
        throw StateError('Product details changed. Reload before editing.');
      }
    });
  }

  Future<int> addParty(String kind, String name, String phone) {
    if (!['customer', 'supplier'].contains(kind))
      throw ArgumentError('Invalid contact type.');
    return db.insert('parties', {'kind': kind, ...partyFields(name, phone)});
  }

  Future<void> editParty(
    Map<String, Object?> expected,
    String name,
    String phone,
  ) async {
    if (await db.update(
          'parties',
          partyFields(name, phone),
          where: 'id=? AND kind=? AND name=? AND phone=?',
          whereArgs: [
            expected['id'],
            expected['kind'],
            expected['name'],
            expected['phone'],
          ],
        ) !=
        1) {
      throw StateError('Contact details changed. Reload before editing.');
    }
  }
}

/// Opens a reviewed, prefilled form; the caller reloads even after stale errors.
Future<bool?> showMasterEditor(
  BuildContext context, {
  required String title,
  required String initialName,
  String? initialCode,
  int? initialPrice,
  required String note,
  required Future<void> Function(String name, String code, String price) save,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _MasterEditor(
    title: title,
    initialName: initialName,
    initialCode: initialCode,
    initialPrice: initialPrice,
    note: note,
    save: save,
  ),
);

class _MasterEditor extends StatefulWidget {
  const _MasterEditor({
    required this.title,
    required this.initialName,
    required this.initialCode,
    required this.initialPrice,
    required this.note,
    required this.save,
  });
  final String title, initialName, note;
  final String? initialCode;
  final int? initialPrice;
  final Future<void> Function(String, String, String) save;
  @override
  State<_MasterEditor> createState() => _MasterEditorState();
}

class _MasterEditorState extends State<_MasterEditor> {
  late final name = TextEditingController(text: widget.initialName);
  late final code = TextEditingController(text: widget.initialCode ?? '');
  late final price = TextEditingController(
    text: widget.initialPrice == null ? '' : priceInput(widget.initialPrice!),
  );
  bool busy = false, stale = false;
  String? error;

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    price.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (busy || stale) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save(name.text, code.text, price.text);
      if (mounted) {
        // PopScope prevents accidental back navigation while writing.
        setState(() {
          busy = false;
        });
        Navigator.pop(context, true);
      }
    } on StateError catch (e) {
      if (mounted)
        setState(() {
          stale = true;
          error = '${e.message} No records changed.';
        });
    } on ArgumentError catch (e) {
      if (mounted)
        setState(() {
          error = e.message.toString();
        });
    } on FormatException catch (e) {
      if (mounted)
        setState(() {
          error = e.message;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          error = 'Unable to save the details. No records changed.';
        });
    } finally {
      if (mounted)
        setState(() {
          busy = false;
        });
    }
  }

  Widget field(
    TextEditingController controller,
    String label,
    String key, {
    bool numeric = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      enabled: !busy && !stale,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.note),
          field(name, 'Name', 'master-name'),
          if (widget.initialCode != null)
            field(
              code,
              widget.initialPrice == null ? 'Phone' : 'SKU',
              'master-code',
            ),
          if (widget.initialPrice != null)
            field(price, 'Selling price (RM)', 'master-price', numeric: true),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context, false),
          child: Text(stale ? 'Close and reload' : 'Cancel'),
        ),
        FilledButton(
          onPressed: busy || stale ? null : save,
          child: Text(busy ? 'Saving…' : 'Save details'),
        ),
      ],
    ),
  );
}
