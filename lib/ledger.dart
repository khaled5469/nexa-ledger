import 'package:sqflite/sqflite.dart';
import 'custom_accounts.dart';

int parseMoney(String value) {
  final m = RegExp(r'^([0-9]{1,9})(?:\.([0-9]{1,2}))?$').firstMatch(value.trim());
  if (m == null) throw const FormatException('Enter a positive amount with up to two decimal places');
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '').padRight(2, '0'));
}
String money(int cents) {
  final absolute = cents.abs();
  return 'RM ${cents < 0 ? '-' : ''}${absolute ~/ 100}.${(absolute % 100).toString().padLeft(2, '0')}';
}

const accounts = {
  '1000':'Cash', '1100':'Accounts receivable', '1200':'Inventory',
  '2000':'Accounts payable', '3000':'Owner capital', '3100':'Owner drawings',
  '4000':'Sales revenue', '5000':'Cost of goods sold', '6000':'Operating expenses', '6100':'Inventory count gain/loss'
};

Future<void> migrateLedger(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE parties(id INTEGER PRIMARY KEY, kind TEXT NOT NULL CHECK(kind IN (\'customer\',\'supplier\')), name TEXT NOT NULL, phone TEXT NOT NULL DEFAULT \'\')');
  await db.execute('CREATE TABLE products(id INTEGER PRIMARY KEY, sku TEXT NOT NULL UNIQUE, name TEXT NOT NULL, price INTEGER NOT NULL CHECK(price>=0), qty INTEGER NOT NULL DEFAULT 0 CHECK(qty>=0), stock_value INTEGER NOT NULL DEFAULT 0 CHECK(stock_value>=0))');
  await db.execute('CREATE TABLE documents(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, party_id INTEGER REFERENCES parties(id), created TEXT NOT NULL, total INTEGER NOT NULL, credit INTEGER NOT NULL)');
  await db.execute('CREATE TABLE document_lines(id INTEGER PRIMARY KEY, document_id INTEGER NOT NULL REFERENCES documents(id), product_id INTEGER NOT NULL REFERENCES products(id), qty INTEGER NOT NULL CHECK(qty>0), unit_price INTEGER NOT NULL, cost INTEGER NOT NULL)');
  await db.execute('CREATE TABLE journal(id INTEGER PRIMARY KEY, document_id INTEGER NOT NULL REFERENCES documents(id), account TEXT NOT NULL, debit INTEGER NOT NULL CHECK(debit>=0), credit INTEGER NOT NULL CHECK(credit>=0), CHECK(debit=0 OR credit=0))');
}

// Additive v3 migration; existing records remain unchanged.
Future<void> migrateCashOperations(DatabaseExecutor db) async {
  await db.execute("ALTER TABLE documents ADD COLUMN memo TEXT NOT NULL DEFAULT ''");
  await db.execute('CREATE INDEX IF NOT EXISTS journal_document ON journal(document_id)');
  await db.execute('CREATE INDEX IF NOT EXISTS documents_party ON documents(party_id, credit, id)');
}
// v4: correction links are append-only and cannot target a reversal.
Future<void> migrateCashReversals(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE cash_reversals(id INTEGER PRIMARY KEY REFERENCES documents(id), original_id INTEGER NOT NULL UNIQUE REFERENCES documents(id), CHECK(id>original_id))');
}
// v5: stock count corrections keep the original and counted quantity/value.
Future<void> migrateStockCounts(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE stock_counts(id INTEGER PRIMARY KEY REFERENCES documents(id), product_id INTEGER NOT NULL REFERENCES products(id), before_qty INTEGER NOT NULL CHECK(before_qty>=0), after_qty INTEGER NOT NULL CHECK(after_qty>=0 AND after_qty!=before_qty), before_value INTEGER NOT NULL CHECK(before_value>=0), after_value INTEGER NOT NULL CHECK(after_value>=0), added_unit_cost INTEGER NOT NULL CHECK(added_unit_cost>=0))');
}
// v6: exact carrying value of opening inventory, not a fictitious purchase.
Future<void> migrateOpeningBalances(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE opening_stock(id INTEGER PRIMARY KEY REFERENCES documents(id), product_id INTEGER NOT NULL UNIQUE REFERENCES products(id), qty INTEGER NOT NULL CHECK(qty>0), value INTEGER NOT NULL CHECK(value>=0))');
}
// v7: audited correction of a receipt or supplier payment, without
// modifying the original document or touching stock, sales or expenses.
Future<void> migrateSettlementReversals(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE settlement_reversals(id INTEGER PRIMARY KEY REFERENCES documents(id), original_id INTEGER NOT NULL UNIQUE REFERENCES documents(id), CHECK(id>original_id))');
}
// v8: full trade corrections retain the original lines and cost basis.
Future<void> migrateTradeReversals(DatabaseExecutor db) async {
  await db.execute('CREATE TABLE trade_reversals(id INTEGER PRIMARY KEY REFERENCES documents(id), original_id INTEGER NOT NULL UNIQUE REFERENCES documents(id), CHECK(id>original_id))');
  await db.execute('CREATE INDEX IF NOT EXISTS lines_product_doc ON document_lines(product_id,document_id)');
  await db.execute('CREATE INDEX IF NOT EXISTS counts_product_doc ON stock_counts(product_id,id)');
}
// v9: optional catalogue attributes, independent of quantities, costs or postings.
Future<void> migrateProductDetails(DatabaseExecutor db) async {
  await db.execute("CREATE TABLE product_details(id INTEGER PRIMARY KEY REFERENCES products(id), category TEXT NOT NULL DEFAULT '', brand TEXT NOT NULL DEFAULT '', barcode TEXT NOT NULL DEFAULT '', unit TEXT NOT NULL DEFAULT 'unit', description TEXT NOT NULL DEFAULT '', reorder_level INTEGER NOT NULL DEFAULT 0 CHECK(reorder_level>=0 AND reorder_level<=100000000))");
  await db.execute("CREATE UNIQUE INDEX product_details_barcode ON product_details(barcode) WHERE barcode<>''");
}
// v10: actual catalogue creation/update timestamps. Older products have no
// invented creation date; their first recorded edit establishes updated_at.
Future<void> migrateProductDates(DatabaseExecutor db) async {
  await db.execute("CREATE TABLE product_dates(id INTEGER PRIMARY KEY REFERENCES products(id), created_at TEXT, updated_at TEXT NOT NULL)");
}
// v11: optional buying-price reference, deliberately separate from posted
// acquisition costs, moving-average inventory value, and journal entries.
Future<void> migrateProductReferencePrices(DatabaseExecutor db) async {
  await db.execute("CREATE TABLE product_reference_prices(id INTEGER PRIMARY KEY REFERENCES products(id), buying_price INTEGER NOT NULL CHECK(typeof(buying_price)='integer' AND buying_price>=0 AND buying_price<=999999999))");
}
const tradeReversalKinds=['sale_reversal','purchase_reversal'];
const settlementReversalKinds=['receipt_reversal','payment_reversal'];
enum OpeningKind { cash, receivable, payable, inventory }
String openingDocumentKind(OpeningKind kind)=>'opening_${kind.name}';
const openingDocumentKinds=['opening_cash','opening_receivable','opening_payable','opening_inventory'];
class OpeningEntry {
  const OpeningEntry(this.kind,this.amount,{this.entityId,this.qty=0});
  final OpeningKind kind;
  final int amount,qty;
  final int? entityId;
}
class OpeningPlan {
  OpeningPlan(List<OpeningEntry> entries, String reason):entries=List.unmodifiable(entries),reason=reason.trim(){
    if(entries.isEmpty||entries.length>1000||this.reason.isEmpty||this.reason.length>250)throw ArgumentError('Add 1–1000 opening entries and a description');
    final keys=<String>{};
    var total=BigInt.zero;
    for(final e in entries){
      if(e.amount<0||e.amount>9000000000000000||e.kind!=OpeningKind.inventory&&e.amount==0||
        (e.kind==OpeningKind.cash?e.entityId!=null:(e.entityId==null||e.entityId!<=0))||
        (e.kind==OpeningKind.inventory?(e.qty<=0||e.qty>100000000):e.qty!=0)||
        !keys.add('${e.kind.name}:${e.entityId}'))throw ArgumentError('Invalid or duplicate opening entry');
      total+=BigInt.from(e.amount);
    }
    if(total>BigInt.from(9000000000000000))throw ArgumentError('Opening balance limit exceeded');
  }
  final List<OpeningEntry> entries;
  final String reason;
  BigInt total(OpeningKind kind)=>entries.where((e)=>e.kind==kind).fold(BigInt.zero,(s,e)=>s+BigInt.from(e.amount));
  BigInt get equity=>total(OpeningKind.cash)+total(OpeningKind.receivable)+total(OpeningKind.inventory)-total(OpeningKind.payable);
}
bool partyChargeKind(Object? kind,bool customer)=>customer?(kind=='sale'||kind=='opening_receivable'||kind=='receipt_reversal'):(kind=='purchase'||kind=='opening_payable'||kind=='payment_reversal');
BigInt partyBalanceChange(Map<String,Object?> r,bool customer){
  final n=BigInt.from(r['total'] as int);
  return partyChargeKind(r['kind'],customer)?n:[customer?'receipt':'payment',customer?'sale_reversal':'purchase_reversal'].contains(r['kind'])?-n:throw StateError('Unexpected statement entry');
}
class StockCountPlan {
  StockCountPlan({required this.beforeQty,required this.beforeValue,required this.afterQty,required this.addedUnitCost}){
    if(beforeQty<0||beforeQty>100000000||afterQty<0||afterQty>100000000||afterQty==beforeQty||
        beforeValue<0||beforeValue>9000000000000000||(beforeQty==0&&beforeValue!=0))throw ArgumentError('Invalid stock count');
    final delta=afterQty-beforeQty;
    if(delta>0&&(addedUnitCost<=0||addedUnitCost>999999999)||delta<0&&addedUnitCost!=0)throw ArgumentError('Enter the verified acquisition cost of additional stock only');
    final old=BigInt.from(beforeValue),difference=delta>0?BigInt.from(delta)*BigInt.from(addedUnitCost):-(old*BigInt.from(-delta)~/BigInt.from(beforeQty));
    final result=old+difference;
    if(result<BigInt.zero||result>BigInt.from(9000000000000000))throw ArgumentError('Stock value limit exceeded');
    afterValue=result.toInt();
  }
  final int beforeQty,beforeValue,afterQty,addedUnitCost;
  late final int afterValue;
  int get valueChange=>afterValue-beforeValue;
}
enum CashOperation { ownerContribution, ownerWithdrawal, expense }

class TradeLine {
  const TradeLine(this.productId, this.qty, this.price);
  final int productId, qty, price;
}
/// Immutable pre-posting snapshot. Review is read-only; the final transaction
/// rejects stale stock, product master data or party details atomically.
class TradeReviewSnapshot {
  TradeReviewSnapshot._(this.database,this.sale,this.credit,this.partyId,List<TradeLine> lines,Map<int,Map<String,Object?>> products,Map<String,Object?>? party)
      :lines=List.unmodifiable(lines),products=Map.unmodifiable(products.map((k,v)=>MapEntry(k,Map<String,Object?>.unmodifiable(v)))),party=party==null?null:Map<String,Object?>.unmodifiable(party);
  final Database database;
  final bool sale,credit;
  final int? partyId;
  final List<TradeLine> lines;
  final Map<int,Map<String,Object?>> products;
  final Map<String,Object?>? party;
  int get total=>lines.fold<int>(0,(sum,l)=>sum+l.qty*l.price);
  bool matches(bool s,bool c,int? id,List<TradeLine> other)=>s==sale&&c==credit&&id==partyId&&other.length==lines.length&&List.generate(lines.length,(i)=>i).every((i)=>lines[i].productId==other[i].productId&&lines[i].qty==other[i].qty&&lines[i].price==other[i].price);
}
bool sameTradeRow(Map<String,Object?> expected,Map<String,Object?> actual)=>expected.length==actual.length&&expected.keys.every((k)=>actual.containsKey(k)&&actual[k]==expected[k]);
/// A reversal preserves its original sale document, so the catalogue
/// selling price stays locked even when the sale is later corrected.
Future<bool> productHasPostedSale(DatabaseExecutor db,int productId) async =>
  (await db.rawQuery("SELECT 1 FROM document_lines l JOIN documents d ON d.id=l.document_id WHERE l.product_id=? AND d.kind='sale' LIMIT 1",[productId])).isNotEmpty;
bool _sameOptionalRow(Map<String,Object?>? a,Map<String,Object?>? b)=>
  a==null||b==null?a==null&&b==null:sameTradeRow(a,b);
Map<String,Object?>? _freezeOptionalRow(Map<String,Object?>? row)=>row==null?null:Map<String,Object?>.unmodifiable(row);

/// Exactly what the stock workflow showed, before entering a purchase.
/// Descriptive rows and sale-lock state are compared, as well as stock.
class RestockProductSnapshot {
  RestockProductSnapshot._(this.database,Map<String,Object?> row,Map<String,Object?>? detail,Map<String,Object?>? reference,Map<String,Object?>? dates,this.sellingPriceLocked)
    :product=Map.unmodifiable(row),_detail=_freezeOptionalRow(detail),_reference=_freezeOptionalRow(reference),_dates=_freezeOptionalRow(dates);
  final Database database;
  final Map<String,Object?> product;
  final Map<String,Object?>? _detail,_reference,_dates;
  final bool sellingPriceLocked;
  int get productId=>product['id'] as int;
  String get name=>product['name'] as String;
  String get sku=>product['sku'] as String;
  int get quantity=>product['qty'] as int;
  int get bookValue=>product['stock_value'] as int;
  int get sellingPrice=>product['price'] as int;
  int? get buyingPrice=>_reference?['buying_price'] as int?;
  String get unit=>_detail?['unit'] as String? ?? 'unit';
  bool _matches(RestockProductSnapshot other)=>
    identical(database,other.database)&&sameTradeRow(product,other.product)&&
    _sameOptionalRow(_detail,other._detail)&&_sameOptionalRow(_reference,other._reference)&&
    _sameOptionalRow(_dates,other._dates)&&sellingPriceLocked==other.sellingPriceLocked;
}

/// Immutable reviewed purchase including the new catalogue reference prices.
/// Purchase quantities, exact acquisition cost and the journal are posted
/// by the existing trade logic in the same transaction as those references.
class RestockReviewSnapshot{
  RestockReviewSnapshot._(this.before,this.addedQuantity,this.buyingPrice,this.sellingPrice,this.credit,this.supplierId,Map<String,Object?>? supplier)
    :supplier=_freezeOptionalRow(supplier);
  final RestockProductSnapshot before;
  final int addedQuantity,buyingPrice,sellingPrice;
  final bool credit;
  final int? supplierId;
  final Map<String,Object?>? supplier;
  int get newQuantity=>before.quantity+addedQuantity;
  int get total=>addedQuantity*buyingPrice;
  int get newBookValue=>before.bookValue+total;
}

// Trade journals have exactly one nonzero entry per expected account.
Map<String,BigInt> tradeJournal(bool sale,bool credit,BigInt total,BigInt cost)=>sale?{
  credit?'1100':'1000':total,'4000':-total,
  if(cost!=BigInt.zero)'5000':cost,if(cost!=BigInt.zero)'1200':-cost,
}:{'1200':total,credit?'2000':'1000':-total};
bool exactJournal(List<Map<String,Object?>> rows,Map<String,BigInt> expected){
  if(rows.length!=expected.length)return false;
  final seen=<String>{};
  for(final r in rows){
    final account=r['account'],debit=r['debit'],credit=r['credit'];
    if(account is! String||!seen.add(account)||debit is! int||credit is! int||debit<0||credit<0||(debit==0)==(credit==0)||expected[account]!=BigInt.from(debit)-BigInt.from(credit))return false;
  }
  return true;
}
bool validStock(BigInt qty,BigInt value)=>qty>=BigInt.zero&&qty<=BigInt.from(100000000)&&value>=BigInt.zero&&value<=BigInt.from(9000000000000000)&&(qty!=BigInt.zero||value==BigInt.zero);

/// All legitimate cash operations contain one debit and one credit, each
/// exactly equal to the document amount. Only an expense may use a defined
/// custom expense code (archived codes are valid for historical reversal).
(String,String) cashPostingAccounts(Map<String,Object?> doc,List<Map<String,Object?>> rows,Set<String> customCodes){
  final amount=doc['total'];
  if(amount is! int||amount<=0||rows.length!=2||doc['party_id']!=null||doc['credit']!=0)throw StateError('Original cash journal does not reconcile.');
  final debitRows=rows.where((r)=>r['debit']==amount&&r['credit']==0).toList(),creditRows=rows.where((r)=>r['credit']==amount&&r['debit']==0).toList();
  if(debitRows.length!=1||creditRows.length!=1)throw StateError('Original cash journal does not reconcile.');
  final debit=debitRows.single['account'],credit=creditRows.single['account'];
  if(debit is! String||credit is! String)throw StateError('Invalid cash journal accounts.');
  final valid=switch(doc['kind']){
    'capital'=>debit=='1000'&&credit=='3000',
    'drawing'=>debit=='3100'&&credit=='1000',
    'expense'=>credit=='1000'&&(debit=='6000'||customCodes.contains(debit)&&amount<=999999999),
    _=>false,
  };
  if(!valid)throw StateError('Cash journal uses an unsupported account.');
  return (debit,credit);
}

class CashPostingReview {
  CashPostingReview._(this._ledger,this.operation,this.amount,this.memo,this.expenseAccount,this._custom,this.date,this._company,this._latest);
  final Ledger _ledger;
  final CashOperation operation;
  final int amount;
  final String memo,expenseAccount;
  final CustomExpenseAccount? _custom;
  final Map<String,Object?> _company;
  final List<Map<String,Object?>> _latest;
  final DateTime date;
  String get expenseName=>_custom?.name??'General operating expenses';
  bool _attempted=false;
  Future<int> post()async{
    if(_attempted)throw StateError('Review already used.');
    _attempted=true;
    return _ledger._postCash(operation:operation,amount:amount,memo:memo,expenseAccount:expenseAccount,expectedCustom:_custom,reviewed:true,date:date,reviewedCompany:_company,reviewedLatest:_latest);
  }
}

class Ledger {
  Ledger(this.db);
  final Database db;
  Future<bool> canPostOpening() async => (await db.query('documents',columns:['id'],limit:1)).isEmpty;
  Future<List<int>> postOpening(OpeningPlan plan) async => db.transaction((tx)async{
    if((await tx.query('documents',columns:['id'],limit:1)).isNotEmpty)throw StateError('Opening balances are only available before the first posting');
    if((await tx.query('products',columns:['id'],where:'qty!=0 OR stock_value!=0',limit:1)).isNotEmpty)throw StateError('Existing stock must be reconciled before opening');
    final date=DateTime.now().toUtc().toIso8601String(),ids=<int>[];
    for(final e in plan.entries){
      final party=e.kind==OpeningKind.receivable||e.kind==OpeningKind.payable;
      if(party&&(await tx.query('parties',where:'id=? AND kind=?',whereArgs:[e.entityId,e.kind==OpeningKind.receivable?'customer':'supplier'],limit:1)).isEmpty)throw StateError('Opening party is missing or wrong type');
      if(e.kind==OpeningKind.inventory&&(await tx.query('products',where:'id=?',whereArgs:[e.entityId],limit:1)).isEmpty)throw StateError('Opening product is missing');
      final id=await tx.insert('documents',{'kind':openingDocumentKind(e.kind),'party_id':party?e.entityId:null,'created':date,'total':e.amount,'credit':party?1:0,'memo':plan.reason});
      ids.add(id);
      if(e.kind==OpeningKind.inventory){
        await tx.insert('opening_stock',{'id':id,'product_id':e.entityId,'qty':e.qty,'value':e.amount});
        await tx.update('products',{'qty':e.qty,'stock_value':e.amount},where:'id=?',whereArgs:[e.entityId]);
      }
      if(e.amount==0)continue;
      final (debit,credit)=switch(e.kind){
        OpeningKind.cash=>('1000','3000'),
        OpeningKind.receivable=>('1100','3000'),
        OpeningKind.payable=>('3000','2000'),
        OpeningKind.inventory=>('1200','3000'),
      };
      await tx.insert('journal',{'document_id':id,'account':debit,'debit':e.amount,'credit':0});
      await tx.insert('journal',{'document_id':id,'account':credit,'debit':0,'credit':e.amount});
    }
    return ids;
  });
  Future<TradeReviewSnapshot> reviewTrade({required bool sale,required bool credit,int? partyId,required List<TradeLine> lines}) async {
    if(lines.isEmpty||lines.length>1000)throw ArgumentError('Invalid transaction lines');
    final copy=List<TradeLine>.unmodifiable(lines);
    if(copy.any((l)=>l.productId<=0||l.qty<=0||l.qty>1000000||l.price<=0||l.price>999999999))throw ArgumentError('Invalid transaction lines');
    if(credit&&partyId==null)throw ArgumentError('Credit requires a customer or supplier');
    final total=copy.fold(BigInt.zero,(sum,l)=>sum+BigInt.from(l.qty)*BigInt.from(l.price));
    if(total>BigInt.from(9000000000000000))throw ArgumentError('Transaction too large');
    return db.transaction((tx) async {
      Map<String,Object?>? party;
      if(partyId!=null){
        final rows=await tx.query('parties',where:'id=? AND kind=?',whereArgs:[partyId,sale?'customer':'supplier']);
        if(rows.length!=1)throw StateError('Invalid trading party');
        party=rows.single;
      }
      final products=<int,Map<String,Object?>>{}, quantities=<int,BigInt>{};
      for(final l in copy){
        if(!products.containsKey(l.productId)){
          final rows=await tx.query('products',where:'id=?',whereArgs:[l.productId]);
          if(rows.length!=1)throw StateError('Product missing');
          products[l.productId]=rows.single;
        }
        quantities[l.productId]=(quantities[l.productId]??BigInt.zero)+BigInt.from(l.qty);
      }
      for(final e in products.entries){
        final stock=BigInt.from(e.value['qty'] as int),value=BigInt.from(e.value['stock_value'] as int);
        if(!validStock(stock,value))throw StateError('Stock does not reconcile.');
        if(sale&&quantities[e.key]!>stock)throw StateError("Insufficient stock: ${e.value['name']}");
      }
      return TradeReviewSnapshot._(db,sale,credit,partyId,copy,products,party);
    },exclusive:false);
  }
  Future<RestockProductSnapshot> _restockProduct(DatabaseExecutor tx,int productId) async{
    final rows=await tx.query('products',where:'id=?',whereArgs:[productId]);
    if(rows.length!=1)throw StateError('Product unavailable.');
    Future<Map<String,Object?>?> optional(String table) async{
      final rows=await tx.query(table,where:'id=?',whereArgs:[productId]);
      if(rows.length>1)throw StateError('Product metadata does not reconcile.');
      return rows.isEmpty?null:rows.single;
    }
    return RestockProductSnapshot._(db,rows.single,await optional('product_details'),
      await optional('product_reference_prices'),await optional('product_dates'),await productHasPostedSale(tx,productId));
  }
  Future<RestockProductSnapshot> loadRestockProduct(int productId) =>
    db.transaction((tx)=>_restockProduct(tx,productId),exclusive:false);
  void _checkRestock(RestockProductSnapshot before,int quantity,int buyingPrice,int sellingPrice){
    if(quantity<=0||quantity>1000000||buyingPrice<=0||buyingPrice>999999999||
      sellingPrice<0||sellingPrice>999999999)throw ArgumentError('Enter a valid added quantity and prices.');
    if(before.sellingPriceLocked&&sellingPrice!=before.sellingPrice)throw StateError('Selling price is locked after a posted sale.');
    if(!validStock(BigInt.from(before.quantity),BigInt.from(before.bookValue)))throw StateError('Stock does not reconcile.');
    if(!validStock(BigInt.from(before.quantity)+BigInt.from(quantity),
      BigInt.from(before.bookValue)+BigInt.from(quantity)*BigInt.from(buyingPrice)))throw StateError('Projected stock exceeds the supported limit.');
  }
  Future<RestockReviewSnapshot> reviewRestock({required RestockProductSnapshot expected,required int addedQuantity,
    required int buyingPrice,required int sellingPrice,required bool credit,int? supplierId}) async{
    if(!identical(expected.database,db))throw StateError('Product belongs to another company.');
    if(credit&&supplierId==null)throw ArgumentError('Choose a supplier for credit stock purchases.');
    return db.transaction((tx)async{
      final current=await _restockProduct(tx,expected.productId);
      if(!expected._matches(current))throw StateError('Product, prices or stock changed. Refresh before reviewing.');
      _checkRestock(current,addedQuantity,buyingPrice,sellingPrice);
      Map<String,Object?>? supplier;
      if(supplierId!=null){
        final rows=await tx.query('parties',where:"id=? AND kind='supplier'",whereArgs:[supplierId]);
        if(rows.length!=1)throw StateError('Supplier unavailable.');
        supplier=rows.single;
      }
      return RestockReviewSnapshot._(current,addedQuantity,buyingPrice,sellingPrice,credit,supplierId,supplier);
    },exclusive:false);
  }
  Future<int> postRestock(RestockReviewSnapshot review)=>_trade(
    sale:false,credit:review.credit,partyId:review.supplierId,
    lines:[TradeLine(review.before.productId,review.addedQuantity,review.buyingPrice)],restock:review);
  Future<int> trade({required bool sale, required bool credit, int? partyId, required List<TradeLine> lines, TradeReviewSnapshot? review}) =>
    _trade(sale:sale,credit:credit,partyId:partyId,lines:lines,review:review);
  Future<int> _trade({required bool sale, required bool credit, int? partyId, required List<TradeLine> lines, TradeReviewSnapshot? review,RestockReviewSnapshot? restock}) async {
    // Freeze the input before any asynchronous work, so a caller cannot change
    // the quantity or price after validation or during an atomic transaction.
    if(lines.isEmpty||lines.length>1000)throw ArgumentError('Invalid transaction lines');
    final postingLines = List<TradeLine>.unmodifiable(lines);
    if (postingLines.any((l) => l.productId <= 0 || l.qty <= 0 || l.qty > 1000000 || l.price <= 0 || l.price > 999999999)) {
      throw ArgumentError('Invalid transaction lines');
    }
    if (credit && partyId == null) throw ArgumentError('Credit requires a customer or supplier');
    final postingLimit=BigInt.from(9000000000000000);
    final totalExact=postingLines.fold(BigInt.zero,(s,l)=>s+BigInt.from(l.qty)*BigInt.from(l.price));
    if(totalExact>postingLimit)throw ArgumentError('Transaction too large');
    final total=totalExact.toInt();
    if(review!=null&&(!identical(review.database,db)||!review.matches(sale,credit,partyId,postingLines)))throw StateError('Reviewed basket changed. Review again.');
    if(restock!=null&&(!identical(restock.before.database,db)||sale||restock.credit!=credit||restock.supplierId!=partyId||
      postingLines.length!=1||postingLines.single.productId!=restock.before.productId||postingLines.single.qty!=restock.addedQuantity||
      postingLines.single.price!=restock.buyingPrice))throw StateError('Reviewed stock purchase changed.');
    return db.transaction((tx) async {
      if(restock!=null){
        final current=await _restockProduct(tx,restock.before.productId);
        if(!restock.before._matches(current))throw StateError('Product, prices or stock changed. Review again.');
        _checkRestock(current,restock.addedQuantity,restock.buyingPrice,restock.sellingPrice);
      }
      if (partyId != null) {
        final party = await tx.query('parties', where: 'id=? AND kind=?', whereArgs: [partyId, sale ? 'customer':'supplier']);
        if (party.isEmpty) throw StateError('Invalid trading party');
        if(review!=null&&(review.party==null||!sameTradeRow(review.party!,party.single)))throw StateError('Trading party changed. Review again.');
        if(restock!=null&&(restock.supplier==null||!sameTradeRow(restock.supplier!,party.single)))throw StateError('Supplier changed. Review again.');
      }
      if(review!=null){
        for(final expected in review.products.entries){
          final actual=await tx.query('products',where:'id=?',whereArgs:[expected.key]);
          if(actual.length!=1||!sameTradeRow(expected.value,actual.single))throw StateError('Product or stock changed. Review again.');
        }
      }
      final postedAt=DateTime.now().toUtc().toIso8601String();
      final id = await tx.insert('documents', {'kind':sale?'sale':'purchase','party_id':partyId,'created':postedAt,'total':total,'credit':credit?1:0});
      var costTotal = BigInt.zero;
      for (final l in postingLines) {
        final rows = await tx.query('products', where:'id=?',whereArgs:[l.productId]);
        if (rows.isEmpty) throw StateError('Product missing');
        final row = rows.single;
        final qty=BigInt.from(row['qty'] as int),value=BigInt.from(row['stock_value'] as int),units=BigInt.from(l.qty);
        if(!validStock(qty,value))throw StateError('Stock does not reconcile: ${row['name']}');
        if(sale&&qty<units)throw StateError('Insufficient stock: ${row['name']}');
        final cost=sale?value*units~/qty:units*BigInt.from(l.price);
        final newQty=qty+(sale?-units:units),newValue=value+(sale?-cost:cost);
        if(!validStock(newQty,newValue))throw StateError('Stock limit exceeded');
        costTotal+=cost;
        // A sale may consume several high-value products even when its
        // selling total is small. The journal must satisfy the same per-entry
        // limit as restore validation. Reject before committing any rows.
        if(costTotal>postingLimit)throw StateError('Transaction cost exceeds supported posting limit.');
        await tx.update('products', {'qty':newQty.toInt(),'stock_value':newValue.toInt()},where:'id=?',whereArgs:[l.productId]);
        await tx.insert('document_lines',{'document_id':id,'product_id':l.productId,'qty':l.qty,'unit_price':l.price,'cost':cost.toInt()});
      }
      Future<void> entry(String account,int debit,int credit) async {
        if (debit==0 && credit==0) return;
        await tx.insert('journal',{'document_id':id,'account':account,'debit':debit,'credit':credit});
      }
      if (sale) {
        await entry(credit?'1100':'1000',total,0);
        await entry('4000',0,total);
        await entry('5000',costTotal.toInt(),0);
        await entry('1200',0,costTotal.toInt());
      } else {
        await entry('1200',total,0);
        await entry(credit?'2000':'1000',0,total);
      }
      if(restock!=null){
        final before=restock.before,productId=before.productId;
        final sellingChanged=restock.sellingPrice!=before.sellingPrice;
        final buyingChanged=restock.buyingPrice!=before.buyingPrice;
        if(sellingChanged){
          if(await productHasPostedSale(tx,productId))throw StateError('Selling price is locked after a posted sale.');
          if(await tx.update('products',{'price':restock.sellingPrice},where:'id=?',whereArgs:[productId])!=1)throw StateError('Product unavailable.');
        }
        if(buyingChanged){
          await tx.insert('product_reference_prices',{'id':productId,'buying_price':restock.buyingPrice},conflictAlgorithm:ConflictAlgorithm.replace);
        }
        if(sellingChanged||buyingChanged){
          if(before._dates==null){
            await tx.insert('product_dates',{'id':productId,'created_at':null,'updated_at':postedAt});
          }else if(await tx.update('product_dates',{'updated_at':postedAt},where:'id=?',whereArgs:[productId])!=1){
            throw StateError('Product dates changed.');
          }
        }
      }
      return id;
    });
  }
  Future<List<Map<String,Object?>>> tradeDocuments(bool sale)=>db.rawQuery("""
    SELECT d.*,p.name AS party_name,c.original_id AS reverses_id,r.id AS reversed_by,original.created AS reverses_date,correction.created AS reversed_by_date
    FROM documents d LEFT JOIN parties p ON p.id=d.party_id
    LEFT JOIN trade_reversals c ON c.id=d.id
    LEFT JOIN trade_reversals r ON r.original_id=d.id
    LEFT JOIN documents original ON original.id=c.original_id
    LEFT JOIN documents correction ON correction.id=r.id
    WHERE d.kind IN (?,?) ORDER BY julianday(d.created) DESC,d.id DESC
  """,[sale?'sale':'purchase',sale?'sale_reversal':'purchase_reversal']);

  Future<int> reverseTrade({required int originalId,required bool sale,required bool credit,required int? partyId,required int expectedAmount,required String reason}) async {
    final note=reason.trim();
    if(originalId<=0||expectedAmount<=0||expectedAmount>9000000000000000||note.isEmpty||note.length>250)throw ArgumentError('A verified amount and correction reason are required');
    return db.transaction((tx) async {
      final original=await tx.query('documents',where:'id=? AND kind=?',whereArgs:[originalId,sale?'sale':'purchase']);
      if(original.length!=1||original.single['total']!=expectedAmount||original.single['party_id']!=partyId||original.single['credit']!=(credit?1:0))throw StateError('Original transaction changed or is invalid');
      if((await tx.query('trade_reversals',where:'original_id=?',whereArgs:[originalId])).isNotEmpty)throw StateError('Transaction already reversed');
      if(credit&&partyId==null)throw StateError('Credit party missing');
      if(partyId!=null&&(await tx.query('parties',where:'id=? AND kind=?',whereArgs:[partyId,sale?'customer':'supplier'])).isEmpty)throw StateError('Trading party missing');
      if(credit){
        final rows=await tx.query('documents',where:'party_id=? AND credit=1',whereArgs:[partyId],orderBy:'id');
        var balance=BigInt.zero;
        for(final r in rows){balance+=partyBalanceChange(r,sale);if(balance<BigInt.zero)throw StateError('Party balance does not reconcile');}
        if(balance<BigInt.from(expectedAmount))throw StateError('Outstanding balance is too low. Reconcile actual settlements first.');
      }
      final lines=await tx.query('document_lines',where:'document_id=?',whereArgs:[originalId],orderBy:'id');
      if(lines.isEmpty||lines.length>1000)throw StateError('Original transaction lines are missing or invalid');
      final quantities=<int,BigInt>{},costs=<int,BigInt>{};
      var total=BigInt.zero,costTotal=BigInt.zero;
      for(final line in lines){
        final product=line['product_id'] as int,qty=line['qty'] as int,price=line['unit_price'] as int,cost=line['cost'] as int;
        if(qty<=0||qty>1000000||price<=0||price>999999999||cost<0||cost>9000000000000000||!sale&&BigInt.from(cost)!=BigInt.from(qty)*BigInt.from(price))throw StateError('Original transaction lines do not reconcile');
        total+=BigInt.from(qty)*BigInt.from(price);costTotal+=BigInt.from(cost);
        quantities[product]=(quantities[product]??BigInt.zero)+BigInt.from(qty);
        costs[product]=(costs[product]??BigInt.zero)+BigInt.from(cost);
      }
      if(total!=BigInt.from(expectedAmount))throw StateError('Original transaction total does not reconcile');
      final expected=tradeJournal(sale,credit,total,costTotal);
      final entries=await tx.query('journal',where:'document_id=?',whereArgs:[originalId]);
      if(!exactJournal(entries,expected))throw StateError('Original journal does not reconcile');
      final changes=<int,(int,int)>{};
      for(final product in quantities.keys){
        // Strict latest-touch: never rewrite subsequent moving-average costs.
        final later=await tx.rawQuery("""
          SELECT 1 FROM document_lines WHERE product_id=? AND document_id>?
          UNION ALL SELECT 1 FROM stock_counts WHERE product_id=? AND id>?
          UNION ALL SELECT 1 FROM opening_stock WHERE product_id=? AND id>?
          UNION ALL SELECT 1 FROM trade_reversals r JOIN document_lines l ON l.document_id=r.original_id WHERE l.product_id=? AND r.id>?
          LIMIT 1
        """,[product,originalId,product,originalId,product,originalId,product,originalId]);
        if(later.isNotEmpty)throw StateError('Later stock activity exists. A full reversal would change historical stock costing.');
        final rows=await tx.query('products',where:'id=?',whereArgs:[product]);
        if(rows.length!=1)throw StateError('Product missing');
        final beforeQty=BigInt.from(rows.single['qty'] as int),beforeValue=BigInt.from(rows.single['stock_value'] as int);
        final q=quantities[product]!,v=costs[product]!;
        final afterQty=beforeQty+(sale?q:-q),afterValue=beforeValue+(sale?v:-v);
        if(!validStock(beforeQty,beforeValue)||!validStock(afterQty,afterValue))throw StateError('Stock does not reconcile');
        changes[product]=(afterQty.toInt(),afterValue.toInt());
      }
      final id=await tx.insert('documents',{'kind':sale?'sale_reversal':'purchase_reversal','party_id':partyId,'created':DateTime.now().toUtc().toIso8601String(),'total':expectedAmount,'credit':credit?1:0,'memo':note});
      await tx.insert('trade_reversals',{'id':id,'original_id':originalId});
      for(final entry in entries){
        await tx.insert('journal',{'document_id':id,'account':entry['account'],'debit':entry['credit'],'credit':entry['debit']});
      }
      for(final change in changes.entries){
        await tx.update('products',{'qty':change.value.$1,'stock_value':change.value.$2},where:'id=?',whereArgs:[change.key]);
      }
      return id;
    });
  }
  Future<List<CustomExpenseAccount>> activeCashExpenses() async => db.transaction((tx)async=>(await readCustomExpenses(tx)).where((a)=>!a.archived).toList(growable:false),exclusive:false);
  static String _cashNote(int amount,String memo){
    final note=memo.trim();
    if(amount<=0||amount>999999999||note.isEmpty||note.length>250)throw ArgumentError('Enter a positive amount and a description (1–250 characters)');
    return note;
  }
  static Future<CustomExpenseAccount?> _activeExpense(DatabaseExecutor tx,CashOperation operation,String code)async{
    if(code=='6000')return null;
    if(operation!=CashOperation.expense)throw ArgumentError('Only operating expenses can use a custom expense account.');
    final custom=(await readCustomExpenses(tx)).where((a)=>a.code==code&&!a.archived).toList();
    if(custom.length!=1)throw StateError('Expense account is archived or unavailable.');
    return custom.single;
  }
  Future<CashPostingReview> reviewCash({required CashOperation operation,required int amount,required String memo,String expenseAccount='6000',CustomExpenseAccount? expectedExpense})async{
    final note=_cashNote(amount,memo),date=DateTime.now().toUtc();
    return db.transaction((tx)async{
      final company=await tx.query('company',limit:2),latest=await tx.query('documents',orderBy:'id DESC',limit:1);
      if(company.length!=1)throw StateError('Set up a company first.');
      final custom=await _activeExpense(tx,operation,expenseAccount);
      if(expectedExpense!=null&&(custom==null||!sameCustomExpenses([custom],[expectedExpense])))throw StateError('Expense selected in the form changed. Review again.');
      return CashPostingReview._(this,operation,amount,note,expenseAccount,custom,date,company.single,latest);
    },exclusive:false);
  }
  Future<int> recordCash({required CashOperation operation,required int amount,required String memo,String expenseAccount='6000'})=>_postCash(operation:operation,amount:amount,memo:memo,expenseAccount:expenseAccount,date:DateTime.now().toUtc());
  Future<int> _postCash({required CashOperation operation,required int amount,required String memo,required String expenseAccount,required DateTime date,CustomExpenseAccount? expectedCustom,bool reviewed=false,Map<String,Object?>? reviewedCompany,List<Map<String,Object?>>? reviewedLatest})async{
    final note=_cashNote(amount,memo);
    return db.transaction((tx)async{
      final custom=await _activeExpense(tx,operation,expenseAccount);
      if(reviewed){
        bool same(Map<String,Object?> a,Map<String,Object?> b)=>a.length==b.length&&a.entries.every((e)=>b.containsKey(e.key)&&b[e.key]==e.value);
        final company=await tx.query('company',limit:2),latest=await tx.query('documents',orderBy:'id DESC',limit:1);
        if(company.length!=1||reviewedCompany==null||reviewedLatest==null||!same(company.single,reviewedCompany)||latest.length!=reviewedLatest.length||latest.isNotEmpty&&!same(latest.single,reviewedLatest.single))throw StateError('Company or posting history changed. Review again.');
      }
      if(reviewed&&(custom!=null||expectedCustom!=null)&&(custom==null||expectedCustom==null||!sameCustomExpenses([custom],[expectedCustom])))throw StateError('Expense account changed. Review again.');
      final (kind,debit,credit)=switch(operation){
        CashOperation.ownerContribution=>('capital','1000','3000'),
        CashOperation.ownerWithdrawal=>('drawing','3100','1000'),
        CashOperation.expense=>('expense',expenseAccount,'1000'),
      };
      final id=await tx.insert('documents',{'kind':kind,'created':date.toUtc().toIso8601String(),'total':amount,'credit':0,'memo':note});
      await tx.insert('journal',{'document_id':id,'account':debit,'debit':amount,'credit':0});
      await tx.insert('journal',{'document_id':id,'account':credit,'debit':0,'credit':amount});
      return id;
    });
  }
  Future<int> reverseCash({required int originalId,required String reason,Map<String,Object?>? expectedOriginal}) async {
    final note=reason.trim(),review=expectedOriginal==null?null:Map<String,Object?>.unmodifiable(expectedOriginal);
    if(originalId<=0||note.isEmpty||note.length>250)throw ArgumentError('A correction reason is required (1–250 characters)');
    return db.transaction((tx)async{
      final originals=await tx.query('documents',where:"id=? AND kind IN ('capital','drawing','expense')",whereArgs:[originalId]);
      if(originals.length!=1)throw StateError('Only an original cash movement can be reversed');
      if((await tx.query('cash_reversals',where:'original_id=?',whereArgs:[originalId])).isNotEmpty)throw StateError('Movement already reversed');
      final original=originals.single,amount=original['total'] as int;
      final entries=await tx.query('journal',where:'document_id=?',whereArgs:[originalId]);
      final custom=await readCustomExpenses(tx);
      final (debit,credit)=cashPostingAccounts(original,entries,{for(final a in custom)a.code});
      if(review!=null&&(['id','kind','created','memo','total'].any((key)=>review[key]!=original[key])||original['kind']=='expense'&&(review['expense_account']!=debit||review['expense_name']!=(debit=='6000'?'General operating expenses':custom.singleWhere((a)=>a.code==debit).name))))throw StateError('Original movement changed. Review again.');
      final reversalId=await tx.insert('documents',{'kind':'cash_reversal','created':DateTime.now().toUtc().toIso8601String(),'total':amount,'credit':0,'memo':note});
      await tx.insert('cash_reversals',{'id':reversalId,'original_id':originalId});
      await tx.insert('journal',{'document_id':reversalId,'account':debit,'debit':0,'credit':amount});
      await tx.insert('journal',{'document_id':reversalId,'account':credit,'debit':amount,'credit':0});
      return reversalId;
    });
  }
  Future<int> recordStockCount({required int productId,required int expectedQty,required int expectedValue,required int countedQty,required int addedUnitCost,required String reason}) async {
    final note=reason.trim();
    if(note.isEmpty||note.length>250)throw ArgumentError('A stock count reason is required (1–250 characters)');
    final plan=StockCountPlan(beforeQty:expectedQty,beforeValue:expectedValue,afterQty:countedQty,addedUnitCost:addedUnitCost);
    return db.transaction((tx)async{
      final rows=await tx.query('products',where:'id=?',whereArgs:[productId]);
      if(rows.length!=1||rows.single['qty']!=expectedQty||rows.single['stock_value']!=expectedValue)throw StateError('Stock changed. Refresh the count before posting.');
      final delta=plan.valueChange,amount=delta.abs();
      final id=await tx.insert('documents',{'kind':'stock_count','created':DateTime.now().toUtc().toIso8601String(),'total':amount,'credit':0,'memo':note});
      await tx.insert('stock_counts',{'id':id,'product_id':productId,'before_qty':expectedQty,'after_qty':countedQty,'before_value':expectedValue,'after_value':plan.afterValue,'added_unit_cost':addedUnitCost});
      await tx.update('products',{'qty':countedQty,'stock_value':plan.afterValue},where:'id=?',whereArgs:[productId]);
      if(delta!=0){
        await tx.insert('journal',{'document_id':id,'account':'1200','debit':delta>0?amount:0,'credit':delta<0?amount:0});
        await tx.insert('journal',{'document_id':id,'account':'6100','debit':delta<0?amount:0,'credit':delta>0?amount:0});
      }
      return id;
    });
  }
  Future<List<Map<String,Object?>>> stockCounts(int productId)=>db.rawQuery('SELECT s.*,d.created,d.memo FROM stock_counts s JOIN documents d ON d.id=s.id WHERE s.product_id=? ORDER BY s.id DESC',[productId]);
  Future<List<Map<String,Object?>>> cashOperations()=>db.transaction((tx)async{
    final names=chartNames(await readCustomExpenses(tx));
    final rows=await tx.rawQuery("""
      SELECT d.*, reversal.original_id AS reverses_id, corrected.id AS reversed_by,
      original.kind AS original_kind,original.created AS original_date,correction.created AS reversal_date,
      CASE WHEN d.kind='expense' OR original.kind='expense' THEN
      (SELECT j.account FROM journal j WHERE j.document_id=COALESCE(reversal.original_id,d.id) AND j.debit>0 LIMIT 1) END AS expense_account
      FROM documents d
      LEFT JOIN cash_reversals reversal ON reversal.id=d.id
      LEFT JOIN cash_reversals corrected ON corrected.original_id=d.id
      LEFT JOIN documents original ON original.id=reversal.original_id
      LEFT JOIN documents correction ON correction.id=corrected.id
      WHERE d.kind IN ('capital','drawing','expense','cash_reversal')
      ORDER BY julianday(d.created) DESC,d.id DESC
    """);
    return [for(final r in rows){...r,'expense_name':r['expense_account']=='6000'?'General operating expenses':names[r['expense_account']]}];
  },exclusive:false);
  Future<List<Map<String,Object?>>> partySummaries(bool customer)=>db.transaction((tx) async {
    final parties=await tx.query('parties',where:'kind=?',whereArgs:[customer?'customer':'supplier'],orderBy:'name,id');
    final documents=await tx.rawQuery("SELECT d.party_id,d.kind,d.total,d.credit,d.created FROM documents d JOIN parties p ON p.id=d.party_id WHERE p.kind=? ORDER BY d.id",[customer?'customer':'supplier']);
    final balances=<int,BigInt>{},unknown=<int>{},latest=<int,String>{};
    for(final doc in documents){
      final id=doc['party_id'] as int;
      final at=doc['created'];
      if(at is String&&DateTime.tryParse(at)!=null){
        final previous=latest[id];
        if(previous==null||DateTime.parse(at).isAfter(DateTime.parse(previous)))latest[id]=at;
      }
      if(doc['credit']!=1||unknown.contains(id))continue;
      try{
        final amount=(balances[id]??BigInt.zero)+partyBalanceChange(doc,customer);
        if(amount<BigInt.zero)throw StateError('Negative outstanding');
        balances[id]=amount;
      }catch(_){unknown.add(id);}
    }
    return parties.map((p){final id=p['id'] as int;return <String,Object?>{
      ...p,'outstanding':unknown.contains(id)?null:balances[id]??BigInt.zero,'last_activity':latest[id],
    };}).toList(growable:false);
  },exclusive:false);
  Future<List<Map<String,Object?>>> statement(int partyId) => db.rawQuery("""
    SELECT d.*, COALESCE(correction.original_id,tc.original_id) AS reverses_id, COALESCE(corrected.id,tr.id) AS reversed_by, original.created AS reverses_date, reversal.created AS reversed_by_date
    FROM documents d
    LEFT JOIN settlement_reversals correction ON correction.id=d.id
    LEFT JOIN settlement_reversals corrected ON corrected.original_id=d.id
    LEFT JOIN trade_reversals tc ON tc.id=d.id
    LEFT JOIN trade_reversals tr ON tr.original_id=d.id
    LEFT JOIN documents original ON original.id=COALESCE(correction.original_id,tc.original_id)
    LEFT JOIN documents reversal ON reversal.id=COALESCE(corrected.id,tr.id)
    WHERE d.party_id=? AND d.credit=1 ORDER BY d.id
  """,[partyId]);
  Future<int> reverseSettlement({required int partyId,required int originalId,required int expectedAmount,required String reason}) async {
    final note=reason.trim();
    if(partyId<=0||originalId<=0||expectedAmount<=0||expectedAmount>999999999||note.isEmpty||note.length>250)throw ArgumentError('A verified amount and correction reason are required');
    return db.transaction((tx)async{
      final parties=await tx.query('parties',where:'id=?',whereArgs:[partyId]);
      if(parties.length!=1||!['customer','supplier'].contains(parties.single['kind']))throw StateError('Trading party missing');
      final customer=parties.single['kind']=='customer',kind=customer?'receipt':'payment';
      final originals=await tx.query('documents',where:'id=? AND party_id=? AND kind=? AND credit=1',whereArgs:[originalId,partyId,kind]);
      if(originals.length!=1||originals.single['total']!=expectedAmount)throw StateError('Original settlement changed or is invalid');
      if((await tx.query('settlement_reversals',where:'original_id=?',whereArgs:[originalId])).isNotEmpty)throw StateError('Settlement already reversed');
      final journal=await tx.query('journal',where:'document_id=?',whereArgs:[originalId]);
      final debit=customer?'1000':'2000',credit=customer?'1100':'1000';
      if(journal.length!=2||
        !journal.any((r)=>r['account']==debit&&r['debit']==expectedAmount&&r['credit']==0)||
        !journal.any((r)=>r['account']==credit&&r['debit']==0&&r['credit']==expectedAmount))throw StateError('Original journal does not reconcile');
      final rows=await tx.query('documents',where:'party_id=? AND credit=1',whereArgs:[partyId],orderBy:'id');
      var outstanding=BigInt.zero;
      for(final r in rows){outstanding+=partyBalanceChange(r,customer);if(outstanding<BigInt.zero)throw StateError('Party balance does not reconcile');}
      final id=await tx.insert('documents',{'kind':customer?'receipt_reversal':'payment_reversal','party_id':partyId,'created':DateTime.now().toUtc().toIso8601String(),'total':expectedAmount,'credit':1,'memo':note});
      await tx.insert('settlement_reversals',{'id':id,'original_id':originalId});
      await tx.insert('journal',{'document_id':id,'account':credit,'debit':expectedAmount,'credit':0});
      await tx.insert('journal',{'document_id':id,'account':debit,'debit':0,'credit':expectedAmount});
      return id;
    });
  }
  Future<int> settle({required int partyId,required int amount}) async {
    if(amount<=0 || amount>999999999) throw ArgumentError('Invalid payment');
    return db.transaction((tx) async {
      final party=(await tx.query('parties',where:'id=?',whereArgs:[partyId])).single;
      final customer=party['kind']=='customer';
      final paymentKind=customer?'receipt':'payment';
      final rows=await tx.query('documents',where:'party_id=? AND credit=1',whereArgs:[partyId]);
      final outstanding=rows.fold<BigInt>(BigInt.zero,(s,r)=>s+partyBalanceChange(r,customer));
      if(BigInt.from(amount)>outstanding)throw StateError('Payment exceeds outstanding balance');
      final id=await tx.insert('documents',{'kind':paymentKind,'party_id':partyId,'created':DateTime.now().toUtc().toIso8601String(),'total':amount,'credit':1});
      await tx.insert('journal',{'document_id':id,'account':customer?'1000':'2000','debit':amount,'credit':0});
      await tx.insert('journal',{'document_id':id,'account':customer?'1100':'1000','debit':0,'credit':amount});
      return id;
    });
  }
  Future<List<Map<String,Object?>>> balances() => db.rawQuery('SELECT account, SUM(debit) AS debit, SUM(credit) AS credit FROM journal GROUP BY account ORDER BY account');
}
