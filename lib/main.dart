import 'dart:io';
import 'package:flutter/material.dart';
import 'app_lock.dart';
import 'ledger.dart';
import 'business.dart';
import 'reports.dart';
import 'dashboard.dart';
import 'backup.dart';
import 'cash_operations.dart';
import 'opening_balance.dart';
import 'master_data.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await openDatabase(p.join(await getDatabasesPath(), 'nexaledger.db'),
    version: 10, onConfigure: (db) async { await db.execute('PRAGMA foreign_keys=ON'); }, onUpgrade: (db, old, next) async { if (old < 2) await migrateLedger(db); if(old < 3) await migrateCashOperations(db); if(old < 4) await migrateCashReversals(db); if(old < 5) await migrateStockCounts(db); if(old < 6) await migrateOpeningBalances(db); if(old < 7) await migrateSettlementReversals(db); if(old < 8) await migrateTradeReversals(db); if(old < 9) await migrateProductDetails(db); if(old < 10) await migrateProductDates(db); }, onCreate: (db, version) async {
      await db.execute('CREATE TABLE company (id INTEGER PRIMARY KEY CHECK(id=1), name TEXT NOT NULL)');
      await migrateLedger(db);
      await migrateCashOperations(db);
      await migrateCashReversals(db);
      await migrateStockCounts(db);
      await migrateOpeningBalances(db);
      await migrateSettlementReversals(db);
      await migrateTradeReversals(db);
      await migrateProductDetails(db);
      await migrateProductDates(db);
    });
  runApp(NexaLedger(db: db));
}

ThemeData nexaTheme(Brightness brightness){
  final scheme=ColorScheme.fromSeed(seedColor:const Color(0xff176b75),brightness:brightness);
  const radius=BorderRadius.all(Radius.circular(14));
  return ThemeData(useMaterial3:true,colorScheme:scheme,scaffoldBackgroundColor:scheme.surface,
    appBarTheme:AppBarTheme(backgroundColor:scheme.surface,foregroundColor:scheme.onSurface,elevation:0,centerTitle:false),
    cardTheme:CardThemeData(color:scheme.surfaceContainerLow,elevation:0,shape:RoundedRectangleBorder(borderRadius:radius,side:BorderSide(color:scheme.outlineVariant))),
    inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:scheme.surfaceContainerLowest,border:const OutlineInputBorder(borderRadius:radius),contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:15)),
    filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(minimumSize:const Size(0,48),shape:const RoundedRectangleBorder(borderRadius:radius))),
    outlinedButtonTheme:OutlinedButtonThemeData(style:OutlinedButton.styleFrom(minimumSize:const Size(0,46),shape:const RoundedRectangleBorder(borderRadius:radius))),
    dividerTheme:DividerThemeData(color:scheme.outlineVariant),
  );
}
class NexaLedger extends StatefulWidget {
  const NexaLedger({super.key, required this.db});
  final Database db;
  @override State<NexaLedger> createState()=>_NexaLedgerState();
}

class _NexaLedgerState extends State<NexaLedger>{
  final lockRequest=ValueNotifier<int>(0);
  late final lockStore=LockStore(File(p.join(p.dirname(widget.db.path),'nexaledger-app-lock.json')));
  @override void dispose(){lockRequest.dispose();super.dispose();}
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'NexaLedger', debugShowCheckedModeBanner: false,
    theme: nexaTheme(Brightness.light),
    darkTheme: nexaTheme(Brightness.dark),
    builder: (context, child)=>AppLock(store:lockStore,request:lockRequest,child:child!),
    home: CompanyHome(db: widget.db,onLock:()=>lockRequest.value++),
  );
}

class CompanyHome extends StatefulWidget {
  const CompanyHome({super.key, required this.db, this.onLock});
  final VoidCallback? onLock;
  final Database db;
  @override
  State<CompanyHome> createState() => _CompanyHomeState();
}

class _CompanyHomeState extends State<CompanyHome> {
  final controller = TextEditingController();
  String? company;
  String? error;
  bool loading = true;
  bool saving = false;
  Future<DashboardSnapshot>? dashboard;
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try {
      final rows = await widget.db.query('company', where: 'id = 1');
      if (!mounted) return;
      setState(() { company = rows.isEmpty ? null : rows.first['name'] as String; dashboard=company==null?null:loadDashboard(widget.db); loading = false; error=null; });
    } catch (e) { if (mounted) setState(() { error = 'Could not read company data.'; loading = false; }); }
  }
  Future<void> save() async {
    final name = controller.text.trim();
    if (name.isEmpty || saving) return;
    setState(() { saving = true; error = null; });
    try {
      await MasterData(widget.db).createCompany(name);
      if (mounted) setState(() { company = name; dashboard=loadDashboard(widget.db); });
    } on ArgumentError catch(e) { if(mounted)setState((){error=e.message.toString();}); } catch (e) { if (mounted) setState(() { error = 'Could not save company. Reload if one already exists.'; }); }
    finally { if (mounted) setState(() { saving = false; }); }
  }
  Future<void> editCompany() async {
    final expected=company;
    if(expected==null||saving)return;
    final changed=await showMasterEditor(context,title:'Edit company',initialName:expected,
      note:'The company name shown on future invoice previews will change. Posted transactions and balances are retained.',
      save:(name,_,__)=>MasterData(widget.db).renameCompany(expected,name));
    if(mounted){await load();if(changed==true&&mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Company details saved.')));}
  }
  void refreshDashboard(){if(mounted&&company!=null){final next=loadDashboard(widget.db);setState((){dashboard=next;});}}
  Future<void> openPage(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>page));
    refreshDashboard();
  }
  Future<void> openModule(String module)=>openPage(BusinessPage(db:widget.db,module:module));
  Future<void> openReports()=>openPage(ReportsPage(db:widget.db));
  Future<void> openBackup() async {
    final restored=await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder:(_)=>BackupPage(db:widget.db)));
    if(restored==true&&mounted)await load();
  }
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('NexaLedger'),actions:[if(widget.onLock!=null)IconButton(onPressed:widget.onLock,tooltip:'App lock',icon:const Icon(Icons.lock_outline))]),
    body: loading ? const Center(child: CircularProgressIndicator()) : ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (error != null) Text(error!),
        if (company == null) ...[
          Text('Set up your company', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          TextField(controller: controller, decoration: const InputDecoration(labelText: 'Company name', border: OutlineInputBorder())),
          const SizedBox(height: 16),
          FilledButton(onPressed: saving ? null : save, child: const Text('Save company')),
          OutlinedButton(onPressed:saving?null:openBackup,child:const Text('Restore an existing backup')),
        ] else ...[
          Row(children:[Expanded(child:Text(company!, style: Theme.of(context).textTheme.headlineMedium)),IconButton(key:const Key('edit-company'),tooltip:'Edit company',onPressed:editCompany,icon:const Icon(Icons.edit_outlined))]),
          const Text('Malaysia · MYR'),
          const SizedBox(height: 16),
          const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Development preview — use sample data only.'))),
          Wrap(spacing:8,runSpacing:8,children:[
            ActionChip(avatar:const Icon(Icons.point_of_sale,size:18),label:const Text('Point of sale'),onPressed:()=>openModule('Point of Sale')),
            ActionChip(avatar:const Icon(Icons.shopping_cart_outlined,size:18),label:const Text('Purchases'),onPressed:()=>openModule('Purchases')),
            ActionChip(avatar:const Icon(Icons.inventory_2_outlined,size:18),label:const Text('Inventory'),onPressed:()=>openModule('Inventory')),
          ]),
          if(dashboard!=null) DashboardOverview(snapshot:dashboard!,onRefresh:refreshDashboard,onInventory:()=>openModule('Inventory'),onReports:openReports),
          const SizedBox(height:16),
          Text('Manage business',style:Theme.of(context).textTheme.titleLarge),
          Card(child:Column(children:[
            ListTile(leading:const Icon(Icons.receipt_long_outlined),title:const Text('Sales'),subtitle:const Text('Review posted sales and invoices'),trailing:const Icon(Icons.chevron_right),onTap:()=>openModule('Sales')),
            ListTile(leading:const Icon(Icons.shopping_bag_outlined),title:const Text('Purchases'),subtitle:const Text('Supplier purchases and records'),trailing:const Icon(Icons.chevron_right),onTap:()=>openModule('Purchases')),
            ListTile(leading:const Icon(Icons.inventory_2_outlined),title:const Text('Inventory'),subtitle:const Text('Product catalogue and stock counts'),trailing:const Icon(Icons.chevron_right),onTap:()=>openModule('Inventory')),
            ListTile(leading:const Icon(Icons.people_outline),title:const Text('Customers'),subtitle:const Text('Customer statements and receipts'),trailing:const Icon(Icons.chevron_right),onTap:()=>openModule('Customers')),
            ListTile(leading:const Icon(Icons.local_shipping_outlined),title:const Text('Suppliers'),subtitle:const Text('Supplier statements and payments'),trailing:const Icon(Icons.chevron_right),onTap:()=>openModule('Suppliers')),
          ])),
          const SizedBox(height:16),
          Text('Financial controls',style:Theme.of(context).textTheme.titleLarge),
          Card(child:Column(children:[
            ListTile(leading:const Icon(Icons.account_balance_wallet_outlined),title:const Text('Cash operations'),subtitle:const Text('Capital, expenses and drawings'),onTap:()=>openPage(CashOperationsPage(ledger:Ledger(widget.db)))),
            ListTile(leading:const Icon(Icons.analytics_outlined),title:const Text('Accounting'),subtitle:const Text('Posted ledger balances'),onTap:()=>openModule('Accounting')),
            ListTile(leading:const Icon(Icons.playlist_add_check),title:const Text('Opening balances'),subtitle:const Text('One-time setup before first posting'),onTap:()=>openPage(OpeningBalancePage(ledger:Ledger(widget.db)))),
            ListTile(leading:const Icon(Icons.backup_outlined),title:const Text('Backup & restore'),onTap:openBackup),
          ])),
        ],
      ],
    ),
  );
}
