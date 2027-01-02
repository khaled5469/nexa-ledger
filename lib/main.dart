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
import 'workspace_ui.dart';
import 'record_dates.dart';
import 'report_data.dart';
import 'database.dart';
import 'agriculture_demo.dart';
import 'agriculture_demo_save.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await openNexaDatabase(p.join(await getDatabasesPath(), 'nexaledger.db'));
  runApp(NexaLedger(db: db));
}

ThemeData nexaTheme(Brightness brightness){
  final dark=brightness==Brightness.dark;
  final scheme=ColorScheme.fromSeed(seedColor:nexaBlue,brightness:brightness).copyWith(
    primary:dark?nexaSky:nexaBlue,onPrimary:dark?const Color(0xff08253b):Colors.white,
    primaryContainer:dark?const Color(0xff143f5d):const Color(0xffe0f3fe),
    onPrimaryContainer:dark?const Color(0xffd4f1ff):const Color(0xff073654),
    surface:dark?const Color(0xff142a40):Colors.white,
    onSurface:dark?const Color(0xffe9f5fd):const Color(0xff16324a),
    onSurfaceVariant:dark?const Color(0xffa9c2d8):const Color(0xff526d85),
    surfaceContainerLow:dark?const Color(0xff142a40):Colors.white,
    surfaceContainerLowest:dark?const Color(0xff0b1c2e):const Color(0xfff1f6fb),
    outlineVariant:dark?const Color(0xff29445d):const Color(0xffdbe7f1));
  final background=dark?const Color(0xff0b1c2e):const Color(0xfff1f6fb);
  const radius=BorderRadius.all(Radius.circular(14));
  final border=OutlineInputBorder(borderRadius:radius,borderSide:BorderSide(color:scheme.outlineVariant));
  return ThemeData(useMaterial3:true,colorScheme:scheme,scaffoldBackgroundColor:background,fontFamily:'Roboto',
    appBarTheme:AppBarTheme(backgroundColor:background,foregroundColor:scheme.onSurface,elevation:0,centerTitle:false,titleTextStyle:TextStyle(fontFamily:'Roboto',color:scheme.onSurface,fontSize:21,fontWeight:FontWeight.w800,letterSpacing:-.5)),
    cardTheme:CardThemeData(color:scheme.surface,elevation:0,shape:RoundedRectangleBorder(borderRadius:radius,side:BorderSide(color:scheme.outlineVariant))),
    inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:scheme.surfaceContainerLowest,border:border,enabledBorder:border,focusedBorder:OutlineInputBorder(borderRadius:radius,borderSide:BorderSide(color:scheme.primary,width:2)),contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:15)),
    filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(backgroundColor:nexaBlue,foregroundColor:Colors.white,minimumSize:const Size(0,48),shape:const RoundedRectangleBorder(borderRadius:radius))),
    outlinedButtonTheme:OutlinedButtonThemeData(style:OutlinedButton.styleFrom(minimumSize:const Size(0,46),shape:const RoundedRectangleBorder(borderRadius:radius),side:BorderSide(color:scheme.outlineVariant))),
    dividerTheme:DividerThemeData(color:scheme.outlineVariant),
    chipTheme:ChipThemeData(shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),side:BorderSide(color:scheme.outlineVariant),selectedColor:scheme.primaryContainer),
  );
}
class NexaLedger extends StatefulWidget {
  const NexaLedger({super.key, required this.db, this.demoFactory});
  final Database db;
  final DatabaseFactory? demoFactory;
  @override State<NexaLedger> createState()=>_NexaLedgerState();
}

class _NexaLedgerState extends State<NexaLedger>{
  final lockRequest=ValueNotifier<int>(0);
  final navigatorKey=GlobalKey<NavigatorState>();
  var homeKey=GlobalKey<_CompanyHomeState>();
  Database? demoDb;
  final activeDemo=ValueNotifier<Database?>(null);
  bool changingWorkspace=false;
  bool get inDemo=>demoDb!=null;
  ThemeMode themeMode=ThemeMode.system;
  File? get themeFile=>p.isAbsolute(widget.db.path)?File(p.join(p.dirname(widget.db.path),'nexaledger-theme.txt')):null;
  @override void initState(){
    super.initState();
    try{final f=themeFile;if(f!=null&&f.existsSync()){final value=f.readAsStringSync();if(value=='light')themeMode=ThemeMode.light;else if(value=='dark')themeMode=ThemeMode.dark;}}catch(_){}
  }
  Future<void> persistTheme() async {
    try{await themeFile?.writeAsString(themeMode.name,flush:true);}catch(_){}
  }
  void toggleTheme(){
    final dark=themeMode==ThemeMode.dark||(themeMode==ThemeMode.system&&WidgetsBinding.instance.platformDispatcher.platformBrightness==Brightness.dark);
    setState(()=>themeMode=dark?ThemeMode.light:ThemeMode.dark);persistTheme();
  }
  Future<void> workspaceNavigate(WorkspaceSection destination) async {
    final navigator=navigatorKey.currentState,home=homeKey.currentState;
    if(navigator==null||home==null||!home.mounted||home.company==null)return;
    navigator.popUntil((route)=>route.isFirst);
    if(home.mounted)await home.openWorkspace(destination);
  }
  // Switch only from the company root. The real DB handle and device lock
  // stay in place, and demo routes cannot ever use that DB.
  Future<void> toggleDemo() async {
    if(changingWorkspace||!mounted)return;
    final oldDemo=demoDb;
    final home=homeKey.currentState;
    setState(()=>changingWorkspace=true);
    Database? created;
    try{
      if(oldDemo==null)created=await openAgricultureDemo(factory:widget.demoFactory);
      if(!mounted){await created?.close();return;}
      navigatorKey.currentState?.popUntil((route)=>route.isFirst);
      setState((){
        homeKey=GlobalKey<_CompanyHomeState>();
        demoDb=created;
        changingWorkspace=false;
      });
      activeDemo.value=created;
      if(oldDemo!=null){
        // Let the old company view detach before closing its disposable DB.
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          try{await oldDemo.close();}catch(_){}
        });
      }
    }catch(_){
      if(mounted){
        setState(()=>changingWorkspace=false);
        if(home!=null&&home.mounted){
          ScaffoldMessenger.of(home.context).showSnackBar(const SnackBar(content:Text('Could not open the demo. Your company data is unchanged.')));
        }
      }
    }
  }
  late final lockStore=LockStore(File(p.join(p.dirname(widget.db.path),'nexaledger-app-lock.json')));
  @override void dispose(){lockRequest.dispose();activeDemo.dispose();demoDb?.close();super.dispose();}
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'NexaLedger', debugShowCheckedModeBanner: false,
    theme: nexaTheme(Brightness.light),
    darkTheme: nexaTheme(Brightness.dark),themeMode:themeMode,navigatorKey:navigatorKey,
    builder: (context, child)=>NexaWorkspaceScope(navigate:workspaceNavigate,toggleTheme:toggleTheme,canNavigate:()=>!changingWorkspace&&homeKey.currentState?.company!=null,
      child:AppLock(store:lockStore,request:lockRequest,child:Stack(fit:StackFit.expand,children:[
        AbsorbPointer(absorbing:changingWorkspace,child:Column(children:[
          if(inDemo)Material(color:const Color(0xffffdd9d),child:SafeArea(bottom:false,child:const SizedBox(width:double.infinity,child:Padding(
            padding:EdgeInsets.symmetric(horizontal:12,vertical:5),
            child:Text('DEMO • Fictional sample data',key:Key('agri-demo-banner'),textAlign:TextAlign.center,style:TextStyle(color:Color(0xff543100),fontWeight:FontWeight.w800,fontSize:12)))))),
          Expanded(child:child!),
        ])),
        if(changingWorkspace)const Positioned.fill(child:Material(color:Color(0xeef1f6fb),child:Center(child:Column(mainAxisSize:MainAxisSize.min,children:[
          CircularProgressIndicator(),SizedBox(height:18),Padding(padding:EdgeInsets.symmetric(horizontal:18),child:Text('Preparing workspace…',textAlign:TextAlign.center,style:TextStyle(color:Color(0xff16324a)))),
        ])))),
      ]))),
    home: ValueListenableBuilder<Database?>(valueListenable:activeDemo,builder:(context, demo, _) => CompanyHome(key:homeKey,db:demo??widget.db,onLock:demo!=null?null:()=>lockRequest.value++,
      isDemo:demo!=null,onDemo:toggleDemo,demoFactory:widget.demoFactory)),
  );
}

class CompanyHome extends StatefulWidget {
  const CompanyHome({super.key, required this.db, this.onLock, this.isDemo=false, this.onDemo,this.demoFactory});
  final VoidCallback? onLock;
  final bool isDemo;
  final Future<void> Function()? onDemo;
  final DatabaseFactory? demoFactory;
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
    if(expected==null||saving||widget.isDemo)return;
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
  Future<void> openWorkspace(WorkspaceSection section) async {
    if(company==null||!mounted)return;
    if(section==WorkspaceSection.home){refreshDashboard();return;}
    if(section==WorkspaceSection.sales){await openModule('Sales');return;}
    if(section==WorkspaceSection.inventory){await openModule('Inventory');return;}
    await openPage(WorkspaceHub(db:widget.db,section:section,openModule:openModule,
      openCash:()=>openPage(CashOperationsPage(ledger:Ledger(widget.db))),
      openOpening:()=>openPage(OpeningBalancePage(ledger:Ledger(widget.db))),
      openReports:openReports,openBackup:openBackup,
      enableBackup:!widget.isDemo,
      openSettings:()=>openPage(WorkspaceSettings(companyName:()=>company??'',onEdit:editCompany,onLock:widget.onLock,onBackup:openBackup,isDemo:widget.isDemo))));
  }
  Future<void> openBackup() async {
    if(widget.isDemo)return; // Demo and real backups never mix.
    final restored=await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder:(_)=>BackupPage(db:widget.db)));
    if(restored==true&&mounted)await load();
  }
  Future<void> demoSwitch() async {
    if(saving||loading||widget.onDemo==null)return;
    if(widget.isDemo){
      final confirmed=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
        title:const Text('Exit agriculture demo?'),
        content:const Text('Demo changes are discarded. The next demo starts fresh. Your real company and backups are unchanged.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Stay in demo')),
          FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Exit demo'))],
      ));
      if(confirmed!=true||!mounted)return;
    }
    await widget.onDemo!();
  }
  Widget demoEntry()=>NexaSectionCard(title:widget.isDemo?'Practice workspace':'Try a sample company',icon:Icons.agriculture_outlined,children:[
    Text(widget.isDemo
      ?'Five years of fictional Malaysian agriculture trading history. You can practice any operation; changes are discarded on exit unless you export a demo save file. Real-company backup and restore are unavailable here.'
      :'Explore a fictional Malaysian agriculture supply shop with five years of sample sales, purchases, stock and accounting history. Your company data is kept separate.'),
    if(widget.isDemo)OutlinedButton.icon(key:const Key('agri-demo-save'),onPressed:()=>openPage(AgricultureDemoSavePage(db:widget.db,factory:widget.demoFactory)),icon:const Icon(Icons.save_alt),label:const Text('Demo save file')),
    OutlinedButton(key:const Key('agri-demo-toggle'),onPressed:saving?null:demoSwitch,
      child:Text(widget.isDemo?'Exit agriculture demo':'Open agriculture demo')),
  ]);
  Widget _quick(BuildContext context,IconData icon,String name,VoidCallback action)=>OutlinedButton(
    onPressed:action,style:OutlinedButton.styleFrom(padding:const EdgeInsets.symmetric(vertical:12,horizontal:3)),
    child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(icon,size:21),const SizedBox(height:6),Text(name,textAlign:TextAlign.center,style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700))]));
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title:Row(children:[nexaBrandMark(size:32),const SizedBox(width:8),const Flexible(child:Text('NexaLedger',overflow:TextOverflow.ellipsis))]),actions:[if(NexaWorkspaceScope.maybeOf(context)!=null)IconButton(onPressed:NexaWorkspaceScope.maybeOf(context)!.toggleTheme,tooltip:'Switch light or dark theme',icon:Icon(Theme.of(context).brightness==Brightness.dark?Icons.light_mode_outlined:Icons.dark_mode_outlined)),if(widget.onLock!=null)IconButton(onPressed:widget.onLock,tooltip:'App lock',icon:const Icon(Icons.lock_outline))]),
    floatingActionButton:company==null||loading?null:nexaWorkspaceMenu(context,WorkspaceSection.home,atSectionRoot:true,enabled:!saving),
    body: loading ? const Center(child: CircularProgressIndicator()) : ListView(
      padding: nexaPagePadding(context),
      children: [
        if (error != null) Text(error!),
        if (company == null) ...[
          Center(child:nexaBrandMark(size:68)),const SizedBox(height:18),
          const NexaPageIntro(kicker:'Business workspace',title:'Set up your company',subtitle:'Sales, inventory and accounting in one offline workspace.'),
          const SizedBox(height: 16),
          TextField(controller: controller, decoration: const InputDecoration(labelText: 'Company name', border: OutlineInputBorder())),
          const SizedBox(height: 16),
          FilledButton(onPressed: saving ? null : save, child: const Text('Save company')),
          OutlinedButton(onPressed:saving?null:openBackup,child:const Text('Restore an existing backup')),
          if(widget.onDemo!=null)...[const SizedBox(height:16),demoEntry()],
        ] else ...[
          Row(children:[Expanded(child:Text(company!, style: Theme.of(context).textTheme.headlineMedium)),if(!widget.isDemo)IconButton(key:const Key('edit-company'),tooltip:'Edit company',onPressed:editCompany,icon:const Icon(Icons.edit_outlined))]),
          Text('Malaysia · MYR',style:Theme.of(context).textTheme.bodySmall),
          const SizedBox(height:5),Text(recordDate(DateTime.now().toIso8601String()).split(' ').first,style:Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 16),
          Text('Development preview — use sample data only.',style:Theme.of(context).textTheme.labelSmall?.copyWith(color:Theme.of(context).colorScheme.onSurfaceVariant)),
          if(widget.onDemo!=null&&widget.isDemo)...[demoEntry(),const SizedBox(height:12)],
          if(widget.onDemo!=null&&!widget.isDemo)Padding(padding:const EdgeInsets.only(top:5,bottom:8),child:OutlinedButton.icon(key:const Key('agri-demo-toggle'),onPressed:saving?null:demoSwitch,icon:const Icon(Icons.agriculture_outlined),label:const Text('Open agriculture demo'))),
          if(dashboard!=null) DashboardOverview(snapshot:dashboard!,onRefresh:refreshDashboard,onInventory:()=>openModule('Inventory'),onReports:openReports,onRecent:(sale)=>openModule(sale?'Sales':'Purchases'),quickActions:Row(children:[
            Expanded(child:_quick(context,Icons.point_of_sale,'Point of sale',()=>openModule('Point of Sale'))),
            const SizedBox(width:6),Expanded(child:_quick(context,Icons.shopping_bag_outlined,'Purchases',()=>openModule('Purchases'))),
            const SizedBox(width:6),Expanded(child:_quick(context,Icons.inventory_2_outlined,'Inventory',()=>openModule('Inventory'))),
          ])),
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
            ListTile(leading:const Icon(Icons.analytics_outlined),title:const Text('Accounting'),subtitle:const Text('Account balances & journal history'),onTap:()=>openModule('Accounting')),
            ListTile(leading:const Icon(Icons.playlist_add_check),title:const Text('Opening balances'),subtitle:const Text('One-time setup before first posting'),onTap:()=>openPage(OpeningBalancePage(ledger:Ledger(widget.db)))),
            if(!widget.isDemo)ListTile(leading:const Icon(Icons.backup_outlined),title:const Text('Backup & restore'),onTap:openBackup),
          ])),
        ],
      ],
    ),
  );
}


class WorkspaceHub extends StatelessWidget{
  const WorkspaceHub({super.key,required this.db,required this.section,required this.openModule,required this.openCash,required this.openOpening,required this.openReports,required this.openBackup,required this.openSettings,this.enableBackup=true});
  final Database db;
  final WorkspaceSection section;
  final Future<void> Function(String) openModule;
  final Future<void> Function() openCash,openOpening,openReports,openBackup,openSettings;
  final bool enableBackup;
  @override
  Widget build(BuildContext context){
    final finance=section==WorkspaceSection.finance;
    Widget item(IconData icon,String title,String subtitle,VoidCallback action)=>ListTile(
      leading:CircleAvatar(backgroundColor:Theme.of(context).colorScheme.primaryContainer,child:Icon(icon,color:Theme.of(context).colorScheme.primary,size:20)),
      title:Text(title,style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text(subtitle),trailing:const Icon(Icons.chevron_right),onTap:action);
    return Scaffold(appBar:AppBar(title:Text(finance?'Finance':'More')),floatingActionButton:nexaWorkspaceMenu(context,section,atSectionRoot:true),
      body:ListView(padding:nexaPagePadding(context),children:[
        NexaPageIntro(kicker:finance?'Finance / control':'Workspace / menu',title:finance?'Finance':'Business tools',subtitle:finance?'Know what is posted and what is owed.':'All business tools in one place.'),
        if(finance)FutureBuilder<DashboardSnapshot>(future:loadDashboard(db),builder:(context,snapshot){
          if(snapshot.hasError)return const Card(child:Padding(padding:EdgeInsets.all(14),child:Text('Posted balances unavailable. No data changed.')));
          if(!snapshot.hasData)return const LinearProgressIndicator();
          final balances=snapshot.data!.report.closing;
          return Card(color:nexaHero,child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('POSTED CASH BALANCE',style:TextStyle(color:Color(0xffb9e8ff),fontWeight:FontWeight.w700,fontSize:11)),
            Text(reportMoney(balances.balance('1000')),style:const TextStyle(color:Colors.white,fontSize:29,fontWeight:FontWeight.w800)),
            const Divider(color:Color(0x66ffffff)),
            for(final e in [('Receivables',balances.balance('1100')),('Payables',-balances.balance('2000'))])
              Row(children:[Expanded(child:Text(e.$1,style:const TextStyle(color:Color(0xffb9e8ff)))),Flexible(child:Text(reportMoney(e.$2),style:const TextStyle(color:Colors.white,fontWeight:FontWeight.w700),textAlign:TextAlign.end))]),
          ])));
        }),
        if(!finance)NexaSectionCard(title:'Trade & contacts',children:[
          item(Icons.point_of_sale_outlined,'Point of sale','New sales basket',()=>openModule('Point of Sale')),
          item(Icons.receipt_long_outlined,'Sales','Posted sales and invoices',()=>openModule('Sales')),
          item(Icons.shopping_bag_outlined,'Purchases','Supplier procurement',()=>openModule('Purchases')),
          item(Icons.inventory_2_outlined,'Inventory','Product catalogue and stock',()=>openModule('Inventory')),
          item(Icons.people_outline,'Customers','Receivables and receipts',()=>openModule('Customers')),
          item(Icons.local_shipping_outlined,'Suppliers','Payables and payments',()=>openModule('Suppliers')),
        ]),
        NexaSectionCard(title:'Financial controls',children:[
          item(Icons.account_balance_wallet_outlined,'Cash operations','Capital, expenses and drawings',openCash),
          item(Icons.account_balance_outlined,'Accounting','Account balances & journal history',()=>openModule('Accounting')),
          item(Icons.analytics_outlined,'Financial reports','Profit and loss, cash and position',openReports),
          item(Icons.playlist_add_check,'Opening balances','One-time starting position',openOpening),
        ]),
        NexaSectionCard(title:'Local workspace',children:[
          if(enableBackup)item(Icons.backup_outlined,'Backup & restore','Private database snapshots',openBackup),
          item(Icons.settings_outlined,'Settings','Company, appearance and app lock',openSettings),
        ])
      ]));
  }
}
class WorkspaceSettings extends StatefulWidget{
  const WorkspaceSettings({super.key,required this.companyName,required this.onEdit,this.onLock,required this.onBackup,this.isDemo=false});
  final String Function() companyName;
  final Future<void> Function() onEdit,onBackup;
  final VoidCallback? onLock;
  final bool isDemo;
  @override State<WorkspaceSettings> createState()=>_WorkspaceSettingsState();
}
class _WorkspaceSettingsState extends State<WorkspaceSettings>{
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Settings')),floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.more),
  body:ListView(padding:nexaPagePadding(context),children:[
    const NexaPageIntro(kicker:'Workspace / preferences',title:'Settings',subtitle:'Private, offline-first business workspace.'),
    NexaSectionCard(title:'Workspace',children:[
      ListTile(leading:const Icon(Icons.edit_outlined),title:const Text('Company profile'),subtitle:Text(widget.companyName()),trailing:widget.isDemo?null:const Icon(Icons.chevron_right),onTap:widget.isDemo?null:()async{await widget.onEdit();if(mounted)setState((){});}),
      ListTile(leading:const Icon(Icons.dark_mode_outlined),title:const Text('Appearance'),subtitle:Text(Theme.of(context).brightness==Brightness.dark?'Dark · switch to light':'Light · switch to dark'),trailing:const Icon(Icons.chevron_right),onTap:NexaWorkspaceScope.maybeOf(context)?.toggleTheme),
      if(widget.onLock!=null)ListTile(leading:const Icon(Icons.lock_outline),title:const Text('App lock'),subtitle:const Text('Optional local passphrase'),trailing:const Icon(Icons.chevron_right),onTap:widget.onLock),
      ListTile(leading:const Icon(Icons.backup_outlined),title:const Text('Backup & restore'),subtitle:const Text('Local database snapshots'),trailing:const Icon(Icons.chevron_right),onTap:()async{await widget.onBackup();if(mounted)setState((){});}),
    ]),
    Text(widget.isDemo?'This is an isolated, temporary sample workspace. Your real company is unchanged.':'No cloud account required. Backups are not encrypted. Keep copies in trusted storage.'),
  ]));
}
