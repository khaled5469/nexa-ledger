import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import 'catalog.dart';
import 'database.dart';
import 'ledger.dart';
import 'master_data.dart';

/// All these names, quantities and prices are illustrative. They describe a
/// fictional Malaysian agricultural supply shop, not a real person's business
/// or current retail quotes. Synthetic barcode strings cannot collide with
/// real EANs. Prices are integer sen.
const agricultureDemoCompany = 'Sri Lenggeng';

// Only handles created by this module can read/write the special demo format.
final _demoDatabases = Expando<bool>('agriculture demo database');
bool isAgricultureDemo(Database db) => _demoDatabases[db] == true;

class _Item {
  const _Item(
    this.name,
    this.category,
    this.unit,
    this.price,
    this.cost,
    this.monthlyUnits,
    this.description,
  );
  final String name, category, unit, description;
  final int price, cost, monthlyUnits;
}

const _items = [
  _Item(
    'Tanah Campuran (Potting Mix) 5L',
    'Growing media',
    'bag',
    850,
    550,
    90,
    'All-purpose planting mix, sample 5-litre bag.',
  ),
  _Item(
    'Tanah Hitam 10kg',
    'Growing media',
    'bag',
    900,
    610,
    70,
    'Garden topsoil, sample 10 kg bag.',
  ),
  _Item(
    'Cocopeat Block 5kg',
    'Growing media',
    'block',
    1800,
    1220,
    50,
    'Compressed coconut coir growing medium.',
  ),
  _Item(
    'Sekam Padi Bakar 5L',
    'Growing media',
    'bag',
    650,
    400,
    65,
    'Burnt rice husk for planting media.',
  ),
  _Item(
    'Kompos Organik 10kg',
    'Fertiliser',
    'bag',
    1450,
    975,
    60,
    'Illustrative organic compost bag.',
  ),
  _Item(
    'Baja Organik Pellet 5kg',
    'Fertiliser',
    'bag',
    1600,
    1100,
    55,
    'General garden fertiliser, sample bag.',
  ),
  _Item(
    'Baja NPK 15-15-15 1kg',
    'Fertiliser',
    'bag',
    1200,
    800,
    64,
    'Balanced garden fertiliser, sample 1 kg bag.',
  ),
  _Item(
    'Baja NPK 15-15-15 25kg',
    'Fertiliser',
    'bag',
    10800,
    7900,
    18,
    'Bulk fertiliser, sample 25 kg sack.',
  ),
  _Item(
    'Baja Buah 1kg',
    'Fertiliser',
    'bag',
    1350,
    900,
    35,
    'Fruit-plant fertiliser, sample pack.',
  ),
  _Item(
    'Benih Cili Padi',
    'Vegetable seeds',
    'packet',
    400,
    220,
    65,
    'Small chilli seed packet.',
  ),
  _Item(
    'Benih Sawi Hijau',
    'Vegetable seeds',
    'packet',
    350,
    190,
    75,
    'Leaf mustard seed packet.',
  ),
  _Item(
    'Benih Kangkung',
    'Vegetable seeds',
    'packet',
    350,
    190,
    70,
    'Water spinach seed packet.',
  ),
  _Item(
    'Benih Bendi',
    'Vegetable seeds',
    'packet',
    450,
    250,
    58,
    'Okra seed packet.',
  ),
  _Item(
    'Benih Bayam',
    'Vegetable seeds',
    'packet',
    350,
    190,
    50,
    'Amaranth seed packet.',
  ),
  _Item(
    'Benih Timun',
    'Vegetable seeds',
    'packet',
    500,
    280,
    42,
    'Cucumber seed packet.',
  ),
  _Item(
    'Polibeg Hitam 8 x 12 in',
    'Nursery supplies',
    'pack',
    750,
    485,
    62,
    'Sample pack of nursery planting bags.',
  ),
  _Item(
    'Polibeg Hitam 12 x 12 in',
    'Nursery supplies',
    'pack',
    1050,
    700,
    38,
    'Sample pack of larger nursery bags.',
  ),
  _Item(
    'Tray Semaian 104 Lubang',
    'Nursery supplies',
    'tray',
    650,
    420,
    50,
    'Seedling tray with 104 cells.',
  ),
  _Item(
    'Pasu Plastik 8 in',
    'Nursery supplies',
    'piece',
    450,
    260,
    80,
    'Generic plastic plant pot.',
  ),
  _Item(
    'Pasu Plastik 12 in',
    'Nursery supplies',
    'piece',
    850,
    570,
    45,
    'Generic larger plant pot.',
  ),
  _Item(
    'Jaring Hitam 70% 2m',
    'Crop protection',
    'm',
    420,
    270,
    90,
    'Shade net sold by metre, illustrative.',
  ),
  _Item(
    'Jaring Sokongan Tanaman',
    'Crop protection',
    'roll',
    2200,
    1450,
    22,
    'Plant support trellis net.',
  ),
  _Item(
    'Tali Rafia 500g',
    'Crop protection',
    'roll',
    750,
    500,
    40,
    'Garden tying twine.',
  ),
  _Item(
    'Hos Kebun 15m',
    'Irrigation',
    'roll',
    4300,
    2980,
    24,
    'Garden water hose.',
  ),
  _Item(
    'Paip PE 16mm',
    'Irrigation',
    'm',
    160,
    95,
    180,
    'Irrigation pipe, by metre.',
  ),
  _Item(
    'Drip Emitter 4L/j',
    'Irrigation',
    'piece',
    100,
    55,
    200,
    'Illustrative drip irrigation emitter.',
  ),
  _Item(
    'Penyambung Paip 16mm',
    'Irrigation',
    'piece',
    150,
    85,
    110,
    'Irrigation connector.',
  ),
  _Item(
    'Penyiram Tanaman 5L',
    'Irrigation',
    'piece',
    1600,
    1050,
    28,
    'Plastic watering can.',
  ),
  _Item(
    'Penyodok Tangan',
    'Garden tools',
    'piece',
    950,
    620,
    32,
    'Hand garden trowel.',
  ),
  _Item(
    'Gunting Pangkas',
    'Garden tools',
    'piece',
    2600,
    1800,
    25,
    'Pruning scissors.',
  ),
  _Item(
    'Cangkul Kebun',
    'Garden tools',
    'piece',
    3200,
    2250,
    16,
    'Garden hoe.',
  ),
  _Item(
    'Sarung Tangan Kebun',
    'Garden tools',
    'pair',
    700,
    400,
    44,
    'General gardening gloves.',
  ),
];

/// No caller can pass an existing database or a real path to this function.
/// Each invocation owns a brand-new in-memory database, independent even
/// from another open in-memory database. The entire demo is discarded on exit.
Future<Database> openAgricultureDemo({
  DatabaseFactory? factory,
  DateTime? asOf,
}) async {
  final now = asOf ?? DateTime.now();
  final db = await openNexaDatabase(
    inMemoryDatabasePath,
    factory: factory,
    singleInstance: false,
  );
  try {
    await _seed(db, now);
    _demoDatabases[db] = true;
    return db;
  } catch (_) {
    await db.close();
    rethrow;
  }
}

/// Use the application's ordinary validated posting APIs. Backdate only the
/// newly created synthetic records on the private, disposable demo database;
/// there is deliberately no backdating capability on the real ledger.
Future<void> _seed(Database db, DateTime now) async {
  final ledger = Ledger(db),
      master = MasterData(db),
      catalog = ProductCatalog(db);
  final start = DateTime(now.year - 5, now.month, 1);
  DateTime demoDate(DateTime month, int day) {
    final last = DateTime(month.year, month.month + 1, 0).day;
    final date = DateTime(month.year, month.month, math.min(day, last), 9);
    return date.isAfter(now) ? now : date;
  }

  String timestamp(DateTime date) => date.toUtc().toIso8601String();
  Future<void> stamp(int doc, DateTime date) async {
    if (await db.update(
          'documents',
          {'created': timestamp(date)},
          where: 'id=?',
          whereArgs: [doc],
        ) !=
        1) {
      throw StateError('Could not date sample posting');
    }
  }

  await master.createCompany(agricultureDemoCompany);
  final products = <int>[];
  for (var i = 0; i < _items.length; i++) {
    final v = _items[i], sku = 'DEMO-AG-${(i + 1).toString().padLeft(3, '0')}';
    products.add(
      await catalog.add(
        v.name,
        sku,
        money(v.price).substring(3),
        ProductDetails(
          category: v.category,
          brand: 'Demo / generic',
          barcode: 'DEMOAG${(i + 1).toString().padLeft(4, '0')}',
          unit: v.unit,
          description: v.description,
          reorderLevel: math.max(3, v.monthlyUnits ~/ 4),
          buyingPrice: v.cost,
        ),
      ),
    );
  }
  final initialDate = demoDate(start, 1);
  await db.update('product_dates', {
    'created_at': timestamp(initialDate),
    'updated_at': timestamp(initialDate),
  });
  final customers = <int>[];
  for (final name in [
    'Demo dusun pelanggan A',
    'Demo kebun sayur B',
    'Demo nurseri C',
    'Demo landskap D',
    'Demo pekebun E',
    'Demo koperasi F',
  ]) {
    customers.add(await master.addParty('customer', name, ''));
  }
  final suppliers = <int>[];
  for (final name in [
    'Demo pembekal media tanaman',
    'Demo pembekal benih & baja',
    'Demo pembekal alatan & pengairan',
  ]) {
    suppliers.add(await master.addParty('supplier', name, ''));
  }
  await stamp(
    await ledger.recordCash(
      operation: CashOperation.ownerContribution,
      amount: 4500000,
      memo: 'Synthetic opening capital',
    ),
    initialDate,
  );
  final previousDue = <int, int>{}, stock = List.filled(_items.length, 0);
  int total(List<TradeLine> lines) =>
      lines.fold(0, (sum, l) => sum + l.qty * l.price);
  // Sixty completed months plus the current month-to-date, with a realistic
  // recurring mix of cash/credit sales, purchases, settlements and expenses.
  for (var monthIndex = 0; monthIndex <= 60; monthIndex++) {
    final month = DateTime(start.year, start.month + monthIndex, 1);
    for (final due in previousDue.entries) {
      if (due.value > 0)
        await stamp(
          await ledger.settle(partyId: due.key, amount: due.value),
          demoDate(month, 1),
        );
    }
    previousDue.clear();
    final incoming = <List<TradeLine>>[[], [], []];
    final purchased = List.filled(_items.length, 0);
    for (var i = 0; i < _items.length; i++) {
      final item = _items[i];
      final regularQty = item.monthlyUnits + ((monthIndex + i * 3) % 11) - 5;
      final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
      final qty = monthIndex == 60
          ? math.max(1, (regularQty * now.day / daysInMonth).ceil()).toInt()
          : regularQty;
      purchased[i] = qty;
      stock[i] += qty;
      // Mild volume and cost variation; prices remain sample integers.
      final cost =
          (item.cost + ((monthIndex + i) % 5) * math.max(1, item.cost ~/ 100))
              .toInt();
      incoming[i % 3].add(TradeLine(products[i], qty, cost));
    }
    final due = <int, int>{};
    for (var i = 0; i < 3; i++) {
      final credit = i != 0, party = suppliers[i], lines = incoming[i];
      await stamp(
        await ledger.trade(
          sale: false,
          credit: credit,
          partyId: party,
          lines: lines,
        ),
        demoDate(month, 2 + i),
      );
      if (credit) due[party] = total(lines);
    }
    for (var group = 0; group < 4; group++) {
      final basket = <TradeLine>[];
      for (var i = group; i < _items.length; i += 4) {
        final item = _items[i];
        // Keep some buffer inventory, with a visible low/empty stock example
        // in the latest month. Never sell more than the purchased balance.
        final qty = monthIndex == 60 && i < 2
            ? (i == 0 ? stock[i] : stock[i] - 2)
            : math.min(
                stock[i],
                math.max(1, purchased[i] - ((i + monthIndex) % 3)),
              );
        if (qty <= 0) continue;
        stock[i] -= qty;
        basket.add(TradeLine(products[i], qty, item.price));
      }
      final credit = group == 1 || group == 2,
          party = customers[(monthIndex + group) % customers.length];
      await stamp(
        await ledger.trade(
          sale: true,
          credit: credit,
          partyId: party,
          lines: basket,
        ),
        demoDate(month, 6 + group * 4),
      );
      if (credit) due[party] = (due[party] ?? 0) + total(basket);
    }
    for (final e in due.entries) {
      final amount = e.value * 3 ~/ 4;
      if (amount > 0)
        await stamp(
          await ledger.settle(partyId: e.key, amount: amount),
          demoDate(month, 21),
        );
      previousDue[e.key] = e.value - amount;
    }
    await stamp(
      await ledger.recordCash(
        operation: CashOperation.expense,
        amount: 125000 + (monthIndex % 6) * 1500,
        memo: 'Demo shop rent and utilities',
      ),
      demoDate(month, 24),
    );
    await stamp(
      await ledger.recordCash(
        operation: CashOperation.expense,
        amount: 36000 + (monthIndex % 5) * 2200,
        memo: 'Demo transport and supplies',
      ),
      demoDate(month, 25),
    );
    await stamp(
      await ledger.recordCash(
        operation: CashOperation.ownerWithdrawal,
        amount: 80000,
        memo: 'Demo owner drawings',
      ),
      demoDate(month, 27),
    );
    if (monthIndex < 60 && monthIndex % 4 == 3) {
      final i = (monthIndex * 5) % _items.length, id = products[i];
      final current =
          (await db.query('products', where: 'id=?', whereArgs: [id])).single;
      final beforeQty = current['qty'] as int;
      final change = monthIndex % 8 == 7 && beforeQty > 0 ? -1 : 2;
      final afterQty = beforeQty + change;
      await stamp(
          await ledger.recordStockCount(
              productId: id,
              expectedQty: beforeQty,
              expectedValue: current['stock_value'] as int,
              countedQty: afterQty,
              addedUnitCost: change > 0 ? _items[i].cost : 0,
              reason: change > 0
                  ? 'Demo physical count: extra units found'
                  : 'Demo physical count: stock shrinkage'),
          demoDate(month, 28));
      stock[i] = afterQty;
    }
  }
}
