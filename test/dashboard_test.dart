import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/business.dart';
import 'package:nexaledger/dashboard.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/main.dart';
import 'package:nexaledger/report_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class SearchDatabase implements Database {
  final records = <Map<String, Object?>>[
    {
      'id': 1,
      'name': 'Blue Widget',
      'sku': 'BLUE-1',
      'qty': 0,
      'stock_value': 0,
      'price': 100,
    },
    {
      'id': 2,
      'name': 'Red Widget',
      'sku': 'RED-2',
      'qty': 5,
      'stock_value': 1000,
      'price': 300,
    },
  ];
  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async =>
      table == 'products' ? records : [];
  @override
  Future<List<Map<String,Object?>>> rawQuery(String sql,[List<Object?>? args])async=>sql.contains("FROM products p LEFT JOIN product_details")?records:[];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class HomeTransaction implements Transaction {
  @override
  Future<List<Map<String,Object?>>> query(String table,{bool? distinct,List<String>? columns,String? where,List<Object?>? whereArgs,String? groupBy,String? having,String? orderBy,int? limit,int? offset})async {
    if(table!='custom_expense_accounts')throw StateError('Unexpected dashboard fixture query: $table');
    return [];
  }
  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql,
          [List<Object?>? arguments]) async =>
      sql=='PRAGMA user_version' ? [{'user_version':13}] : sql.contains('COUNT(*)')
          ? [
              {'products': 2, 'empty': 1}
            ]
          : [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class HomeDatabase extends SearchDatabase {
  int refreshes = 0;
  @override
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action,
      {bool? exclusive}) {
    refreshes++;
    return action(HomeTransaction());
  }

  @override
  Future<List<Map<String, Object?>>> query(String table,
          {bool? distinct,
          List<String>? columns,
          String? where,
          List<Object?>? whereArgs,
          String? groupBy,
          String? having,
          String? orderBy,
          int? limit,
          int? offset}) async =>
      table == 'company'
          ? [
              {'id': 1, 'name': 'Sample company'}
            ]
          : super.query(table,
              distinct: distinct,
              columns: columns,
              where: where,
              whereArgs: whereArgs,
              groupBy: groupBy,
              having: having,
              orderBy: orderBy,
              limit: limit,
              offset: offset);
}

void main() {
  sqfliteFfiInit();
  test(
      'dashboard uses exact posted values, separates month result and stock count',
      () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        singleInstance: false,
        version: 5,
        onCreate: (db, _) async {
          await migrateLedger(db);
          await migrateCashOperations(db);
          await migrateCashReversals(db);
          await migrateStockCounts(db);
        },
      ),
    );
    try {
      final ledger = Ledger(db);
      final p = await db.insert('products', {
        'sku': 'A1',
        'name': 'Sample goods',
        'price': 1500,
      });
      await db.insert('products', {
        'sku': 'B2',
        'name': 'Empty SKU',
        'price': 330,
      });
      final customer = await db.insert('parties', {
        'kind': 'customer',
        'name': 'Sample buyer',
      });
      final now = DateTime.now();
      final capital = await ledger.recordCash(
        operation: CashOperation.ownerContribution,
        amount: 100000,
        memo: 'Capital',
      );
      await db.update(
        'documents',
        {
          'created': DateTime(
            now.year,
            now.month,
            1,
          ).subtract(const Duration(seconds: 1)).toUtc().toIso8601String(),
        },
        where: 'id=?',
        whereArgs: [capital],
      );
      await ledger.trade(
        sale: false,
        credit: false,
        lines: [TradeLine(p, 10, 500)],
      );
      await ledger.trade(
        sale: true,
        credit: true,
        partyId: customer,
        lines: [TradeLine(p, 4, 1500)],
      );
      final a = await loadDashboard(db, now: now);
      expect(a.report.closing.balance('1000'), BigInt.from(95000));
      expect(a.report.closing.balance('1100'), BigInt.from(6000));
      expect(a.report.closing.balance('1200'), BigInt.from(3000));
      expect(a.report.period.operatingResult, BigInt.from(4000));
      expect(a.report.opening.balance('1000'), BigInt.from(100000));
      expect(a.productCount, 2);
      expect(a.outOfStock, 1);
      expect(a.report.closing.debits, a.report.closing.credits);
    } finally {
      await db.close();
    }
  });
  test(
      'record search matches multi-token case-insensitive names, literal SKU and phone and preserves order',
      () {
    final items = <Map<String, Object?>>[
      {'id': 1, 'name': 'Blue Widget', 'sku': 'B_1', 'qty': 0},
      {'id': 2, 'name': 'Red Widget', 'sku': 'B%2', 'qty': 5},
    ];
    expect(
      searchBusinessRows(
        items,
        'widget BLUE',
        inventory: true,
        trade: false,
      ).single['id'],
      1,
    );
    expect(
      searchBusinessRows(
        items,
        '%',
        inventory: true,
        trade: false,
      ).single['id'],
      2,
    );
    expect(
      searchBusinessRows(
        items,
        'widget',
        inventory: true,
        trade: false,
        outOfStock: true,
      ).single['id'],
      1,
    );
    expect(searchBusinessRows(items, '', inventory: true, trade: false), items);
    expect(
      searchBusinessRows(
        [
          {'name': 'Sample', 'phone': '0123456789'},
        ],
        '0123',
        inventory: false,
        trade: false,
      ),
      hasLength(1),
    );
    expect(
      searchBusinessRows(
        [
          {
            'id': 23,
            'party_name': 'Sample buyer',
            'credit': 1,
            'created': '2027-01-01',
          },
        ],
        '#23 buyer Credit',
        inventory: false,
        trade: true,
      ),
      hasLength(1),
    );
    expect(
      searchBusinessRows(items, 'nomatch', inventory: true, trade: false),
      isEmpty,
    );
  });
  testWidgets(
    'overview shows month and cumulative values at 320px and opens inventory',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final closing = AccountTotals()
        ..add('1000', 90000, 0)
        ..add('1100', 300, 0);
      final period = AccountTotals()
        ..add('4000', 0, 2000)
        ..add('5000', 500, 0);
      final snapshot = Future.value(
        DashboardSnapshot(
          ReportSnapshot(
            opening: AccountTotals(),
            period: period,
            closing: closing,
          ),
          4,
          2,
          DateTime(2027, 1, 2),
        ),
      );
      var inventory = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                DashboardOverview(
                  snapshot: snapshot,
                  onRefresh: () {},
                  onInventory: () => inventory = true,
                  onReports: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('RM 900.00'), findsOneWidget);
      expect(find.text('RM 15.00'), findsOneWidget);
      final tile = find.text('4 products · 2 out of stock');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(inventory, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'inventory search and out-of-stock toggle change only displayed rows',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = SearchDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: BusinessPage(db: db, module: 'Inventory'),
        ),
      );
      await tester.pumpAndSettle();
      final search = find.byKey(const Key('record-search'));
      await tester.ensureVisible(search);
      await tester.enterText(search, 'BLUE-1');
      await tester.pumpAndSettle();
      final blue = find.text('Blue Widget');
      await tester.ensureVisible(blue);
      expect(blue, findsOneWidget);
      expect(find.text('Red Widget'), findsNothing);
      await tester.ensureVisible(find.byTooltip('Clear search'));
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      final toggle = find.text('Out of stock only');
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.text('Red Widget'), findsNothing);
      expect(db.records.length, 2);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
      'company home refresh and module return reload without setState errors',
      (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = HomeDatabase();
    await tester.pumpWidget(MaterialApp(home: CompanyHome(db: db)));
    await tester.pumpAndSettle();
    expect(db.refreshes, 1);
    final refresh = find.byTooltip('Refresh overview');
    await tester.ensureVisible(refresh);
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(db.refreshes, 2);
    final inventory = find.widgetWithText(OutlinedButton, 'Inventory');
    await tester.scrollUntilVisible(inventory, -150,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(inventory);
    await tester.pumpAndSettle();
    expect(find.byType(BusinessPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(db.refreshes, 3);
    expect(tester.takeException(), isNull);
  });
}
