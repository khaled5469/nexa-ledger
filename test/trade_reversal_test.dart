import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/manual_journal.dart';
import 'package:nexaledger/custom_accounts.dart';
import 'package:nexaledger/report_data.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> makeTradeDb(
  String path, {
  int version = 13,
  DatabaseFactory? factory,
}) => (factory ?? databaseFactoryFfi).openDatabase(
  path,
  options: OpenDatabaseOptions(
    version: version,
    singleInstance: false,
    onConfigure: (db) => db.execute('PRAGMA foreign_keys=ON'),
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE company(id INTEGER PRIMARY KEY CHECK(id=1),name TEXT NOT NULL)',
      );
      await migrateLedger(db);
      await migrateCashOperations(db);
      await migrateCashReversals(db);
      await migrateStockCounts(db);
      await migrateOpeningBalances(db);
      await migrateSettlementReversals(db);
      if (version >= 8) await migrateTradeReversals(db);
      if (version >= 9) await migrateProductDetails(db);
      if (version >= 10) await migrateProductDates(db);
      if (version >= 11) await migrateProductReferencePrices(db);
      if (version >= 12) await migrateManualJournals(db);
      if (version >= 13) await migrateCustomExpenses(db);
    },
    onUpgrade: (db, old, next) async {
      if (old < 8 && next >= 8) await migrateTradeReversals(db);
      if (old < 9 && next >= 9) await migrateProductDetails(db);
      if (old < 10 && next >= 10) await migrateProductDates(db);
      if (old < 11 && next >= 11) await migrateProductReferencePrices(db);
      if (old < 12 && next >= 12) await migrateManualJournals(db);
      if (old < 13 && next >= 13) await migrateCustomExpenses(db);
    },
  ),
);

void main() {
  sqfliteFfiInit();
  late Database db;
  late Ledger ledger;
  late int p, q, c, s;
  setUp(() async {
    db = await makeTradeDb(inMemoryDatabasePath);
    ledger = Ledger(db);
    p = await db.insert('products', {
      'sku': 'P',
      'name': 'Sample P',
      'price': 300,
    });
    q = await db.insert('products', {
      'sku': 'Q',
      'name': 'Sample Q',
      'price': 500,
    });
    c = await db.insert('parties', {
      'kind': 'customer',
      'name': 'Sample customer',
    });
    s = await db.insert('parties', {
      'kind': 'supplier',
      'name': 'Sample supplier',
    });
    await ledger.postOpening(
      OpeningPlan([
        OpeningEntry(OpeningKind.inventory, 1001, entityId: p, qty: 3),
        OpeningEntry(OpeningKind.inventory, 0, entityId: q, qty: 2),
      ], 'Initial stock'),
    );
  });
  tearDown(() async {
    await db.close();
  });
  Future<Map<String, Object?>> stock(int id) async =>
      (await db.query('products', where: 'id=?', whereArgs: [id])).single;
  Future<BigInt> balance(int party, bool customer) async =>
      (await ledger.statement(party)).fold<BigInt>(
        BigInt.zero,
        (BigInt a, r) => a + partyBalanceChange(r, customer),
      );
  Future<int> reverse(int id, bool sale, bool credit, int? party, int amount) =>
      ledger.reverseTrade(
        originalId: id,
        sale: sale,
        credit: credit,
        partyId: party,
        expectedAmount: amount,
        reason: 'Correct erroneous posting',
      );

  test('cash sale restores exact non-divisible original costs across repeated lines and zero-cost products', () async {
    final beforeP = await stock(p), beforeQ = await stock(q);
    final sale = await ledger.trade(
      sale: true,
      credit: false,
      lines: [TradeLine(p, 1, 300), TradeLine(p, 1, 300), TradeLine(q, 1, 500)],
    );
    final lines = await db.query(
      'document_lines',
      where: 'document_id=?',
      whereArgs: [sale],
    );
    expect(lines.map((r) => r['cost']), [333, 334, 0]);
    expect((await stock(p))['stock_value'], 334);
    final date = DateTime(2026, 12, 25);
    await db.update(
      'documents',
      {'created': date.toUtc().toIso8601String()},
      where: 'id=?',
      whereArgs: [sale],
    );
    final previous = await loadReport(db, ReportRange(date, date));
    final reversal = await reverse(sale, true, false, null, 1100);
    expect(await stock(p), beforeP);
    expect(await stock(q), beforeQ);
    expect(
      await db.query(
        'document_lines',
        where: 'document_id=?',
        whereArgs: [sale],
      ),
      lines,
    );
    expect(
      await db.query(
        'document_lines',
        where: 'document_id=?',
        whereArgs: [reversal],
      ),
      isEmpty,
    );
    expect((await db.query('trade_reversals')).single, {
      'id': reversal,
      'original_id': sale,
    });
    final report = await loadReport(db, null);
    expect(report.closing.balance('4000'), BigInt.zero);
    expect(report.closing.balance('5000'), BigInt.zero);
    expect(report.closing.balance('1200'), BigInt.from(1001));
    expect(report.closing.debits, report.closing.credits);
    expect(
      (await loadReport(db, ReportRange(date, date))).period.operatingResult,
      previous.period.operatingResult,
    );
    await expectLater(reverse(sale, true, false, null, 1100), throwsStateError);
    await expectLater(
      reverse(reversal, true, false, null, 1100),
      throwsStateError,
    );
  });
  test('credit sale and credit purchase restore outstanding; cash purchase reversal restores stock', () async {
    final sale = await ledger.trade(
      sale: true,
      credit: true,
      partyId: c,
      lines: [TradeLine(p, 1, 500)],
    );
    expect(await balance(c, true), BigInt.from(500));
    await reverse(sale, true, true, c, 500);
    expect(await balance(c, true), BigInt.zero);
    expect((await ledger.statement(c)).last['kind'], 'sale_reversal');
    final prior = await stock(q);
    final purchase = await ledger.trade(
      sale: false,
      credit: true,
      partyId: s,
      lines: [TradeLine(q, 2, 99), TradeLine(q, 1, 102)],
    );
    expect(await balance(s, false), BigInt.from(300));
    await reverse(purchase, false, true, s, 300);
    expect(await stock(q), prior);
    expect(await balance(s, false), BigInt.zero);
    final cash = await ledger.trade(
      sale: false,
      credit: false,
      lines: [TradeLine(q, 2, 77)],
    );
    await reverse(cash, false, false, null, 154);
    expect(await stock(q), prior);
    final docs = await ledger.tradeDocuments(false);
    expect(docs.length, 4);
    expect(docs.first['reverses_id'], cash);
    expect(docs[1]['reversed_by'], docs.first['id']);
  });
  test('rejects stale amount, party and credit, insufficient outstanding, later trade and stock count, including reversed later trade', () async {
    final purchase = await ledger.trade(
      sale: false,
      credit: true,
      partyId: s,
      lines: [TradeLine(p, 2, 100)],
    );
    await expectLater(reverse(purchase, false, true, s, 199), throwsStateError);
    await expectLater(reverse(purchase, false, true, c, 200), throwsStateError);
    await expectLater(
      reverse(purchase, false, false, s, 200),
      throwsStateError,
    );
    await ledger.settle(partyId: s, amount: 100);
    await expectLater(reverse(purchase, false, true, s, 200), throwsStateError);
    final later = await ledger.trade(
      sale: true,
      credit: false,
      lines: [TradeLine(p, 1, 300)],
    );
    await reverse(later, true, false, null, 300);
    await ledger.reverseSettlement(
      partyId: s,
      originalId: purchase + 1,
      expectedAmount: 100,
      reason: 'Correct settlement',
    );
    await expectLater(reverse(purchase, false, true, s, 200), throwsStateError);
    final cash = await ledger.trade(
      sale: false,
      credit: false,
      lines: [TradeLine(q, 1, 100)],
    );
    await ledger.recordStockCount(
      productId: q,
      expectedQty: 3,
      expectedValue: 100,
      countedQty: 2,
      addedUnitCost: 0,
      reason: 'Count',
    );
    await expectLater(reverse(cash, false, false, null, 100), throwsStateError);
    expect((await db.query('trade_reversals')).length, 1);
  });
  test('rolls back reversal document and journal if stock update fails', () async {
    final sale = await ledger.trade(
      sale: true,
      credit: false,
      lines: [TradeLine(p, 1, 500), TradeLine(q, 1, 250)],
    );
    final before = await db.query('products'),
        docs = await db.query('documents'),
        journal = await db.query('journal');
    await db.execute(
      "CREATE TRIGGER reject_stock BEFORE UPDATE ON products WHEN NEW.id=$q BEGIN SELECT RAISE(ABORT,'sample failure'); END",
    );
    await expectLater(
      reverse(sale, true, false, null, 750),
      throwsA(isA<DatabaseException>()),
    );
    expect(await db.query('products'), before);
    expect(await db.query('documents'), docs);
    expect(await db.query('journal'), journal);
    expect(await db.query('trade_reversals'), isEmpty);
  });
  test(
    'rejects imbalanced or split original journal even when net unchanged',
    () async {
      final sale = await ledger.trade(
        sale: true,
        credit: false,
        lines: [TradeLine(p, 1, 500)],
      );
      await db.insert('journal', {
        'document_id': sale,
        'account': '1000',
        'debit': 1,
        'credit': 0,
      });
      await db.insert('journal', {
        'document_id': sale,
        'account': '1000',
        'debit': 0,
        'credit': 1,
      });
      await expectLater(
        reverse(sale, true, false, null, 500),
        throwsStateError,
      );
      expect(await db.query('trade_reversals'), isEmpty);
    },
  );
  test('v7 migration, v9 backup restore, and tampered link/journal/replayed latest-touch rejection', () async {
    final dir = await Directory.systemTemp.createTemp('trade-reversal-');
    final path = '${dir.path}/old.db';
    final old = await makeTradeDb(path, version: 7);
    final product = await old.insert('products', {
      'sku': 'P',
      'name': 'Sample',
      'price': 200,
    });
    final purchase = await Ledger(old)
        .trade(sale: false, credit: false, lines: [TradeLine(product, 5, 99)]);
    final oldDocs = await old.query('documents');
    await old.close();
    final source = await makeTradeDb(path);
    try {
      expect(await source.query('documents'), oldDocs);
      final l = Ledger(source);
      final rev = await l.reverseTrade(
        originalId: purchase,
        sale: false,
        credit: false,
        partyId: null,
        expectedAmount: 495,
        reason: 'Correct purchase',
      );
      await l.trade(
        sale: false,
        credit: false,
        lines: [TradeLine(product, 3, 99), TradeLine(product, 1, 100)],
      );
      final customer = await source.insert('parties', {
        'kind': 'customer',
        'name': 'Sample buyer',
      });
      final sale = await l.trade(
        sale: true,
        credit: true,
        partyId: customer,
        lines: [TradeLine(product, 1, 300), TradeLine(product, 1, 300)],
      );
      await l.reverseTrade(
        originalId: sale,
        sale: true,
        credit: true,
        partyId: customer,
        expectedAmount: 600,
        reason: 'Correct sale',
      );
      expect((await source.query('products')).single['stock_value'], 397);
      final snapshot = await RestoreSnapshot.read(
        path,
        factory: databaseFactoryFfi,
      );
      final live = await makeTradeDb('${dir.path}/live.db');
      try {
        await snapshot.replace(live);
        expect(
          await live.query('trade_reversals'),
          await source.query('trade_reversals'),
        );
        expect(await live.query('products'), await source.query('products'));
        expect(await live.query('journal'), await source.query('journal'));
      } finally {
        await live.close();
      }
      await source.delete('trade_reversals', where: 'id=?', whereArgs: [rev]);
      await expectLater(
        RestoreSnapshot.read(path, factory: databaseFactoryFfi),
        throwsFormatException,
      );
      await source.insert('trade_reversals', {
        'id': rev,
        'original_id': purchase,
      });
      await source.insert('journal', {
        'document_id': rev,
        'account': '1000',
        'debit': 1,
        'credit': 0,
      });
      await source.insert('journal', {
        'document_id': rev,
        'account': '1000',
        'debit': 0,
        'credit': 1,
      });
      await expectLater(
        RestoreSnapshot.read(path, factory: databaseFactoryFfi),
        throwsFormatException,
      );
    } finally {
      await source.close();
      await dir.delete(recursive: true);
    }
  });
  test('backup rejects a fabricated reversal after subsequent stock activity despite balanced amounts', () async {
    final dir = await Directory.systemTemp.createTemp('trade-latest-');
    final path = '${dir.path}/test.db', source = await makeTradeDb(path);
    try {
      final product = await source.insert('products', {
        'sku': 'P',
        'name': 'Sample',
        'price': 200,
      });
      final l = Ledger(source);
      final purchase = await l.trade(
        sale: false,
        credit: false,
        lines: [TradeLine(product, 5, 100)],
      );
      await l.trade(
        sale: true,
        credit: false,
        lines: [TradeLine(product, 1, 200)],
      );
      // Later purchase supplies enough stock to make a fabricated correction
      // balance numerically, but cannot undo the intervening COGS history.
      await l.trade(
        sale: false,
        credit: false,
        lines: [TradeLine(product, 5, 100)],
      );
      final rev = await source.insert('documents', {
        'kind': 'purchase_reversal',
        'created': DateTime.now().toUtc().toIso8601String(),
        'total': 500,
        'credit': 0,
        'memo': 'Fabricated correction',
      });
      await source.insert('trade_reversals', {
        'id': rev,
        'original_id': purchase,
      });
      await source.insert('journal', {
        'document_id': rev,
        'account': '1000',
        'debit': 500,
        'credit': 0,
      });
      await source.insert('journal', {
        'document_id': rev,
        'account': '1200',
        'debit': 0,
        'credit': 500,
      });
      await source.update(
        'products',
        {'qty': 4, 'stock_value': 400},
        where: 'id=?',
        whereArgs: [product],
      );
      await expectLater(
        RestoreSnapshot.read(path, factory: databaseFactoryFfi),
        throwsFormatException,
      );
    } finally {
      await source.close();
      await dir.delete(recursive: true);
    }
  });
}
