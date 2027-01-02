import 'package:sqflite/sqflite.dart';

import 'master_data.dart';
import 'ledger.dart';

/// Product catalogue attributes are descriptive only; never stock quantity,
/// acquisition cost or journal values. A unit label is not a conversion.
class ProductDetails {
  const ProductDetails({
    this.category = '',
    this.brand = '',
    this.barcode = '',
    this.unit = 'unit',
    this.description = '',
    this.reorderLevel = 0,
    this.buyingPrice,
  });
  final String category, brand, barcode, unit, description;
  final int reorderLevel;
  final int? buyingPrice;
  factory ProductDetails.fromRow(Map<String, Object?> row) => ProductDetails(
        category: row['category'] as String? ?? '',
        brand: row['brand'] as String? ?? '',
        barcode: row['barcode'] as String? ?? '',
        unit: row['unit'] as String? ?? 'unit',
        description: row['description'] as String? ?? '',
        reorderLevel: row['reorder_level'] as int? ?? 0,
        buyingPrice: row['buying_price'] as int?,
      );
  factory ProductDetails.parse({
    required String category,
    required String brand,
    required String barcode,
    required String unit,
    required String description,
    required String reorder,
    String buyingPrice = '',
  }) {
    final level = int.tryParse(reorder.trim().isEmpty ? '0' : reorder.trim());
    if (level == null || level < 0 || level > 100000000)
      throw ArgumentError(
        'Reorder level must be a whole number from 0 to 100,000,000.',
      );
    return ProductDetails(
      category: masterText(category, 'Category', limit: 120, optional: true),
      brand: masterText(brand, 'Brand', limit: 120, optional: true),
      barcode: masterText(barcode, 'Barcode', limit: 120, optional: true),
      unit: masterText(
        unit.trim().isEmpty ? 'unit' : unit,
        'Stock unit',
        limit: 60,
      ),
      description: masterText(description, 'Description', optional: true),
      reorderLevel: level,
      buyingPrice: parseReferenceBuyingPrice(buyingPrice),
    );
  }
  Map<String, Object?> get fields => {
        'category': category,
        'brand': brand,
        'barcode': barcode,
        'unit': unit,
        'description': description,
        'reorder_level': reorderLevel,
      };
  ProductDetails validated() {
    if (buyingPrice != null && (buyingPrice! < 0 || buyingPrice! > 999999999)) {
      throw ArgumentError('Buying price must be within the supported amount.');
    }
    return ProductDetails.parse(
      category: category,
      brand: brand,
      barcode: barcode,
      unit: unit,
      description: description,
      reorder: reorderLevel.toString(),
      buyingPrice: buyingPrice == null ? '' : priceInput(buyingPrice!),
    );
  }
}

/// Optional reference amount in exact sen. Zero is valid but markup has
/// no denominator; blank means not set. This never changes actual costs.
int? parseReferenceBuyingPrice(String input) =>
    input.trim().isEmpty ? null : masterPrice(input);

/// Markup = (selling - buying) / buying, rounded half-up to 2 decimals.
String? productMarkup(int? buying, int selling) {
  if (buying == null || buying <= 0 || selling < 0) return null;
  final difference = BigInt.from(selling) - BigInt.from(buying);
  final denom = BigInt.from(buying);
  final basis = (difference.abs() * BigInt.from(10000) * BigInt.two + denom) ~/
      (BigInt.two * denom);
  final whole = basis ~/ BigInt.from(100),
      decimal = (basis % BigInt.from(100)).toString().padLeft(2, '0');
  return '${difference.isNegative && basis != BigInt.zero ? "-" : ""}$whole.$decimal%';
}

bool isLowStock(Map<String, Object?> row) {
  final n = row['qty'], threshold = row['reorder_level'];
  return n is int &&
      threshold is int &&
      n > 0 &&
      threshold > 0 &&
      n <= threshold;
}

class ProductCatalog {
  const ProductCatalog(this.db);
  final Database db;
  static const _select =
      """SELECT p.*, d.id AS detail_id, COALESCE(d.category,'') AS category,
    COALESCE(d.brand,'') AS brand, COALESCE(d.barcode,'') AS barcode,
    COALESCE(d.unit,'unit') AS unit, COALESCE(d.description,'') AS description,
    COALESCE(d.reorder_level,0) AS reorder_level,
    dates.created_at AS created_at, dates.updated_at AS updated_at, ref.buying_price AS buying_price,
    EXISTS(SELECT 1 FROM document_lines l JOIN documents doc ON doc.id=l.document_id WHERE l.product_id=p.id AND doc.kind='sale') AS selling_price_locked
    FROM products p LEFT JOIN product_details d ON d.id=p.id
    LEFT JOIN product_dates dates ON dates.id=p.id
    LEFT JOIN product_reference_prices ref ON ref.id=p.id""";
  Future<List<Map<String, Object?>>> load() =>
      db.rawQuery('$_select ORDER BY p.name,p.id');
  static const _masterKeys = [
    'name',
    'sku',
    'price',
    'detail_id',
    'category',
    'brand',
    'barcode',
    'unit',
    'description',
    'reorder_level',
    'created_at',
    'updated_at',
    'buying_price',
  ];
  Future<void> _unique(
    DatabaseExecutor tx,
    String table,
    String key,
    String value,
    int? id,
    String label,
  ) async {
    if (value.isEmpty) return;
    if ((await tx.query(
      table,
      columns: ['id'],
      where: id == null ? '$key=?' : '$key=? AND id!=?',
      whereArgs: [value, if (id != null) id],
    ))
        .isNotEmpty) throw ArgumentError('$label already exists.');
  }

  Future<void> _writeReference(
      DatabaseExecutor tx, int id, int? buyingPrice) async {
    if (buyingPrice == null) {
      await tx
          .delete('product_reference_prices', where: 'id=?', whereArgs: [id]);
    } else {
      // Replace only this descriptive row; never a product or ledger entry.
      await tx.insert(
          'product_reference_prices', {'id': id, 'buying_price': buyingPrice},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<int> add(
    String name,
    String sku,
    String price,
    ProductDetails input,
  ) async {
    final basic = MasterData(db).productFields(name, sku, price),
        details = input.validated();
    return db.transaction((tx) async {
      await _unique(tx, 'products', 'sku', basic['sku'] as String, null, 'SKU');
      await _unique(
        tx,
        'product_details',
        'barcode',
        details.barcode,
        null,
        'Barcode',
      );
      final id = await tx.insert('products', basic);
      await tx.insert('product_details', {'id': id, ...details.fields});
      await _writeReference(tx, id, details.buyingPrice);
      final now = DateTime.now().toUtc().toIso8601String();
      await tx.insert('product_dates', {
        'id': id,
        'created_at': now,
        'updated_at': now,
      });
      return id;
    });
  }

  Future<void> edit(
    Map<String, Object?> expected,
    String name,
    String sku,
    String price,
    ProductDetails input,
  ) async {
    final basic = MasterData(db).productFields(name, sku, price),
        details = input.validated(),
        id = expected['id'] as int;
    await db.transaction((tx) async {
      final rows = await tx.rawQuery('$_select WHERE p.id=?', [id]);
      if (rows.length != 1 ||
          _masterKeys.any((key) => rows.single[key] != expected[key]))
        throw StateError('Product details changed. Reload before editing.');
      if (basic['price'] != rows.single['price'] &&
          await productHasPostedSale(tx, id)) {
        throw StateError('Selling price is locked after a posted sale.');
      }
      await _unique(tx, 'products', 'sku', basic['sku'] as String, id, 'SKU');
      await _unique(
        tx,
        'product_details',
        'barcode',
        details.barcode,
        id,
        'Barcode',
      );
      if (await tx.update('products', basic, where: 'id=?', whereArgs: [id]) !=
          1) throw StateError('Product unavailable.');
      if (rows.single['detail_id'] == null) {
        await tx.insert('product_details', {'id': id, ...details.fields});
      } else if (await tx.update(
            'product_details',
            details.fields,
            where: 'id=?',
            whereArgs: [id],
          ) !=
          1) {
        throw StateError('Product details unavailable.');
      }
      await _writeReference(tx, id, details.buyingPrice);
      final now = DateTime.now().toUtc().toIso8601String();
      if (rows.single['updated_at'] == null) {
        await tx.insert('product_dates', {
          'id': id,
          'created_at': null,
          'updated_at': now,
        });
      } else {
        // Preserve the original creation date, even for previously undated products.
        await tx.update(
          'product_dates',
          {'updated_at': now},
          where: 'id=?',
          whereArgs: [id],
        );
      }
    });
  }
}
