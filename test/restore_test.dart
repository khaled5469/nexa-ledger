import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexaledger/ledger.dart';
import 'package:nexaledger/restore.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
void main(){
 sqfliteFfiInit();
 late Directory dir;
 setUp(() async {dir=await Directory.systemTemp.createTemp('nexa-restore-test-');});
 tearDown(() async {await dir.delete(recursive:true);});
 Future<Database> make(String path,int version) => databaseFactoryFfi.openDatabase(path,options:OpenDatabaseOptions(version:version,singleInstance:false,onConfigure:(db)=>db.execute('PRAGMA foreign_keys=ON'),onCreate:(db,_)async{
  await db.execute('CREATE TABLE company (id INTEGER PRIMARY KEY CHECK(id=1), name TEXT NOT NULL)');
  await migrateLedger(db);if(version>=3)await migrateCashOperations(db);if(version>=4)await migrateCashReversals(db);if(version>=5)await migrateStockCounts(db);if(version>=6)await migrateOpeningBalances(db);if(version>=7)await migrateSettlementReversals(db);if(version>=8)await migrateTradeReversals(db);
 }));
 Future<String> oldFixture({bool corrupt=false}) async {
  final path='${dir.path}/old.db',source=await make(path,2);
  try{
   await source.execute('CREATE TABLE android_metadata(locale TEXT)');
   await source.insert('android_metadata',{'locale':'en_MY'});
   await source.insert('company',{'id':1,'name':'Fixture Old'});
   final product=await source.insert('products',{'sku':'S','name':'Sample','price':300});
   final party=await source.insert('parties',{'kind':'supplier','name':'Demo supplier'});
   await Ledger(source).trade(sale:false,credit:true,partyId:party,lines:[TradeLine(product,10,100)]);
   await Ledger(source).trade(sale:true,credit:false,lines:[TradeLine(product,3,300)]);
   await Ledger(source).settle(partyId:party,amount:500);
   if(corrupt)await source.update('journal',{'debit':42},where:'id=?',whereArgs:[1]);
  }finally{await source.close();}
  return path;
 }
 test('v2 backup restored atomically into v8 preserving ids, stock and journal; subsequent cash post works',()async{
  final path=await oldFixture();
  final data=await RestoreSnapshot.read(path,factory:databaseFactoryFfi);
  expect(data.company,'Fixture Old');expect(data.documents,3);expect(data.products,1);
  final live=await make('${dir.path}/live.db',8);
  try{
   await live.insert('company',{'id':1,'name':'Before'});
   await Ledger(live).recordCash(operation:CashOperation.ownerContribution,amount:123,memo:'Existing data');
   await data.replace(live);
   expect((await live.query('company')).single['name'],'Fixture Old');
   expect((await live.query('products')).single['qty'],7);
   expect((await live.query('products')).single['stock_value'],700);
   expect((await live.query('documents')).length,3);
   expect((await live.query('documents')).first['memo'],'');
   expect((await live.rawQuery('PRAGMA foreign_key_check')),isEmpty);
   await Ledger(live).recordCash(operation:CashOperation.expense,amount:100,memo:'New expense');
   expect((await live.query('documents')).length,4);
  } finally {await live.close();}
 });
 test('v3 cash operations and descriptions survive backup restore',()async{
  final path='${dir.path}/v3.db',source=await make(path,3);
  try{
   await source.insert('company',{'id':1,'name':'Fixture New'});
   final ledger=Ledger(source);
   await ledger.recordCash(operation:CashOperation.ownerContribution,amount:10000,memo:'Capital');
   await ledger.recordCash(operation:CashOperation.expense,amount:2500,memo:'Utilities');
   await ledger.recordCash(operation:CashOperation.ownerWithdrawal,amount:500,memo:'Drawing');
  }finally{await source.close();}
  final data=await RestoreSnapshot.read(path,factory:databaseFactoryFfi),live=await make('${dir.path}/new-live.db',8);
  try{
   await data.replace(live);
   final rows=await Ledger(live).cashOperations();
   expect(rows.map((r)=>r['memo']),['Drawing','Utilities','Capital']);
   final balances=await Ledger(live).balances();expect(balances.firstWhere((r)=>r['account']=='1000')['debit'],10000);
  }finally{await live.close();}
 });
 test('v4 correction audit trail and opposite postings survive restore; invalid link rejected',()async{
  final path='${dir.path}/v4.db',source=await make(path,4);
  try{
   await source.insert('company',{'id':1,'name':'Fixture Corrections'});
   final ledger=Ledger(source);
   final original=await ledger.recordCash(operation:CashOperation.expense,amount:1234,memo:'Wrong expense');
   await ledger.reverseCash(originalId:original,reason:'Correct amount');
   final snapshot=await RestoreSnapshot.read(path,factory:databaseFactoryFfi);
   final live=await make('${dir.path}/restored-v4.db',8);
   try{
     await snapshot.replace(live);
     expect((await live.query('cash_reversals')).length,1);
     final rows=await Ledger(live).cashOperations();
     expect(rows.first['memo'],'Correct amount');
     expect(rows.first['reverses_id'],original);
     expect((await Ledger(live).balances()).every((r)=>r['debit']==r['credit']),isTrue);
     await expectLater(Ledger(live).reverseCash(originalId:original,reason:'Duplicate'),throwsStateError);
   }finally{await live.close();}
   await source.delete('cash_reversals');
   await expectLater(RestoreSnapshot.read(path,factory:databaseFactoryFfi),throwsFormatException);
  }finally{await source.close();}
 });
 test('reject inconsistent journal before changing live data',()async{
  final path=await oldFixture(corrupt:true);
  await expectLater(RestoreSnapshot.read(path,factory:databaseFactoryFfi),throwsFormatException);
 });
 test('transaction insertion failure leaves existing company and its records intact',()async{
  final data=await RestoreSnapshot.read(await oldFixture(),factory:databaseFactoryFfi);
  final live=await make('${dir.path}/live.db',8);
  try{
   await live.insert('company',{'id':1,'name':'Before'});
   await Ledger(live).recordCash(operation:CashOperation.ownerContribution,amount:123,memo:'Existing data');
   await live.execute("CREATE TRIGGER reject_restore BEFORE INSERT ON products BEGIN SELECT RAISE(ABORT,'synthetic failure'); END");
   await expectLater(data.replace(live),throwsA(isA<DatabaseException>()));
   expect((await live.query('company')).single['name'],'Before');
   expect((await live.query('documents')).single['memo'],'Existing data');
   expect((await live.query('products')),isEmpty);
  } finally {await live.close();}
 });
}
