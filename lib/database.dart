import 'package:sqflite/sqflite.dart';

import 'ledger.dart';
import 'manual_journal.dart';
import 'custom_accounts.dart';

/// The real company and isolated demo use exactly the same current schema.
Future<Database> openNexaDatabase(
  String path, {
  DatabaseFactory? factory,
  bool singleInstance = true,
}) {
  return (factory ?? databaseFactory).openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 13,
      singleInstance: singleInstance,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
      onUpgrade: (db, old, next) async {
        if (old < 2) await migrateLedger(db);
        if (old < 3) await migrateCashOperations(db);
        if (old < 4) await migrateCashReversals(db);
        if (old < 5) await migrateStockCounts(db);
        if (old < 6) await migrateOpeningBalances(db);
        if (old < 7) await migrateSettlementReversals(db);
        if (old < 8) await migrateTradeReversals(db);
        if (old < 9) await migrateProductDetails(db);
        if (old < 10) await migrateProductDates(db);
        if (old < 11) await migrateProductReferencePrices(db);
        if (old < 12) await migrateManualJournals(db);
        if (old < 13) await migrateCustomExpenses(db);
      },
      onCreate: (db, version) async {
        await db.execute(
          'CREATE TABLE company (id INTEGER PRIMARY KEY CHECK(id=1), name TEXT NOT NULL)',
        );
        await migrateLedger(db);
        await migrateCashOperations(db);
        await migrateCashReversals(db);
        await migrateStockCounts(db);
        await migrateOpeningBalances(db);
        await migrateSettlementReversals(db);
        await migrateTradeReversals(db);
        await migrateProductDetails(db);
        await migrateProductDates(db);
        await migrateProductReferencePrices(db);
        await migrateManualJournals(db);
        await migrateCustomExpenses(db);
      },
    ),
  );
}
