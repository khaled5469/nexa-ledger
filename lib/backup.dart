import 'dart:io';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/material.dart';
import 'workspace_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:file_picker/file_picker.dart';
import 'restore.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key,required this.db});
  final Database db;
  @override
  State<BackupPage> createState()=>_BackupPageState();
}
class _BackupPageState extends State<BackupPage>{
  bool busy=false;
  String? result;
  String? snapshotPath;
  @override
  void initState(){super.initState();findLatestBackup();}
  Future<void> findLatestBackup() async {
    try{
      final dir=Directory(p.join(p.dirname(widget.db.path),'backups'));
      if(!await dir.exists())return;
      final files=await dir.list(followLinks:false).where((f)=>f is File&&RegExp(r'^nexaledger-[0-9]+\.db$').hasMatch(p.basename(f.path))).cast<File>().toList();
      files.sort((a,b)=>p.basename(b.path).compareTo(p.basename(a.path)));
      if(files.isEmpty||busy||!mounted)return;
      final candidate=files.first;
      final copy=await openDatabase(candidate.path,readOnly:true,singleInstance:false);
      try{
        final check=await copy.rawQuery('PRAGMA integrity_check');
        if(check.length==1&&check.single.values.single=='ok'&&mounted&&!busy)setState(()=>snapshotPath=candidate.path);
      } finally {await copy.close();}
    }catch(_){}
  }

  Future<File> verifiedSnapshot() async {
    final dir=Directory(p.join(p.dirname(widget.db.path),'backups'));
    await dir.create(recursive:true);
    final target=File(p.join(dir.path,'nexaledger-${DateTime.now().microsecondsSinceEpoch}.db'));
    try {
      await widget.db.execute('VACUUM INTO ?', [target.path]);
      final copy=await openDatabase(target.path,readOnly:true,singleInstance:false);
      try {
        final check=await copy.rawQuery('PRAGMA integrity_check');
        if(check.length!=1||check.single.values.first!='ok')throw StateError('Backup integrity check failed');
      } finally {await copy.close();}
      return target;
    } catch (_) {
      if(await target.exists())await target.delete();
      rethrow;
    }
  }

  Future<void> export() async {
    final path=snapshotPath;
    if(path==null||busy)return;
    try {await Share.shareXFiles([XFile(path)],subject:'NexaLedger database backup');}
    catch(_){if(mounted)setState(()=>result='Export failed. Try saving the backup to trusted storage.');}
  }
  Future<void> backup() async {
    if(busy)return;
    setState(()=>busy=true);
    try {
      final target=await verifiedSnapshot(),bytes=await target.length();
      if(mounted)setState((){snapshotPath=target.path;result='Verified local snapshot ($bytes bytes). Export it to trusted storage.';});
    } catch(_){if(mounted)setState(()=>result='Backup could not be created. No records changed.');}
    finally{if(mounted)setState(()=>busy=false);}
  }

  Future<void> restore() async {
    if(busy)return;
    setState((){busy=true;result=null;});
    bool committed=false;
    try {
      final selection=await FilePicker.pickFiles(allowMultiple:false,withData:false);
      if(selection==null||!mounted)return;
      final path=selection.files.single.path;
      if(path==null)throw const FormatException('Backup file unavailable');
      final snapshot=await RestoreSnapshot.read(path);
      if(!mounted)return;
      final confirm=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
        title:const Text('Replace company data?'),
        content:Text('Verified backup for ${snapshot.company}\n${snapshot.products} products, ${snapshot.parties} customers/suppliers, ${snapshot.documents} posted documents.\n\nThis replaces the entire local company. An integrity-checked copy of the current database will be kept privately before restoring. Export your current backup first if you need a separate copy.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Restore'))],
      ));
      if(confirm!=true||!mounted)return;
      final previous=await verifiedSnapshot();
      if(!mounted)return;
      setState(()=>snapshotPath=previous.path);
      await snapshot.replace(widget.db);committed=true;
      if(!mounted)return;
      setState(()=>result='Restore completed. Current company reloaded. Pre-restore backup kept locally.');
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Backup restored successfully.')));
      Navigator.pop(context,true);
    } catch (_){
      if(mounted)setState(()=>result=committed?'Backup restored. Return to the home screen to reload the company.':'Restore stopped. Existing records were not replaced. Select an intact NexaLedger v2, v3, v4, v5, v6, v7, v8, v9 or v10 database backup.');
    } finally {if(mounted)setState(()=>busy=false);}
  }

  @override
  Widget build(BuildContext context)=>Scaffold(floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.more,enabled:!busy),appBar:AppBar(title:const Text('Backup & restore')),body:ListView(padding:nexaPagePadding(context),children:[
    const NexaPageIntro(kicker:'Workspace / backup',title:'Backup & restore',subtitle:'Keep control of your own business data.'),
    NexaSectionCard(title:'Local snapshot',icon:Icons.backup_outlined,children:[
      const Text('Create a consistent database snapshot and check its integrity. This local copy is stored in app-private storage and may be lost if the app is uninstalled or the device is lost. Export a copy to trusted storage. Backups contain unencrypted business data.'),
    FilledButton(onPressed:busy?null:backup,child:Text(busy?'Please wait…':'Create local snapshot')),
    if(snapshotPath!=null)OutlinedButton(onPressed:busy?null:export,child:const Text('Export verified backup')),
    ]),
    NexaSectionCard(title:'Restore',icon:Icons.restore,children:[
    const Text('Restore verifies the selected database, references, posting rules and inventory value before asking to replace your local company. Current data is backed up first and the restore is atomic. Use only backups you trust.'),
    OutlinedButton(onPressed:busy?null:restore,child:const Text('Choose backup to restore')),
    ]),
    if(result!=null)SelectableText(result!),
  ]));
}
