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
import 'workspace_ui.dart';
import 'trade_picker.dart';
import 'report_data.dart';
import 'inventory_grid.dart';

/// Local text filtering never mutates, renumbers or reorders posted records.
List<Map<String,Object?>> searchBusinessRows(List<Map<String,Object?>> rows,String query,{required bool inventory,required bool trade,bool outOfStock=false,bool lowStockOnly=false,bool inStockOnly=false,String tradeFilter="All"}) {
  final tokens=query.trim().toLowerCase().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty);
  return rows.where((r){
    if(inventory&&outOfStock&&r['qty']!=0)return false;
    if(inventory&&lowStockOnly&&!isLowStock(r))return false;
    if(inventory&&inStockOnly&&((r['qty'] as int? ?? 0)<=0))return false;
    if(trade&&tradeFilter=='Cash'&&r['credit']!=0)return false;
    if(trade&&tradeFilter=='Credit'&&r['credit']!=1)return false;
    if(trade&&tradeFilter=='Reversed'&&r['reversed_by']==null&&r['reverses_id']==null)return false;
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
  bool get saleHistory=>widget.module=='Sales';
  bool get pos=>widget.module=='Point of Sale';
  bool get inventory=>widget.module=='Inventory';
  bool get accounting=>widget.module=='Accounting';
  String get kind=>widget.module=='Customers'?'customer':'supplier';
  List<Map<String,Object?>> rows=[],products=[],parties=[];
  final cart=<TradeLine>[];
  bool credit=false,busy=false,outOfStock=false,lowStockOnly=false,inStockOnly=false,loading=true,loadFailed=false;
  String tradeFilter='All';
  InventoryViewMode inventoryView=InventoryViewMode.list;
  final search=TextEditingController();
  int? party,product;
  final name=TextEditingController(),code=TextEditingController(),price=TextEditingController(),qty=TextEditingController(text:'1');
  @override
  void initState(){super.initState();load();}
  @override
  void dispose(){name.dispose();code.dispose();price.dispose();qty.dispose();search.dispose();super.dispose();}
  Future<void> load() async {
    if(mounted)setState((){loading=true;loadFailed=false;});
    try {
      final data=accounting?await Ledger(widget.db).balances():inventory?await ProductCatalog(widget.db).load():trade?await Ledger(widget.db).tradeDocuments(sale):await Ledger(widget.db).partySummaries(kind=='customer');
      final p=trade?await ProductCatalog(widget.db).load():await widget.db.query('products',orderBy:'name');
      final a=await widget.db.query('parties',where:'kind=?',whereArgs:[sale?'customer':'supplier'],orderBy:'name');
      if(mounted)setState((){rows=data;products=p;parties=a;loading=false;if(party!=null&&!a.any((r)=>r['id']==party))party=null;if(product!=null&&!p.any((r)=>r['id']==product))product=null;});
    }catch(e){if(mounted)setState((){loading=false;loadFailed=true;});message(e.toString());}
  }
  void message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  Future<void> save() async {
    if(busy||loading||loadFailed)return;
    if(inventory){await openProductEditor();return;}
    setState(()=>busy=true);
    try{
      if(trade){
        final ledger=Ledger(widget.db);
        final draft=await ledger.reviewTrade(sale:sale,credit:credit,partyId:party,lines:List.of(cart));
        if(!mounted)return;
        final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
          scrollable:true,title:Text(sale?'Review sale':'Review purchase'),
          content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(draft.credit?'Credit transaction':'Cash transaction',style:const TextStyle(fontWeight:FontWeight.w700)),
            Text(draft.party?['name']?.toString()??(sale?'Walk-in customer':'Unnamed cash supplier')),
            const Text('Posting date is recorded at confirmation.'),
            const Divider(),
            for(final l in draft.lines)Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Expanded(child:Text("${draft.products[l.productId]!['name']}\n${l.qty} × ${money(l.price)}")),
              const SizedBox(width:8),Text(money(l.qty*l.price),style:const TextStyle(fontWeight:FontWeight.w700)),
            ])),
            const Divider(),Text('Total: ${money(draft.total)}',style:Theme.of(context).textTheme.titleLarge),
            const Text('Posting updates stock and the ledger together. Review before confirming.'),
          ]),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
            FilledButton(key:const Key('confirm-trade-post'),onPressed:()=>Navigator.pop(context,true),child:Text(sale?'Post sale':'Post purchase')),
          ],
        ));
        if(confirmed!=true||!mounted)return;
        await ledger.trade(sale:draft.sale,credit:draft.credit,partyId:draft.partyId,lines:draft.lines,review:draft);
        if(mounted)setState((){cart.clear();product=null;price.clear();qty.text='1';});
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
      onTap:busy?null:()=>openStockCount(r),
    ));
  }
  Future<void> openStockCount(Map<String,Object?> row) async {
    if(busy)return;
    setState(()=>busy=true);
    try{
      await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StockCountPage(ledger:Ledger(widget.db),productId:row['id'] as int)));
      if(mounted)await load();
    }finally{if(mounted)setState(()=>busy=false);}
  }
  // One scrolling surface with lazy catalogue cards, even for large inventories.
  // Both layouts consume the same filtered rows and retain search/filter state.
  Widget inventoryBody(List<Map<String,Object?>> visibleRows)=>LayoutBuilder(builder:(context,box){
    final padding=nexaPagePadding(context);
    final headerPadding=EdgeInsets.fromLTRB(padding.left,padding.top,padding.right,0);
    final cardsPadding=EdgeInsets.fromLTRB(padding.left,8,padding.right,padding.bottom);
    final grid=inventoryView==InventoryViewMode.grid;
    return CustomScrollView(key:const Key('inventory-catalogue-scroll'),slivers:[
      SliverPadding(padding:headerPadding,sliver:SliverList.list(children:[
        const NexaPageIntro(kicker:'Stock / catalogue',title:'Product catalogue',subtitle:'Search, review and manage your product information. Product details are dated when saved.'),
        FilledButton.icon(onPressed:busy?null:()=>openProductEditor(),icon:const Icon(Icons.add),label:const Text('Add product')),
        const SizedBox(height:12),
        const Text('Tap a product for stock count; pencil edits details.'),
        const SizedBox(height:8),
        TextField(key:const Key('record-search'),controller:search,onChanged:(_)=>setState((){}),decoration:InputDecoration(labelText:'Search name, SKU, barcode or date',prefixIcon:const Icon(Icons.search),suffixIcon:search.text.isEmpty?null:IconButton(tooltip:'Clear search',icon:const Icon(Icons.clear),onPressed:()=>setState(()=>search.clear())))),
        Wrap(spacing:6,children:[
          FilterChip(label:const Text('In stock'),selected:inStockOnly,onSelected:(v)=>setState((){inStockOnly=v;if(v){lowStockOnly=false;outOfStock=false;}})),
          FilterChip(label:const Text('Out of stock only'),selected:outOfStock,onSelected:(v)=>setState((){outOfStock=v;if(v){lowStockOnly=false;inStockOnly=false;}})),
          FilterChip(label:const Text('Low stock only'),selected:lowStockOnly,onSelected:(v)=>setState((){lowStockOnly=v;if(v){outOfStock=false;inStockOnly=false;}})),
        ]),
        Wrap(spacing:8,runSpacing:2,children:[
          ChoiceChip(key:const Key('inventory-mode-list'),avatar:const Icon(Icons.view_list_outlined,size:20),label:const Text('List'),selected:!grid,onSelected:busy?null:(_)=>setState(()=>inventoryView=InventoryViewMode.list)),
          ChoiceChip(key:const Key('inventory-mode-grid'),avatar:const Icon(Icons.grid_view_rounded,size:20),label:const Text('Grid'),selected:grid,onSelected:busy?null:(_)=>setState(()=>inventoryView=InventoryViewMode.grid)),
        ]),
        if(loading)const LinearProgressIndicator() else if(loadFailed)OutlinedButton(onPressed:load,child:const Text('Records unavailable. Retry')) else if(visibleRows.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No matching records')),
      ])),
      if(!loading&&!loadFailed&&visibleRows.isNotEmpty)SliverPadding(padding:cardsPadding,sliver:grid?
        SliverGrid(key:const Key('inventory-grid-sliver'),gridDelegate:inventoryGridDelegate(context,box.maxWidth-padding.horizontal),delegate:SliverChildBuilderDelegate((context,index){
          final row=visibleRows[index];
          return InventoryGridCard(key:ValueKey('inventory-product-${row['id']}'),row:row,onCount:busy?null:()=>openStockCount(row),onEdit:busy?null:()=>editMaster(row));
        },childCount:visibleRows.length)):
        SliverList(key:const Key('inventory-list-sliver'),delegate:SliverChildBuilderDelegate((context,index)=>productCard(visibleRows[index]),childCount:visibleRows.length))
      )else SliverToBoxAdapter(child:SizedBox(height:padding.bottom)),
    ]);
  });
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
      if(cart.length>=1000)throw ArgumentError('Basket limit reached.');
      final proposed=cart.fold<BigInt>(BigInt.zero,(s,l)=>s+BigInt.from(l.qty)*BigInt.from(l.price))+BigInt.from(n)*BigInt.from(cents);
      if(proposed>BigInt.from(9000000000000000))throw ArgumentError('Transaction too large');
      setState(()=>cart.add(TradeLine(product!,n,cents)));
    }catch(e){message(e.toString());}
  }
  Future<void> chooseProduct() async {
    if(busy)return;
    setState(()=>busy=true);
    try{
      final catalogue=await ProductCatalog(widget.db).load();
      if(!mounted)return;
      final selected=await Navigator.of(context).push<int>(MaterialPageRoute(builder:(_)=>TradeProductPicker(products:catalogue,sale:sale)));
      if(selected==null||!mounted)return;
      final row=catalogue.firstWhere((p)=>p['id']==selected);
      setState((){products=catalogue;product=selected;});
      if(sale)price.text=priceInput(row['price'] as int);
      else price.clear();
      qty.text='1';
    }catch(e){message('Product catalogue unavailable. Try again.');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> addTradeParty() async {
    if(busy||loading||loadFailed)return;
    setState(()=>busy=true);
    final contactKind=sale?'customer':'supplier';
    int? createdId;
    try{
      final changed=await showMasterEditor(context,title:'New $contactKind',initialName:'',initialCode:'',
        note:'Save contact details and select this $contactKind for the current draft. No transaction is posted.',
        save:(name,phone,_)async{createdId=await MasterData(widget.db).addParty(contactKind,name,phone);});
      if(changed!=true||!mounted||createdId==null)return;
      final contacts=await widget.db.query('parties',where:'kind=?',whereArgs:[contactKind],orderBy:'name');
      if(mounted){
        if(!contacts.any((r)=>r['id']==createdId)){message('Contact saved. Reload to select it.');return;}
        setState((){parties=contacts;party=createdId;});
        message(sale?'Customer added and selected.':'Supplier added and selected.');
      }
    }catch(e){message(createdId!=null?'Contact saved. Reload to select it.':'Unable to add the contact. Try again.');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Widget field(TextEditingController c,String label,{bool numeric=false})=>Padding(padding:const EdgeInsets.only(bottom:8),child:TextField(controller:c,enabled:!busy,keyboardType:numeric?const TextInputType.numberWithOptions(decimal:true):TextInputType.text,decoration:InputDecoration(labelText:label,border:const OutlineInputBorder())));
  String productName(int id)=>products.firstWhere((p)=>p['id']==id,orElse:()=>{'name':'Unknown'})['name'].toString();
  Widget tradeForm(BuildContext context){
    final selectedRows=products.where((p)=>p['id']==product);final row=selectedRows.isEmpty?null:selectedRows.first;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      NexaSectionCard(title:sale?'Customer & payment':'Supplier & payment',icon:Icons.people_outline,children:[
        DropdownButtonFormField<int>(
          key:ValueKey("trade-party-${party??0}"),initialValue:party??0,isExpanded:true,
          decoration:InputDecoration(labelText:sale?'Customer (optional for cash)':'Supplier (optional for cash)'),
          items:[DropdownMenuItem<int>(value:0,child:Text(sale?(credit?'Select customer':'Walk-in customer'):(credit?'Select supplier':'Unnamed cash supplier'))),for(final p in parties)DropdownMenuItem<int>(value:p['id'] as int,child:Text(p['name'].toString(),overflow:TextOverflow.ellipsis))],
          onChanged:busy?null:(v)=>setState(()=>party=v==0?null:v)),
        const SizedBox(height:8),
        OutlinedButton.icon(key:const Key('trade-new-party'),onPressed:busy||loading||loadFailed?null:addTradeParty,icon:const Icon(Icons.person_add_alt_1_outlined),label:Text(sale?'New customer':'New supplier')),
        const SizedBox(height:9),
        Wrap(spacing:8,children:[
          ChoiceChip(key:const Key('payment-cash'),label:const Text('Cash'),selected:!credit,onSelected:busy?null:(_)=>setState(()=>credit=false)),
          ChoiceChip(key:const Key('payment-credit'),label:const Text('Credit'),selected:credit,onSelected:busy?null:(_)=>setState(()=>credit=true)),
        ]),
        if(credit&&party==null)Text(sale?'Choose a customer for credit sales.':'Choose a supplier for credit purchases.',style:TextStyle(color:Theme.of(context).colorScheme.error)),
      ]),
      NexaSectionCard(title:'Basket',icon:Icons.shopping_basket_outlined,children:[
        OutlinedButton.icon(key:const Key('trade-choose-product'),onPressed:busy?null:chooseProduct,icon:const Icon(Icons.search),label:Text(row==null?'Find product':row['name'].toString(),maxLines:2,overflow:TextOverflow.ellipsis)),
        if(row!=null)Padding(padding:const EdgeInsets.symmetric(vertical:7),child:Text("${row['sku']} · ${row['qty']} ${ProductDetails.fromRow(row).unit} available",style:Theme.of(context).textTheme.bodySmall)),
        const SizedBox(height:8),
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Expanded(child:field(qty,'Quantity',numeric:true)),const SizedBox(width:8),
          Expanded(child:field(price,sale?'Price (RM)':'Cost (RM)',numeric:true)),
        ]),
        OutlinedButton.icon(onPressed:busy||product==null?null:addLine,icon:const Icon(Icons.add),label:const Text('Add line')),
        if(cart.isNotEmpty)const Divider(),
        for(var i=0;i<cart.length;i++)ListTile(
          contentPadding:EdgeInsets.zero,
          leading:const Icon(Icons.inventory_2_outlined),
          title:Text(productName(cart[i].productId)),
          subtitle:Text('${cart[i].qty} × ${money(cart[i].price)} · ${money(cart[i].qty*cart[i].price)}'),
          trailing:IconButton(tooltip:'Remove line ${i+1}',icon:const Icon(Icons.delete_outline),onPressed:busy?null:()=>setState(()=>cart.removeAt(i)))),
        if(cart.isEmpty)const Padding(padding:EdgeInsets.only(top:8),child:Text('Add products to build this transaction.')),
      ]),
      if(!pos)...[
        Text('Total: ${money(cart.fold<int>(0,(s,l)=>s+l.qty*l.price))}',style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:8),
        FilledButton(onPressed:busy||loading||loadFailed||cart.isEmpty?null:save,child:const Text('Review purchase')),
      ],
    ]);
  }

  Widget posFooter(BuildContext context)=>SafeArea(top:false,child:Material(
    color:Theme.of(context).colorScheme.surface,elevation:3,
    child:Padding(padding:const EdgeInsets.fromLTRB(14,9,14,9),child:Row(children:[
      Expanded(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Sale total',style:TextStyle(fontSize:11)),Text(money(cart.fold<int>(0,(s,l)=>s+l.qty*l.price)),style:Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w800),maxLines:2),
      ])),
      const SizedBox(width:8),Expanded(child:FilledButton(onPressed:busy||loading||loadFailed||cart.isEmpty?null:save,child:const Text('Review sale')))
    ])),
  ));
  @override
  Widget build(BuildContext context){
    final visibleRows=accounting?rows:searchBusinessRows(rows,search.text,inventory:inventory,trade:trade,outOfStock:outOfStock,lowStockOnly:lowStockOnly,inStockOnly:inStockOnly,tradeFilter:tradeFilter);
    final current=trade?WorkspaceSection.sales:inventory?WorkspaceSection.inventory:accounting?WorkspaceSection.finance:WorkspaceSection.more;
    return PopScope(canPop:!busy,child:Scaffold(
      appBar:AppBar(title:Text(widget.module)),
      floatingActionButton:nexaWorkspaceMenu(context,current,enabled:!busy,atSectionRoot:inventory||saleHistory,aboveActions:pos),
      bottomNavigationBar:pos?posFooter(context):null,
      body:inventory?inventoryBody(visibleRows):ListView(padding:nexaPagePadding(context),children:[
    if(trade)...[
      NexaPageIntro(kicker:sale?'Trade / sales':'Trade / procurement',title:pos?'New sale':sale?'Sales':'Purchases',subtitle:pos?'Posting date recorded automatically.':sale?'Review posted transactions and invoices.':'Receive stock and track supplier costs.'),
      if(saleHistory)FilledButton.icon(onPressed:busy?null:()async{
        await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>BusinessPage(db:widget.db,module:'Point of Sale')));if(mounted)await load();
      },icon:const Icon(Icons.add),label:const Text('New sale')) else tradeForm(context),
      if(!pos)...[
        const SizedBox(height:16),Text('Posted transactions',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w800)),
      ],
    ]else if(!accounting)...[
      NexaPageIntro(kicker:kind=='customer'?'Contacts / receivables':'Contacts / payables',title:widget.module,subtitle:'Manage contacts, statements and posted settlements.'),
      Card(color:Theme.of(context).colorScheme.primaryContainer,child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(kind=='customer'?'TOTAL CUSTOMER RECEIVABLES':'TOTAL SUPPLIER PAYABLES',style:const TextStyle(fontSize:11,fontWeight:FontWeight.w800)),
        const SizedBox(height:5),Text(loading?'Loading balances…':loadFailed||rows.any((r)=>r['outstanding']==null)?'Review outstanding balances':reportMoney(rows.fold<BigInt>(BigInt.zero,(s,r)=>s+(r['outstanding'] as BigInt))),style:Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight:FontWeight.w800)),
      ]))),
      NexaSectionCard(title:'New ${kind}',icon:Icons.person_add_alt_1_outlined,children:[
        field(name,'Name'),field(code,'Phone'),
        FilledButton(onPressed:busy?null:save,child:const Text('Add record'))
      ]),
      const Text('Tap contact for statement; pencil edits contact details.'),
    ]else ...[
      const NexaPageIntro(kicker:'Finance / ledger',title:'Accounting',subtitle:'Read-only posted balances, with debit and credit amounts.'),
      NexaSectionCard(title:'Chart of accounts',children:[for(final a in accounts.entries)ListTile(contentPadding:EdgeInsets.zero,title:Text('${a.key} · ${a.value}'))]),
      Text('Posted ledger balances',style:Theme.of(context).textTheme.titleLarge),
    ],
    if(!accounting&&!pos)...[
      const SizedBox(height:10),
      TextField(key:const Key('record-search'),controller:search,onChanged:(_)=>setState((){}),decoration:InputDecoration(labelText:inventory?'Search name, SKU, barcode or date':trade?'Search document, date or party':'Search name or phone',prefixIcon:const Icon(Icons.search),suffixIcon:search.text.isEmpty?null:IconButton(tooltip:'Clear search',icon:const Icon(Icons.clear),onPressed:()=>setState(()=>search.clear())))),
      if(trade)Wrap(spacing:6,children:[
        for(final option in ['All','Cash','Credit','Reversed'])ChoiceChip(label:Text(option),selected:tradeFilter==option,onSelected:(_)=>setState(()=>tradeFilter=option)),
      ]),
      if(loading)const LinearProgressIndicator() else if(loadFailed)OutlinedButton(onPressed:load,child:const Text('Records unavailable. Retry')) else if(visibleRows.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No matching records')),
    ],
    if(!pos)for(final r in visibleRows)
      if(accounting)Card(child:ListTile(title:Text(accounts[r['account']]??r['account'].toString()),subtitle:Text('Debit ${money(r['debit'] as int)} · Credit ${money(r['credit'] as int)}')))
      else if(trade)postedTrade(r)
      else Card(child:ListTile(leading:CircleAvatar(backgroundColor:Theme.of(context).colorScheme.primaryContainer,child:Icon(Icons.person_outline,color:Theme.of(context).colorScheme.primary)),title:Text(r['name'].toString()),subtitle:Text([if((r['phone']??'').toString().isNotEmpty)r['phone'].toString(),r['outstanding']==null?'Balance unavailable':'Outstanding: ${reportMoney(r['outstanding'] as BigInt)}',r['last_activity']==null?'No posted activity':'Last activity ${recordDate(r['last_activity'])}'].join('\n')),trailing:masterEditButton(r),onTap:busy?null:()=>Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>StatementPage(ledger:Ledger(widget.db),partyId:r['id'] as int,name:r['name'].toString(),customer:kind=='customer'))))),
  ])));
  }
}
