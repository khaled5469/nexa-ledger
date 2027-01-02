import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'catalog.dart';
import 'ledger.dart';

enum InventoryViewMode { list, grid }

/// The same catalogue rows power both views. Grid dimensions follow available
/// content width and text scaling, rather than forcing tiny fixed tiles.
SliverGridDelegate inventoryGridDelegate(BuildContext context, double width) {
  final scaler = MediaQuery.textScalerOf(context);
  final scale = math.max(scaler.scale(14) / 14, scaler.scale(18) / 18);
  const gap = 10.0;
  final minTileWidth = 134.0 * math.max(1.0, scale);
  final columns = ((width + gap) / (minTileWidth + gap))
      .floor()
      .clamp(1, 5)
      .toInt();
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: columns,
    crossAxisSpacing: gap,
    mainAxisSpacing: gap,
    mainAxisExtent: (300.0 + math.max(0.0, scale - 1.0) * 235.0).toDouble(),
  );
}

/// Grid keeps stock counts and master edits as separate actions. No database
/// writes are performed here; callbacks lead to the existing guarded routes.
class InventoryGridCard extends StatelessWidget {
  const InventoryGridCard({
    super.key,
    required this.row,
    this.onCount,
    this.onEdit,
  });
  final Map<String, Object?> row;
  final VoidCallback? onCount, onEdit;
  @override
  Widget build(BuildContext context) {
    final details = ProductDetails.fromRow(row);
    final colors = Theme.of(context).colorScheme,
        text = Theme.of(context).textTheme;
    final stock = row['qty'] as int;
    final low = isLowStock(row);
    final stockText = stock == 0
        ? 'Out of stock'
        : low
        ? 'Low stock · $stock ${details.unit}'
        : 'In stock · $stock ${details.unit}';
    final metadata = [
      details.category,
      details.brand,
    ].where((s) => s.isNotEmpty).join(' · ');
    return Card(
      key: ValueKey('inventory-grid-product-${row['id']}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: InkWell(
              onTap: onCount,
              key: ValueKey('inventory-grid-count-area-${row['id']}'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.inventory_2_outlined,
                        size: 18,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      row['name'].toString(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'SKU: ${row['sku']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall,
                    ),
                    if (metadata.isNotEmpty)
                      Text(
                        metadata,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    const Spacer(),
                    Text(
                      'Selling price',
                      style: text.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '${money(row['price'] as int)} / ${details.unit}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.primary,
                      ),
                    ),
                    Text(
                      stockText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: stock == 0 || low
                            ? colors.error
                            : colors.primary,
                      ),
                    ),
                    Text(
                      'Book value ${money(row['stock_value'] as int)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                key: ValueKey('inventory-grid-stock-count-${row['id']}'),
                tooltip: 'Add stock or physical count',
                icon: const Icon(Icons.playlist_add_check),
                onPressed: onCount,
              ),
              IconButton(
                key: ValueKey('edit-master-${row['id']}'),
                tooltip: 'Edit product details',
                icon: const Icon(Icons.edit_outlined),
                onPressed: onEdit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
