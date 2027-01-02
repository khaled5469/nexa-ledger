import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/catalog.dart';
import 'package:nexaledger/company_reset.dart';
import 'package:nexaledger/database.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/manual_journal.dart';
import 'package:nexaledger/custom_accounts.dart';
import 'package:nexaledger/master_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final resetFactory = databaseFactoryFfiNoIsolate;

Future<Database> resetFixture(Directory dir) async {
  final db = await openNexaDatabase(
    '${dir.path}/company.db',
    factory: resetFactory,
    singleInstance: false,
  );
  final master = MasterData(db), ledger = Ledger(db);
  await master.createCompany('Synthetic reset fixture');
  final product = await ProductCatalog(db).add(
    'Sample pot',
    'POT',
    '5.00',
    const ProductDetails(barcode: '000123', unit: 'pcs', buyingPrice: 200),
  );
  final customer = await master.addParty('customer', 'Fixture customer', '');
  final supplier = await master.addParty('supplier', 'Fixture supplier', '');
  await ledger.postOpening(
    OpeningPlan([
      const OpeningEntry(OpeningKind.cash, 20000),
      OpeningEntry(OpeningKind.inventory, 1000, entityId: product, qty: 5),
      OpeningEntry(OpeningKind.receivable, 5000, entityId: customer),
      OpeningEntry(OpeningKind.payable, 3000, entityId: supplier),
    ], 'Fixture opening balances'),
  );
  final sale = await ledger.trade(
    sale: true,
    credit: false,
    lines: [TradeLine(product, 1, 500)],
  );
  await ledger.reverseTrade(
    originalId: sale,
    sale: true,
    credit: false,
    partyId: null,
    expectedAmount: 500,
    reason: 'Fixture sale correction',
  );
  final expense = await ledger.recordCash(
    operation: CashOperation.expense,
    amount: 100,
    memo: 'Fixture expense',
  );
  await ledger.reverseCash(
    originalId: expense,
    reason: 'Fixture expense correction',
  );
  final receipt = await ledger.settle(partyId: customer, amount: 1000);
  await ledger.reverseSettlement(
    partyId: customer,
    originalId: receipt,
    expectedAmount: 1000,
    reason: 'Fixture receipt correction',
  );
  await ledger.recordStockCount(
    productId: product,
    expectedQty: 5,
    expectedValue: 1000,
    countedQty: 4,
    addedUnitCost: 0,
    reason: 'Fixture count adjustment',
  );
  await CustomExpenseChart(db).create(code: 6001, name: 'Fixture rent');
  const lines = [
    ManualJournalLine('6001', 100, 0),
    ManualJournalLine('1000', 0, 100),
  ];
  final review = await ManualJournalReview.prepare(
    db,
    date: DateTime.now(),
    memo: 'Fixture manual journal',
    lines: lines,
  );
  final journal = await review.post();
  final reverse = await ManualJournalReview.prepareReversal(
    db,
    originalId: journal,
    reason: 'Fixture reversal',
    expectedDate: review.date,
    expectedMemo: review.memo,
    expectedLines: lines,
  );
  await reverse.post();
  return db;
}

Future<Map<String, List<Map<String, Object?>>>> companyRows(
  Database db,
) async => {
  for (final name in RestoreSnapshot.columns.keys)
    name: await db.query(name, orderBy: 'id'),
};

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Database db;
  late Map<String, List<Map<String, Object?>>> before;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nexa-reset-fixture-');
    db = await resetFixture(dir);
    before = await companyRows(db);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  test('verified fresh backup and typed authorization atomically clear full v13; backup restores exact records', () async {
    expect(before.values.every((rows) => rows.isNotEmpty), isTrue);
    final lock = await File('${dir.path}/nexaledger-app-lock.json')
        .writeAsString('fixture lock bytes');
    final theme = await File('${dir.path}/nexaledger-theme.txt')
        .writeAsString('dark');
    final older = await createVerifiedCompanyBackup(db, factory: resetFactory);
    final plan = await CompanyResetPlan.prepare(db, factory: resetFactory);
    expect(plan.company, 'Synthetic reset fixture');
    expect(plan.backup.file.path, isNot(older.file.path));
    await expectLater(plan.reset('reset'), throwsArgumentError);
    expect(await companyRows(db), before);
    await plan.reset('RESET');
    expect(
      (await companyRows(db)).values.every((rows) => rows.isEmpty),
      isTrue,
    );
    expect(await db.getVersion(), 13);
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
    expect(await older.file.exists(), isTrue);
    expect(await plan.backup.file.exists(), isTrue);
    expect(await lock.readAsString(), 'fixture lock bytes');
    expect(await theme.readAsString(), 'dark');
    await expectLater(plan.reset('RESET'), throwsStateError);
    final restored = await RestoreSnapshot.read(
      plan.backup.file.path,
      factory: resetFactory,
    );
    await restored.replace(db);
    expect(await companyRows(db), before);
  });

  test('changed live data with unchanged row counts blocks reset', () async {
    final plan = await CompanyResetPlan.prepare(db, factory: resetFactory);
    await db.update('product_reference_prices', {'buying_price': 201});
    final changed = await companyRows(db);
    await expectLater(plan.reset('RESET'), throwsStateError);
    expect(await companyRows(db), changed);
    expect(await plan.backup.file.exists(), isTrue);
  });

  test('missing or corrupt fresh recovery file blocks deletion', () async {
    final plan = await CompanyResetPlan.prepare(db, factory: resetFactory);
    await plan.backup.file.writeAsString('damaged synthetic backup');
    await expectLater(plan.reset('RESET'), throwsA(anything));
    expect(await companyRows(db), before);
    final next = await CompanyResetPlan.prepare(db, factory: resetFactory);
    await next.backup.file.delete();
    await expectLater(next.reset('RESET'), throwsA(anything));
    expect(await companyRows(db), before);
  });

  test('failed fresh backup does not alter existing company', () async {
    await File('${dir.path}/backups')
        .writeAsString('fixture prevents directory creation');
    await expectLater(
      CompanyResetPlan.prepare(db, factory: resetFactory),
      throwsA(anything),
    );
    expect(await companyRows(db), before);
  });

  test('mid-deletion SQLite failure rolls back every earlier delete', () async {
    final plan = await CompanyResetPlan.prepare(db, factory: resetFactory);
    // A TEMP trigger is a test-only live fault, absent from the verified
    // main-file snapshot. Journal deletion follows several populated child
    // tables, so the exception must roll back already attempted deletes.
    await db.execute(
      "CREATE TEMP TRIGGER stop_reset BEFORE DELETE ON main.journal BEGIN SELECT RAISE(ABORT,'fixture failure mid-reset'); END",
    );
    await expectLater(
      plan.reset('RESET'),
      throwsA(
        predicate((e) => e.toString().contains('fixture failure mid-reset')),
      ),
    );
    expect(await companyRows(db), before);
    expect(await plan.backup.file.exists(), isTrue);
    await db.execute('DROP TRIGGER stop_reset');
  });

  test(
    'in-memory workspace is never eligible for real-company reset',
    () async {
      final temporary = await openNexaDatabase(
        inMemoryDatabasePath,
        factory: resetFactory,
        singleInstance: false,
      );
      try {
        await MasterData(temporary).createCompany('Temporary fixture');
        expect(canResetCompany(temporary), isFalse);
        await expectLater(
          CompanyResetPlan.prepare(temporary, factory: resetFactory),
          throwsStateError,
        );
        expect(
          (await temporary.query('company')).single['name'],
          'Temporary fixture',
        );
      } finally {
        await temporary.close();
      }
    },
  );
}
