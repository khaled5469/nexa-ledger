import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'ledger.dart';
import 'statement.dart';
import 'invoice.dart';
import 'stock_count.dart';
import 'master_data.dart';
import 'catalog.dart';
import 'product_editor.dart';
import 'record_dates.dart';

/// Local text filtering never mutates, renumbers or reorders posted records.
List<Map<String,Object?>> searchBusinessRows(List<Map<String,Object?>> rows,String query,{required bool inventory,required bool trade,bool outOfStock=false,bool lowStockOnly=false}) {
  final tokens=query.trim().toLowerCase().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty);
  return rows.where((r){
    if(inventory&&outOfStock&&r['qty']!=0)return false;
    if(inventory&&lowStockOnly&&!isLowStock(r))return false;
    final fields=inventory?[r['name'],r['sku'],r['barcode'],r['brand'],r['category'],r['unit'],r['description'],r['created_at'],r['updated_at'],recordDate(r['created_at']),recordDate(r['updated_at'])]:trade?[r['id'],'#${r['id']}',r['created'],recordDate(r['created']),r['party_name'],r['kind'],r['memo'],r['reverses_id'],r['reversed_by'],r['credit']==1?'credit':'cash']:[r['name'],r['phone']];
    final haystack=fields.where((f)=>f!=null).join(' ').toLowerCase();
    return tokens.every(haystack.contains);
  }).toList(growable:false);
}

class BusinessPage extends StatefulWidget {
  const BusinessPage({super.key,required this.db,required this.module});
  final Database db;
  final String module;
  @override
  State<BusinessPage> createState()=>_BusinessPageState();
}
class _BusinessPageState extends State<BusinessPage> {
  bool get sale=>widget.module!='Purchases';
  bool get trade=>['Point of Sale','Sales','Purchases'].contains(widget.module);
  bool get inventory=>widget.module=='Inventory';
  bool get accounting=>widget.module=='Accounting';
  String get kind=>widget.module=='Customers'?'customer':'supplier';
  List<Map<String,Object?>> rows=[],products=[],parties=[];
  final cart=<TradeLine>[];
  bool credit=false,busy=false,outOfStock=false,lowStockOnly=false;
  final search=TextEditingController();
  int? party,product;
  final name=TextEditingController(),code=TextEditingController(),price=TextEditingController(),qty=TextEditingController(text:'1');
  @override
  void initState(){super.initState();load();}
  @override
  void dispose(){name.dispose();code.dispose();price.dispose();qty.dispose();search.dispose();super.dispose();}
  Future<void> load() async {
    try {
      final data=accounting?await Ledger(widget.db).balances():inventory?await ProductCatalog(widget.db).load():trade?await Ledger(widget.db).tradeDocuments(sale):await widget.db.query('parties',where:'kind=?',whereArgs:[kind],orderBy:'name');
      final p=await widget.db.query('products',orderBy:'name');
      final a=await widget.db.query('parties',where:'kind=?',whereArgs:[sale?'customer':'supplier'],orderBy:'name');
      if(mounted)setState((){rows=data;products=p;parties=a;});
    }catch(e){message(e.toString());}
  }
  void message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  Future<void> save() async {
    if(busy)return;
    if(inventory){await openProductEditor();return;}
    setState(()=>busy=true);
    try{
      if(trade){
        await Ledger(widget.db).trade(sale:sale,credit:credit,partyId:party,lines:List.of(cart));
        if(mounted)setState((){cart.clear();});
        message(sale?'Sale posted.':'Purchase posted.');
      }else{
        final master=MasterData(widget.db);
        await master.addParty(kind,name.text,code.text);
        name.clear();code.clear();price.clear();
        message('Saved');
      }
      await load();
    }catch(e){message(e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> editMaster(Map<String,Object?> row) async {
    if(busy)return;
    if(inventory){await openProductEditor(row);return;}
    setState(()=>busy=true);
    try {
      final master=MasterData(widget.db);
      final changed=await showMasterEditor(context,title:'Edit ${kind}',initialName:row['name'] as String,
        initialCode:row['phone'] as String,
        note:'Only contact details change. Existing statements and transactions stay linked; document previews use current names.',
        save:(name,code,price)=>master.editParty(row,name,code));
      await load();
      if(changed==true)message('Details saved.');
    }finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> openProductEditor([Map<String,Object?>? row]) async {
    if(busy)return;
    setState(()=>busy=true);
    try{
      final result=await Navigator.of(context).push<bool>(MaterialPageRoute(builder:(_)=>ProductEditorPage(db:widget.db,initial:row)));
      await load();
      if(result==true)message(row==null?'Product added.':'Details saved.');
    }finally{if(mounted)setState(()=>busy=false);}
  }
  Widget productCard(Map<String,Object?> r){
    final details=ProductDetails.fromRow(r),colors=Theme.of(context).colorScheme;
    final stock=r['qty'] as int, low=isLowStock(r);
    return Card(margin:const EdgeInsets.only(top:10),child:ListTile(
      contentPadding:const EdgeInsets.fromLTRB(14,10,8,10),
      leading:CircleAvatar(backgroundColor:colors.primaryContainer,foregroundColor:colors.onPrimaryContainer,child:const Icon(Icons.inventory_2_outlined)),
      title:Text(r['name'].toString(),style:Theme.of(context).textTheme.titleMedium),
      subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text([r['sku'],if(details.category.isNotEmpty)details.category,if(details.brand.isNotEmpty)details.brand].join(' · ')),
        const SizedBox(height:5),
        Text('${money(r['price'] as int)} / ${details.unit}',style:Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight:FontWeight.w600)),
        Text(stock==0?'Out of stock':low?'Low stock · $stock ${details.unit}':'In stock · $stock ${details.unit}',style:TextStyle(color:stock==0||low?colors.error:colors.primary)),
        Text('Book value ${money(r['stock_value'] as int)}',style:Theme.of(context).textTheme.bodySmall),
        Text(r['updated_at']==null?'Details date not recorded':'Details updated ${recordDate(r['updated_at'])}',style:Theme.of(context).textTheme.bodySmall),
      ]),
      trailing:masterEditButton(r),
      onTap:busy?null:()async{await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StockCountPage(ledger:Ledger(widget.db),productId:r['id'] as int)));if(mounted)await load();},
    ));
  }
  Widget masterEditButton(Map<String,Object?> row)=>IconButton(key:ValueKey("edit-master-${row['id']}"),tooltip:inventory?'Edit product details':'Edit contact details',icon:const Icon(Icons.edit_outlined),onPressed:busy?null:()=>editMaster(row));
  Future<void> reverseTrade(Map<String,Object?> row) async {
    if(busy||row['kind']!=(sale?'sale':'purchase')||row['reversed_by']!=null)return;
    final id=row['id'] as int,amount=row['total'] as int;
    var reason='';
    final form=GlobalKey<FormState>();
    setState(()=>busy=true);
    try{
      final note=await showDialog<String>(context:context,builder:(context)=>AlertDialog(
        scrollable:true,title:Text('Reverse ${sale?'sale':'purchase'}?'),
        content:Form(key:form,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text("${recordDate(row['created'])} · ${money(amount)}\n${row['party_name']??'No named party'} · ${row['credit']==1?'Credit':'Cash'}\n\nThis posts the full opposite transaction with the original stock cost. The original stays in history. Later stock activity blocks reversal. A credit reversal must not make outstanding negative; receipts/payments are not allocated to individual invoices. Use only for an incorrect posting or actual full reversal. No money is transferred."),
          TextFormField(key:const Key('trade-correction-reason'),maxLength:250,onChanged:(v)=>reason=v,decoration:const InputDecoration(labelText:'Correction reason'),validator:(v)=>v==null||v.trim().isEmpty?'Reason required':null),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
          FilledButton(onPressed:(){if(form.currentState!.validate())Navigator.pop(context,reason.trim());},child:const Text('Post reversal')),
        ],
      ));
      if(note==null||!mounted)return;
      await Ledger(widget.db).reverseTrade(originalId:id,sale:sale,credit:row['credit']==1,partyId:row['party_id'] as int?,expectedAmount:amount,reason:note);
      await load();
      message('Reversal posted.');
    }on StateError catch(e){
      await load();message('${e.message} No records changed.');
    }catch(_){
      await load();message('Could not reverse transaction. No records changed.');
    }finally{if(mounted)setState(()=>busy=false);}
  }
  Widget postedTrade(Map<String,Object?> row){
    final reversed=row['reversed_by']!=null,isReversal=row['reverses_id']!=null;
    final label=isReversal?'Reversal':sale?'Sale':'Purchase';
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text("$label · ${money(row['total'] as int)}",style:Theme.of(context).textTheme.titleMedium),
      Text(recordDate(row['created']),style:Theme.of(context).textTheme.titleSmall),
      Text("${row['credit']==1?'Credit':'Cash'}${row['party_name']!=null?' · ${row['party_name']}':''}"),
      if(reversed)Text("Reversed on ${recordDate(row['reversed_by_date'])}"),
      if(isReversal)Text("Reverses posting on ${recordDate(row['reverses_date'])} · ${row['memo']}"),
      if(!reversed&&!isReversal)...[
        OutlinedButton(key:ValueKey("review-${sale?"invoice":"purchase"}-${row['id']}"),onPressed:busy?null:()async{await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>InvoicePage(db:widget.db,id:row['id'] as int,sale:sale)));if(mounted)await load();},child:Text(sale?'Review invoice':'Review purchase record')),
        OutlinedButton(key:ValueKey("reverse-trade-${row['id']}"),onPressed:busy?null:()=>reverseTrade(row),child:const Text('Reverse transaction')),
      ],
    ])));
  }
  void addLine(){
    try{
      if(product==null)throw ArgumentError('Select product');
      final n=int.parse(qty.text);
      final cents=parseMoney(price.text);
      if(n<=0||n>1000000||cents<=0||cents>999999999)throw ArgumentError('Invalid quantity or price');
      setState(()=>cart.add(TradeLine(product!,n,cents)));
    }catch(e){message(e.toString());}
  }
  Widget field(TextEditingController c,String label,{bool numeric=false})=>Padding(padding:const EdgeInsets.only(bottom:8),child:TextField(controller:c,enabled:!busy,keyboardType:numeric?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())));
  String productName(int id)=>products.firstWhere((p)=>p['id']==id,orElse:()=>{'name':'Unknown'})['name'].toString();
  @override
  Widget build(BuildContext context){
    final visibleRows=accounting?rows:searchBusinessRows(rows,search.text,inventory:inventory,trade:trade,outOfStock:outOfStock,lowStockOnly:lowStockOnly);
    return Scaffold(appBar:AppBar(title:Text(widget.module)),body:ListView(padding:const EdgeInsets.all(16),children:[
    if(trade)...[
      DropdownButtonFormField<int>(value:party,isExpanded:true,decoration:InputDecoration(labelText:sale?'Customer (optional for cash)':'Supplier (optional for cash)'),items:[const DropdownMenuItem<int>(value:null,child:Text('None')),for(final p in parties)DropdownMenuItem<int>(value:p['id'] as int,child:Text(p['name'].toString()))],onChanged:busy?null:(v)=>setState(()=>party=v)),
      SwitchListTile(title:const Text('Credit transaction'),value:credit,onChanged:busy?null:(v)=>setState(()=>credit=v)),
      DropdownButtonFormField<int>(value:product,isExpanded:true,decoration:const InputDecoration(labelText:'Product'),items:[for(final p in products)DropdownMenuItem<int>(value:p['id'] as int,child:Text("${p['name']} · stock ${p['qty']}"))],onChanged:busy?null:(v){setState(()=>product=v);if(v!=null&&sale){price.text=priceInput(products.firstWhere((p)=>p['id']==v)['price'] as int);}}),
      field(qty,'Quantity (whole units)',numeric:true),field(price,'Unit price (RM)',numeric:true),
      OutlinedButton(onPressed:busy?null:addLine,child:const Text('Add line')),
      for(var i=0;i<cart.length;i++)ListTile(title:Text(productName(cart[i].productId)),subtitle:Text('${cart[i].qty} × ${money(cart[i].price)}'),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:busy?null:()=>setState(()=>cart.removeAt(i)))),
      Text('Total: ${money(cart.fold<int>(0,(s,l)=>s+l.qty*l.price))}',style:Theme.of(context).textTheme.titleLarge),
      FilledButton(onPressed:busy||cart.isEmpty?null:save,child:const Text('Post transaction')),
      const Divider(),const Text('Posted transactions'),
    ]else if(inventory)...[
      Text('Product catalogue',style:Theme.of(context).textTheme.headlineSmall),
      const Text('Product details are dated when saved.'),
      const SizedBox(height:12),
      FilledButton.icon(onPressed:busy?null:()=>openProductEditor(),icon:const Icon(Icons.add),label:const Text('Add product')),
      const SizedBox(height:12),
      const Text('Tap a product for stock count; pencil edits details.'),
      const SizedBox(height:8),
    ]else if(!accounting)...[
      field(name,'Name'),field(code,'Phone'),
      FilledButton(onPressed:busy?null:save,child:const Text('Add record')),const Divider(),
      const Text('Tap contact for statement; pencil edits contact details.'),
    ]else ...[
      const Text('Chart of accounts'),
      for(final a in accounts.entries)ListTile(title:Text('${a.key} · ${a.value}')),
      const Divider(),const Text('Posted ledger balances'),
    ],
    if(!accounting)...[
      TextField(key:const Key('record-search'),controller:search,onChanged:(_)=>setState((){}),decoration:InputDecoration(labelText:inventory?'Search name, SKU, barcode or date':trade?'Search document, date or party':'Search name or phone',prefixIcon:const Icon(Icons.search),suffixIcon:search.text.isEmpty?null:IconButton(tooltip:'Clear search',icon:const Icon(Icons.clear),onPressed:()=>setState(()=>search.clear())),border:const OutlineInputBorder())),
      if(inventory)SwitchListTile(title:const Text('Out of stock only'),value:outOfStock,onChanged:(v)=>setState((){outOfStock=v;if(v)lowStockOnly=false;})),
      if(inventory)SwitchListTile(title:const Text('Low stock only'),value:lowStockOnly,onChanged:(v)=>setState((){lowStockOnly=v;if(v)outOfStock=false;})),
      if(visibleRows.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No matching records')),
    ],
    for(final r in visibleRows)
      if(accounting)ListTile(title:Text(accounts[r['account']]??r['account'].toString()),subtitle:Text('Debit ${money(r['debit'] as int)} · Credit ${money(r['credit'] as int)}'))
      else if(trade)postedTrade(r)
      else if(inventory)productCard(r)
      else ListTile(title:Text(r['name'].toString()),subtitle:Text(r['phone'].toString()),trailing:masterEditButton(r),onTap:busy?null:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StatementPage(ledger:Ledger(widget.db),partyId:r['id'] as int,name:r['name'].toString(),customer:kind=='customer')))),
  ]));
  }
}
