import 'dart:io';
import 'package:sqflite/sqflite.dart';
import 'ledger.dart';
import 'manual_journal.dart';
import 'custom_accounts.dart';

/// Reads only the known, versioned tables from a private SQLite backup.
/// Nothing is executed from the backup's schema or written to the live DB
/// until the complete snapshot is validated and explicitly selected.
class RestoreSnapshot {
  RestoreSnapshot._(this.tables,this.version);
  final int version;
  final Map<String,List<Map<String,Object?>>> tables;
  String get company => tables['company']!.isEmpty ? 'No company' : tables['company']!.single['name'] as String;
  int get products => tables['products']!.length;
  int get documents => tables['documents']!.length;
  int get parties => tables['parties']!.length;
  static const maxBytes = 50 * 1024 * 1024;
  static const columns = <String,List<String>>{
    'company':['id','name'],
    'parties':['id','kind','name','phone'],
    'products':['id','sku','name','price','qty','stock_value'],
    'product_details':['id','category','brand','barcode','unit','description','reorder_level'],
    'product_dates':['id','created_at','updated_at'],
    'product_reference_prices':['id','buying_price'],
    'custom_expense_accounts':customExpenseColumns,
    'documents':['id','kind','party_id','created','total','credit','memo'],
    'document_lines':['id','document_id','product_id','qty','unit_price','cost'],
    'journal':['id','document_id','account','debit','credit'],
    'cash_reversals':['id','original_id'],
    'stock_counts':['id','product_id','before_qty','after_qty','before_value','after_value','added_unit_cost'],
    'opening_stock':['id','product_id','qty','value'],
    'settlement_reversals':['id','original_id'],
    'trade_reversals':['id','original_id'],
    'manual_journal_reversals':['id','original_id'],
  };
  static const limits = {'company':1,'parties':20000,'products':20000,'product_details':20000,'product_dates':20000,'product_reference_prices':20000,'documents':100000,'document_lines':300000,'journal':400000,'cash_reversals':100000,'stock_counts':100000,'opening_stock':1000,'settlement_reversals':100000,'trade_reversals':100000,'manual_journal_reversals':100000,'custom_expense_accounts':99};

  static Future<RestoreSnapshot> read(String path,{DatabaseFactory? factory}) async {
    final size=await File(path).length();
    if(size<100||size>maxBytes)throw const FormatException('Backup file size is not supported.');
    final db=await (factory??databaseFactory).openDatabase(path,options:OpenDatabaseOptions(readOnly:true,singleInstance:false));
    try {
      final version=await db.getVersion();
      if(version!=2&&version!=3&&version!=4&&version!=5&&version!=6&&version!=7&&version!=8&&version!=9&&version!=10&&version!=11&&version!=12&&version!=13)throw const FormatException('Only NexaLedger v2–v13 database backups are supported.');
      final schemas=await db.rawQuery("SELECT name,type FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'");
      final tableNames=schemas.where((r)=>r['type']=='table'&&r['name']!='android_metadata').map((r)=>r['name']).toSet();
      final expectedTables=columns.keys.where((name)=>(version>=4||name!='cash_reversals')&&(version>=5||name!='stock_counts')&&(version>=6||name!='opening_stock')&&(version>=7||name!='settlement_reversals')&&(version>=8||name!='trade_reversals')&&(version>=9||name!='product_details')&&(version>=10||name!='product_dates')&&(version>=11||name!='product_reference_prices')&&(version>=12||name!='manual_journal_reversals')&&(version>=13||name!='custom_expense_accounts')).toSet();
      if(tableNames.length!=expectedTables.length||!tableNames.containsAll(expectedTables)||schemas.any((r)=>r['type']=='trigger'||r['type']=='view'))throw const FormatException('Backup contains an unsupported database schema.');
      final integrity=await db.rawQuery('PRAGMA integrity_check');
      if(integrity.length!=1||integrity.single.values.single!='ok'||(await db.rawQuery('PRAGMA foreign_key_check')).isNotEmpty)throw const FormatException('Backup integrity check failed.');
      final data=<String,List<Map<String,Object?>>>{};
      for(final entry in columns.entries){
        if((entry.key=='cash_reversals'&&version<4)||(entry.key=='stock_counts'&&version<5)||(entry.key=='opening_stock'&&version<6)||(entry.key=='settlement_reversals'&&version<7)||(entry.key=='trade_reversals'&&version<8)||(entry.key=='product_details'&&version<9)||(entry.key=='product_dates'&&version<10)||(entry.key=='product_reference_prices'&&version<11)||(entry.key=='manual_journal_reversals'&&version<12)||(entry.key=='custom_expense_accounts'&&version<13)){data[entry.key]=[];continue;}
        final names=entry.key=='documents'&&version==2?entry.value.where((v)=>v!='memo').toList():entry.value;
        final info=await db.rawQuery('PRAGMA table_info(${entry.key})');
        if(info.length!=names.length||!info.map((r)=>r['name']).toSet().containsAll(names))throw const FormatException('Backup table schema does not match.');
        final rows=await db.query(entry.key,columns:names,orderBy:'id',limit:limits[entry.key]!+1);
        if(rows.length>limits[entry.key]!)throw const FormatException('Backup exceeds supported record limits.');
        data[entry.key]=rows.map((row)=>{...row,if(entry.key=='documents'&&version==2)'memo':''}).toList();
      }
      final snapshot=RestoreSnapshot._(data,version);snapshot.validate();return snapshot;
    } finally {await db.close();}
  }

  void validate(){
    Never fail()=>throw const FormatException('Backup records do not reconcile.');
    bool text(Object? v,{int max=250,bool blank=false})=>v is String&&v.length<=max&&(blank||v.trim().isNotEmpty);
    bool positive(Object? v)=>v is int&&v>0;
    bool natural(Object? v)=>v is int&&v>=0&&v<=9000000000000000;
    for(final rows in tables.values){
      final ids=<Object?>{};
      for(final r in rows){if(!positive(r['id'])||!ids.add(r['id']))fail();}
    }
    for(final r in tables['company']!){if(r['id']!=1||!text(r['name'],max:500))fail();}
    final custom=CustomExpenseAccount.validateRows(tables['custom_expense_accounts']!);
    if(custom.isNotEmpty&&(version<13||tables['company']!.length!=1))fail();
    final manualEligible=eligibleManualAccounts(custom,includeArchived:true);
    final partiesById={for(final r in tables['parties']!)r['id']:r};
    for(final r in partiesById.values){if(!['customer','supplier'].contains(r['kind'])||!text(r['name'],max:500)||!text(r['phone'],max:250,blank:true))fail();}
    final productsById={for(final r in tables['products']!)r['id']:r},skus=<Object?>{};
    var stockValue=BigInt.zero;
    for(final r in productsById.values){
      if(!text(r['sku'],max:500)||!skus.add(r['sku'])||!text(r['name'],max:500)||!natural(r['price'])||!natural(r['qty'])||!natural(r['stock_value'])||(r['qty']==0&&r['stock_value']!=0))fail();
      stockValue+=BigInt.from(r['stock_value'] as int);
    }
    final barcodes=<Object?>{};
    bool detailText(Object? v,int limit,{bool blank=true})=>v is String&&v.length<=limit&&v==v.trim()&&(blank||v.isNotEmpty)&&!RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]').hasMatch(v);
    for(final r in tables['product_details']!){
      if(!productsById.containsKey(r['id'])||!detailText(r['category'],120)||!detailText(r['brand'],120)||!detailText(r['barcode'],120)||!detailText(r['unit'],60,blank:false)||!detailText(r['description'],500)||!(r['reorder_level'] is int)||!natural(r['reorder_level'])||(r['reorder_level'] as int)>100000000||(r['barcode']!=''&&!barcodes.add(r['barcode'])))fail();
    }
    for(final r in tables['product_reference_prices']!){
      final value=r['buying_price'];
      if(!productsById.containsKey(r['id'])||value is! int||value<0||value>999999999)fail();
    }
    bool utcTimestamp(Object? v) {
      if(v is! String || v.length>40) return false;
      final parsed=DateTime.tryParse(v);
      return parsed!=null&&parsed.isUtc&&parsed.toIso8601String()==v;
    }
    for(final r in tables['product_dates']!){
      final created=r['created_at'],updated=r['updated_at'];
      if(!productsById.containsKey(r['id'])||!utcTimestamp(updated)||
         (created!=null&&!utcTimestamp(created)))fail();
    }
    final docs={for(final r in tables['documents']!)r['id']:r};
    final totals=<Object?,BigInt>{},costs=<Object?,BigInt>{};
    for(final r in docs.values){
      final kind=r['kind'],party=partiesById[r['party_id']];
      if(!['sale','purchase','receipt','payment','capital','drawing','expense','cash_reversal','stock_count',...openingDocumentKinds,...settlementReversalKinds,...tradeReversalKinds,...manualJournalKinds].contains(kind)||(kind!='stock_count'&&kind!='opening_inventory'&&!positive(r['total']))||!natural(r['total'])||![0,1].contains(r['credit'])||!text(r['created'])||DateTime.tryParse(r['created'] as String)==null||!text(r['memo'],blank:true))fail();
      if((kind=='receipt'||kind=='payment'||settlementReversalKinds.contains(kind))&&(r['total'] as int)>999999999)fail();
      if(r['party_id']!=null&&party==null)fail();
      if(kind=='sale'||kind=='receipt'||kind=='opening_receivable'||kind=='receipt_reversal'||kind=='sale_reversal'){if(party!=null&&party['kind']!='customer')fail();}
      if(kind=='purchase'||kind=='payment'||kind=='opening_payable'||kind=='payment_reversal'||kind=='purchase_reversal'){if(party!=null&&party['kind']!='supplier')fail();}
      if(r['credit']==1&&party==null)fail();
      if((kind=='receipt'||kind=='payment'||kind=='opening_receivable'||kind=='opening_payable'||settlementReversalKinds.contains(kind))&&(r['credit']!=1||party==null))fail();
      if(['capital','drawing','expense','cash_reversal','stock_count','opening_cash','opening_inventory',...manualJournalKinds].contains(kind)&&(r['credit']!=0||party!=null))fail();
    }
    final settlementById=<Object?>{},settledCorrections=<Object?>{};
    for(final link in tables['settlement_reversals']!){
      final reversal=docs[link['id']],original=docs[link['original_id']];
      if(version<7||reversal==null||original==null||!positive(link['original_id'])||(link['id'] as int)<=(link['original_id'] as int)||
         !settlementReversalKinds.contains(reversal['kind'])||original['kind']!=(reversal['kind']=='receipt_reversal'?'receipt':'payment')||
         original['credit']!=1||reversal['credit']!=1||original['party_id']!=reversal['party_id']||reversal['total']!=original['total']||
         !text(reversal['memo'])||!settledCorrections.add(link['original_id'])||!settlementById.add(link['id']))fail();
    }
    for(final r in docs.values){if(settlementReversalKinds.contains(r['kind'])&&!settlementById.contains(r['id']))fail();}
    final tradeById=<Object?,Map<String,Object?>>{},tradeCorrected=<Object?>{};
    for(final link in tables['trade_reversals']!){
      final reversal=docs[link['id']],original=docs[link['original_id']];
      if(version<8||reversal==null||original==null||!positive(link['original_id'])||(link['id'] as int)<=(link['original_id'] as int)||
         !tradeReversalKinds.contains(reversal['kind'])||original['kind']!=(reversal['kind']=='sale_reversal'?'sale':'purchase')||
         original['credit']!=reversal['credit']||original['party_id']!=reversal['party_id']||reversal['total']!=original['total']||
         !text(reversal['memo'])||!tradeCorrected.add(link['original_id']))fail();
      tradeById[link['id']]=original;
    }
    for(final r in docs.values){if(tradeReversalKinds.contains(r['kind'])&&!tradeById.containsKey(r['id']))fail();}
    final manualReversed=<Object?>{},manualSources=<Object?,Object?>{};
    for(final link in tables['manual_journal_reversals']!) {
      final reverse=docs[link['id']], original=docs[link['original_id']];
      if(version<12||reverse==null||original==null||!positive(link['original_id'])||
          (link['id'] as int)<=(link['original_id'] as int)||reverse['kind']!='manual_journal_reversal'||original['kind']!='manual_journal'||reverse['total']!=original['total']||
          DateTime.parse(reverse['created'] as String).isBefore(DateTime.parse(original['created'] as String))||!manualReversed.add(link['original_id']))fail();
      manualSources[link['id']]=link['original_id'];
    }
    for(final doc in docs.values) if(manualJournalKinds.contains(doc['kind'])) {
      if(version<12||!utcTimestamp(doc['created'])||doc['kind']=='manual_journal_reversal'&&!manualSources.containsKey(doc['id']))fail();
      try{if(manualJournalMemo(doc['memo'] as String)!=doc['memo'])fail();}catch(_){fail();}
    }
    final openingStock=<Object?,Map<String,Object?>>{};
    for(final row in tables['opening_stock']!){
      final doc=docs[row['id']];
      if(doc==null||doc['kind']!='opening_inventory'||!productsById.containsKey(row['product_id'])||!positive(row['qty'])||!natural(row['value'])||row['value']!=doc['total'])fail();
      openingStock[row['id']]=row;
    }
    // All opening components are a single initial batch, with exact amounts,
    // one entry per entity and no later re-opening of a live ledger.
    final openingEntries=<OpeningEntry>[];
    String? openingDate,openingReason;
    bool ordinarySeen=false;
    final partyBalances=<Object?,BigInt>{};
    for(final doc in docs.values){
      final kind=doc['kind'];
      if(openingDocumentKinds.contains(kind)){
        if(version<6||ordinarySeen||!text(doc['memo']))fail();
        openingDate??=doc['created'] as String;openingReason??=doc['memo'] as String;
        if(doc['created']!=openingDate||doc['memo']!=openingReason)fail();
        final type=OpeningKind.values.firstWhere((k)=>openingDocumentKind(k)==kind);
        final stock=openingStock[doc['id']];
        if(type==OpeningKind.inventory&&stock==null)fail();
        openingEntries.add(OpeningEntry(type,doc['total'] as int,entityId:type==OpeningKind.inventory?stock!['product_id'] as int:doc['party_id'] as int?,qty:type==OpeningKind.inventory?stock!['qty'] as int:0));
      }else{ordinarySeen=true;}
      if(doc['credit']==1){
        final party=doc['party_id'],customer=partiesById[party]!['kind']=='customer';
        BigInt delta;
        try{delta=partyBalanceChange(doc,customer);}catch(_){fail();}
        final balance=(partyBalances[party]??BigInt.zero)+delta;
        if(balance<BigInt.zero)fail();
        partyBalances[party]=balance;
      }
    }
    if(openingEntries.isNotEmpty){try{OpeningPlan(openingEntries,openingReason!);}catch(_){fail();}}
    final reversalById=<Object?,Map<String,Object?>>{}, corrected=<Object?>{};
    for(final link in tables['cash_reversals']!){
      final reversal=docs[link['id']], original=docs[link['original_id']];
      if(reversal==null||original==null||reversal['kind']!='cash_reversal'||
        !['capital','drawing','expense'].contains(original['kind'])||
        !positive(link['original_id'])||(link['id'] as int)<=(link['original_id'] as int)||
        reversal['total']!=original['total']||!text(reversal['memo'])||!corrected.add(link['original_id']))fail();
      reversalById[link['id']]=original;
    }
    for(final doc in docs.values){if(doc['kind']=='cash_reversal'&&!reversalById.containsKey(doc['id']))fail();}
    final countById=<Object?,Map<String,Object?>>{};
    for(final count in tables['stock_counts']!){
      final doc=docs[count['id']];
      if(doc==null||doc['kind']!='stock_count'||!productsById.containsKey(count['product_id'])||!text(doc['memo'])||
        !['before_qty','after_qty','before_value','after_value','added_unit_cost'].every((key)=>natural(count[key])))fail();
      final StockCountPlan plan;
      try{
        plan=StockCountPlan(beforeQty:count['before_qty'] as int,beforeValue:count['before_value'] as int,afterQty:count['after_qty'] as int,addedUnitCost:count['added_unit_cost'] as int);
      }catch(_){fail();}
      if(plan.afterValue!=count['after_value']||plan.valueChange.abs()!=doc['total'])fail();
      countById[count['id']]=count;
    }
    for(final doc in docs.values){if(doc['kind']=='stock_count'&&!countById.containsKey(doc['id']))fail();}
    final linesByDoc=<Object?,List<Map<String,Object?>>>{};
    for(final r in tables['document_lines']!){
      final doc=docs[r['document_id']];
      if(doc==null||!['sale','purchase'].contains(doc['kind'])||!productsById.containsKey(r['product_id'])||!positive(r['qty'])||!positive(r['unit_price'])||!natural(r['cost']))fail();
      linesByDoc.putIfAbsent(r['document_id'],()=>[]).add(r);
      final key=r['document_id'],amount=BigInt.from(r['qty'] as int)*BigInt.from(r['unit_price'] as int);
      if(doc['kind']=='purchase'&&amount!=BigInt.from(r['cost'] as int))fail();
      totals[key]=(totals[key]??BigInt.zero)+amount;costs[key]=(costs[key]??BigInt.zero)+BigInt.from(r['cost'] as int);
    }
    // Replay the complete product sequence from zero opening stock. No
    // cross-product value shifting or fabricated quantity/count is accepted.
    final qtyByProduct=<Object?,BigInt>{},valueByProduct=<Object?,BigInt>{},lastTouch=<Object?,Object?>{};
    for(final doc in docs.values){
      for(final line in linesByDoc[doc['id']]??const <Map<String,Object?>>[]){
        final product=line['product_id'],qty=qtyByProduct[product]??BigInt.zero,value=valueByProduct[product]??BigInt.zero;
        final n=BigInt.from(line['qty'] as int),cost=BigInt.from(line['cost'] as int);
        if(doc['kind']=='sale'){
          if(qty<n||qty==BigInt.zero||cost!=value*n~/qty)fail();
          qtyByProduct[product]=qty-n;valueByProduct[product]=value-cost;
        }else{
          qtyByProduct[product]=qty+n;valueByProduct[product]=value+cost;
        }
        lastTouch[product]=doc['id'];
      }
      final initial=openingStock[doc['id']];
      if(initial!=null){
        final product=initial['product_id'];
        if((qtyByProduct[product]??BigInt.zero)!=BigInt.zero||(valueByProduct[product]??BigInt.zero)!=BigInt.zero)fail();
        qtyByProduct[product]=BigInt.from(initial['qty'] as int);valueByProduct[product]=BigInt.from(initial['value'] as int);lastTouch[product]=doc['id'];
      }
      final count=countById[doc['id']];
      if(count!=null){
        final product=count['product_id'];
        if((qtyByProduct[product]??BigInt.zero)!=BigInt.from(count['before_qty'] as int)||
          (valueByProduct[product]??BigInt.zero)!=BigInt.from(count['before_value'] as int))fail();
        qtyByProduct[product]=BigInt.from(count['after_qty'] as int);
        valueByProduct[product]=BigInt.from(count['after_value'] as int);lastTouch[product]=doc['id'];
      }
      final original=tradeById[doc['id']];
      if(original!=null){
        final lines=linesByDoc[original['id']];
        if(lines==null||lines.isEmpty||lines.length>1000)fail();
        final products=<Object?>{};
        final sale=original['kind']=='sale';
        for(final line in lines){
          final product=line['product_id'];
          if(lastTouch[product]!=original['id'])fail();
          final q=BigInt.from(line['qty'] as int),v=BigInt.from(line['cost'] as int);
          qtyByProduct[product]=qtyByProduct[product]!+(sale?q:-q);
          valueByProduct[product]=valueByProduct[product]!+(sale?v:-v);
          products.add(product);
        }
        for(final product in products){
          if(!validStock(qtyByProduct[product]!,valueByProduct[product]!))fail();
          lastTouch[product]=doc['id'];
        }
      }
    }
    for(final product in productsById.values){
      if((qtyByProduct[product['id']]??BigInt.zero)!=BigInt.from(product['qty'] as int)||
        (valueByProduct[product['id']]??BigInt.zero)!=BigInt.from(product['stock_value'] as int))fail();
    }
    // Each document must have precisely the same net accounts as the posting rules.
    final manualRows=<Object?,List<ManualJournalLine>>{},cashRows=<Object?,List<Map<String,Object?>>>{};
    final customCodes={for(final a in custom)a.code};
    final journals=<Object?,Map<String,BigInt>>{},settlementJournalRows=<Object?,int>{},tradeJournalRows=<Object?,List<Map<String,Object?>>>{};
    for(final r in tables['journal']!){
      if(!docs.containsKey(r['document_id'])||!natural(r['debit'])||!natural(r['credit'])||(r['debit']!=0&&r['credit']!=0)||(r['debit']==0&&r['credit']==0)||!text(r['account'],max:10))fail();
      final doc=docs[r['document_id']]!,kind=doc['kind'];
      if(['capital','drawing','expense','cash_reversal'].contains(kind))cashRows.putIfAbsent(r['document_id'],()=>[]).add(r);
      if(manualJournalKinds.contains(kind))manualRows.putIfAbsent(r['document_id'],()=>[]).add(ManualJournalLine.read(r));
      if(tradeById.containsKey(r['document_id'])||tradeCorrected.contains(r['document_id']))tradeJournalRows.putIfAbsent(r['document_id'],()=>[]).add(r);
      if(kind=='receipt'||kind=='payment'||settlementReversalKinds.contains(kind)){
        if((r['debit']==0?r['credit']:r['debit'])!=doc['total'])fail();
        settlementJournalRows[r['document_id']]=(settlementJournalRows[r['document_id']]??0)+1;
      }
      final m=journals.putIfAbsent(r['document_id'],()=>{}),code=r['account'] as String;
      m[code]=(m[code]??BigInt.zero)+BigInt.from(r['debit'] as int)-BigInt.from(r['credit'] as int);
    }
    var inventory=BigInt.zero;
    for(final entry in docs.entries){
      final r=entry.value,key=entry.key,n=BigInt.from(r['total'] as int),cost=costs[key]??BigInt.zero;
      final trade=['sale','purchase'].contains(r['kind']);
      if(trade&&totals[key]!=n)fail();
      final expected=<String,BigInt>{};
      void e(String account,BigInt value){if(value!=BigInt.zero)expected[account]=value;}
      switch(r['kind']){
        case 'manual_journal': case 'manual_journal_reversal':
          final lines=manualRows[key]??[];
          try {if(validateManualJournal(lines,eligible:manualEligible)!=r['total'])fail();}catch(_){fail();}
          if(r['kind']=='manual_journal_reversal'){
            final original=manualRows[manualSources[key]]??[];
            if(!matchingManualLines(original.map((l)=>l.reversed).toList(),lines))fail();
          }
          for(final line in lines)e(line.account,BigInt.from(line.debit)-BigInt.from(line.credit));
          break;
        case 'sale': e(r['credit']==1?'1100':'1000',n);e('4000',-n);e('5000',cost);e('1200',-cost);break;
        case 'purchase': e('1200',n);e(r['credit']==1?'2000':'1000',-n);break;
        case 'sale_reversal': case 'purchase_reversal':
          final original=tradeById[key]!;
          final source=tradeJournal(original['kind']=='sale',r['credit']==1,n,costs[original['id']]??BigInt.zero);
          for(final entry in source.entries){e(entry.key,-entry.value);}
          if(!exactJournal(tradeJournalRows[original['id']]??[],source)||!exactJournal(tradeJournalRows[key]??[],expected))fail();
          break;
        case 'receipt': e('1000',n);e('1100',-n);break;
        case 'payment': e('2000',n);e('1000',-n);break;
        case 'receipt_reversal': e('1100',n);e('1000',-n);break;
        case 'payment_reversal': e('1000',n);e('2000',-n);break;
        case 'opening_cash': e('1000',n);e('3000',-n);break;
        case 'opening_receivable': e('1100',n);e('3000',-n);break;
        case 'opening_payable': e('3000',n);e('2000',-n);break;
        case 'opening_inventory': e('1200',n);e('3000',-n);break;
        case 'capital': case 'drawing': case 'expense':
          try{final (debit,credit)=cashPostingAccounts(r,cashRows[key]??[],customCodes);e(debit,n);e(credit,-n);}catch(_){fail();}
          break;
        case 'stock_count':
          final count=countById[key]!;
          final delta=BigInt.from(count['after_value'] as int)-BigInt.from(count['before_value'] as int);
          e('1200',delta);e('6100',-delta);break;
        case 'cash_reversal':
          final original=reversalById[key]!;
          try{
            final (debit,credit)=cashPostingAccounts(original,cashRows[original['id']]??[],customCodes);
            e(credit,n);e(debit,-n);
            if(!exactJournal(cashRows[key]??[],expected))fail();
          }catch(_){fail();}
          break;
      }
      if((r['kind']=='receipt'||r['kind']=='payment'||settlementReversalKinds.contains(r['kind']))&&settlementJournalRows[key]!=2)fail();
      final actual=journals[key]??<String,BigInt>{};if(actual.length!=expected.length||expected.entries.any((x)=>actual[x.key]!=x.value))fail();
      inventory+=actual['1200']??BigInt.zero;
    }
    if(inventory!=stockValue)fail();
  }

  Future<void> replace(Database db) async {
    validate();
    await db.transaction((tx) async {
      final version=(await tx.rawQuery('PRAGMA user_version')).single.values.single as int;
      if(version<9&&tables['product_details']!.isNotEmpty)throw const FormatException('Update NexaLedger before restoring detailed product data.');
      if(version<10&&tables['product_dates']!.isNotEmpty)throw const FormatException('Update NexaLedger before restoring dated products.');
      if(version<11&&tables['product_reference_prices']!.isNotEmpty)throw const FormatException('Update NexaLedger before restoring buying reference prices.');
      if(version<12&&(tables['manual_journal_reversals']!.isNotEmpty||tables['documents']!.any((r)=>manualJournalKinds.contains(r['kind']))))throw const FormatException('Update NexaLedger before restoring manual journals.');
      if(version<13&&tables['custom_expense_accounts']!.isNotEmpty)throw const FormatException('Update NexaLedger before restoring custom expense accounts.');
      final active=columns.keys.where((t)=>(version>=9||t!='product_details')&&(version>=10||t!='product_dates')&&(version>=11||t!='product_reference_prices')&&(version>=12||t!='manual_journal_reversals')&&(version>=13||t!='custom_expense_accounts')).toList();
      for(final table in active.reversed) {await tx.delete(table);}
      for(final table in active){
        for(final row in tables[table]!) {await tx.insert(table,row);}
      }
      if((await tx.rawQuery('PRAGMA foreign_key_check')).isNotEmpty)throw const FormatException('Restored records failed reference checks.');
    });
  }
}
