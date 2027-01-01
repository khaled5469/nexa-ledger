import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
void main() {
  late Database db;
  late Ledger ledger;
  sqfliteFfiInit();
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance:false, version:8,
        onConfigure:(db) => db.execute('PRAGMA foreign_keys=ON'),
        onCreate: (db, version) async {await migrateLedger(db);await migrateCashOperations(db);await migrateCashReversals(db);await migrateStockCounts(db);await migrateOpeningBalances(db);await migrateSettlementReversals(db);await migrateTradeReversals(db);}));
    ledger = Ledger(db);
  });
  tearDown(() async {await db.close();});
  Future<Map<String,int>> net() async => {for(final r in await ledger.balances()) r['account'] as String:(r['debit'] as int)-(r['credit'] as int)};
  Future<int> count(String table) async => (await db.rawQuery('SELECT COUNT(*) AS n FROM $table')).single['n'] as int;
  test('capital, purchase, credit sale, receipt, expense and drawing balance atomically', () async {
    final product=await db.insert('products',{'sku':'SAMPLE','name':'Sample product','price':1500});
    final customer=await db.insert('parties',{'kind':'customer','name':'Sample customer'});
    await ledger.recordCash(operation:CashOperation.ownerContribution,amount:100000,memo:'Sample startup capital');
    await ledger.trade(sale:false,credit:false,lines:[TradeLine(product,10,500)]);
    await ledger.trade(sale:true,credit:true,partyId:customer,lines:[TradeLine(product,4,1500)]);
    await ledger.settle(partyId:customer,amount:2000);
    await ledger.recordCash(operation:CashOperation.expense,amount:1200,memo:'Sample utilities');
    await ledger.recordCash(operation:CashOperation.ownerWithdrawal,amount:800,memo:'Sample drawing');
    final balances=await net();
    expect(balances,{'1000':95000,'1100':4000,'1200':3000,'3000':-100000,'3100':800,'4000':-6000,'5000':2000,'6000':1200});
    expect(balances.values.fold<int>(0,(a,b)=>a+b),0);
    final stock=(await db.query('products')).single;expect(stock['qty'],6);expect(stock['stock_value'],3000);
    final journal=await db.rawQuery('SELECT document_id,SUM(debit)-SUM(credit) AS net FROM journal GROUP BY document_id');
    expect(journal.length,6);expect(journal.every((r)=>r['net']==0),true);
    expect((await ledger.cashOperations()).map((r)=>r['kind']),['drawing','expense','capital']);
    expect((await ledger.statement(customer)).map((r)=>r['kind']),['sale','receipt']);
    final before=await count('documents');await expectLater(ledger.settle(partyId:customer,amount:4001),throwsStateError);expect(await count('documents'),before);
  });
  test('reject invalid movements and rollback duplicate-line oversale', () async {
    final product=await db.insert('products',{'sku':'SAMPLE','name':'Sample product','price':1500});
    await ledger.trade(sale:false,credit:false,lines:[TradeLine(product,3,500)]);
    final before=await net();
    await expectLater(ledger.trade(sale:true,credit:false,lines:[TradeLine(product,2,1500),TradeLine(product,2,1500)]),throwsStateError);
    await expectLater(ledger.recordCash(operation:CashOperation.expense,amount:0,memo:'Invalid'),throwsArgumentError);
    await expectLater(ledger.recordCash(operation:CashOperation.expense,amount:100,memo:'   '),throwsArgumentError);
    expect(await net(),before);expect(await count('documents'),1);
    expect((await db.query('products')).single['qty'],3);expect((await db.query('products')).single['stock_value'],1500);
  });
  test('additive migration preserves existing v2 trade records', () async {
    final old=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,options:OpenDatabaseOptions(singleInstance:false,version:2,onCreate:(db,_)=>migrateLedger(db)));
    try {
      final product=await old.insert('products',{'sku':'OLD','name':'Existing item','price':100});
      await Ledger(old).trade(sale:false,credit:false,lines:[TradeLine(product,2,50)]);
      await old.transaction((tx)=>migrateCashOperations(tx));
      expect((await old.query('documents')).single['memo'],'');expect((await old.query('products')).single['stock_value'],100);
      await Ledger(old).recordCash(operation:CashOperation.ownerContribution,amount:200,memo:'Migration fixture');
      expect((await old.query('documents')).length,2);
    } finally {await old.close();}
  });
  test('cash reversal retains original and rejects duplicates and non-cash targets', () async {
    final id=await ledger.recordCash(operation:CashOperation.ownerContribution,amount:50000,memo:'Capital');
    final expense=await ledger.recordCash(operation:CashOperation.expense,amount:2500,memo:'Wrong amount');
    final original=(await db.query('documents',where:'id=?',whereArgs:[expense])).single;
    final reversed=await ledger.reverseCash(originalId:expense,reason:'Correcting mistaken amount');
    expect(await net(),{'1000':50000,'3000':-50000,'6000':0});
    expect((await db.query('documents',where:'id=?',whereArgs:[expense])).single,original);
    expect((await db.query('cash_reversals')).single,{'id':reversed,'original_id':expense});
    final before=await count('documents');
    await expectLater(ledger.reverseCash(originalId:expense,reason:'Duplicate'),throwsStateError);
    await expectLater(ledger.reverseCash(originalId:reversed,reason:'Reversal of reversal'),throwsStateError);
    await expectLater(ledger.reverseCash(originalId:id,reason:' '),throwsArgumentError);
    expect(await count('documents'),before);
    final rows=await ledger.cashOperations();
    expect(rows.first['reverses_id'],expense);expect(rows[1]['reversed_by'],reversed);
    expect((await db.rawQuery('PRAGMA foreign_key_check')),isEmpty);
  });
  test('additive v4 migration preserves v3 cash records and enables corrections', () async {
    final old=await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,options:OpenDatabaseOptions(singleInstance:false,version:3,onCreate:(db,_)async{await migrateLedger(db);await migrateCashOperations(db);}));
    try{
      final id=await Ledger(old).recordCash(operation:CashOperation.expense,amount:999,memo:'Legacy cash movement');
      final before=(await old.query('documents')).single;
      await old.transaction((tx)=>migrateCashReversals(tx));
      expect((await old.query('documents')).single,before);
      await Ledger(old).reverseCash(originalId:id,reason:'Correct old record');
      expect((await Ledger(old).balances()).every((r)=>r['debit']==r['credit']),isTrue);
    }finally{await old.close();}
  });
  test('large integer sen formatted without floating point rounding', () {
    expect(money(9000000000000001),'RM 90000000000000.01');expect(money(-1),'RM -0.01');
  });
}
