import 'dart:io';
import 'package:flutter/material.dart';
import 'app_lock.dart';
import 'ledger.dart';
import 'business.dart';
import 'reports.dart';
import 'backup.dart';
import 'cash_operations.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await openDatabase(p.join(await getDatabasesPath(), 'nexaledger.db'),
    version: 5, onConfigure: (db) async { await db.execute('PRAGMA foreign_keys=ON'); }, onUpgrade: (db, old, next) async { if (old < 2) await migrateLedger(db); if(old < 3) await migrateCashOperations(db); if(old < 4) await migrateCashReversals(db); if(old < 5) await migrateStockCounts(db); }, onCreate: (db, version) async {
      await db.execute('CREATE TABLE company (id INTEGER PRIMARY KEY CHECK(id=1), name TEXT NOT NULL)');
      await migrateLedger(db);
      await migrateCashOperations(db);
      await migrateCashReversals(db);
      await migrateStockCounts(db);
    });
  runApp(NexaLedger(db: db));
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
    theme: ThemeData(colorSchemeSeed: const Color(0xff17465b), useMaterial3: true),
    darkTheme: ThemeData(colorSchemeSeed: const Color(0xff17465b), brightness: Brightness.dark, useMaterial3: true),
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
  @override
  void initState() { super.initState(); load(); }
  Future<void> load() async {
    try {
      final rows = await widget.db.query('company', where: 'id = 1');
      if (!mounted) return;
      setState(() { company = rows.isEmpty ? null : rows.first['name'] as String; loading = false; error=null; });
    } catch (e) { if (mounted) setState(() { error = 'Could not read company data.'; loading = false; }); }
  }
  Future<void> save() async {
    final name = controller.text.trim();
    if (name.isEmpty || saving) return;
    setState(() { saving = true; error = null; });
    try {
      await widget.db.insert('company', {'id': 1, 'name': name}, conflictAlgorithm: ConflictAlgorithm.replace);
      if (mounted) setState(() { company = name; });
    } catch (e) { if (mounted) setState(() { error = 'Could not save company.'; }); }
    finally { if (mounted) setState(() { saving = false; }); }
  }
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
          Text(company!, style: Theme.of(context).textTheme.headlineMedium),
          const Text('Malaysia · MYR'),
          const SizedBox(height: 16),
          const Card(child: Padding(padding: EdgeInsets.all(16), child: Text('Development preview — use sample data only.'))),
          ListTile(leading: const Icon(Icons.assessment_outlined), title: const Text('Financial reports'), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReportsPage(db: widget.db)))),
          ListTile(leading: const Icon(Icons.account_balance_wallet_outlined), title: const Text('Cash operations'), subtitle: const Text('Capital, expenses and owner drawings'), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => CashOperationsPage(ledger: Ledger(widget.db))))),
          ListTile(leading: const Icon(Icons.backup_outlined), title: const Text('Backup & restore'), onTap: openBackup),
          for (final module in ['Point of Sale','Sales','Purchases','Inventory','Customers','Suppliers','Accounting'])
            ListTile(leading: const Icon(Icons.chevron_right), title: Text(module), onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BusinessPage(db: widget.db, module: module)))),
        ],
      ],
    ),
  );
}
