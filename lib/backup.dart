import 'dart:io';
import 'package:share_plus/share_plus.dart';
import 'ios_share_origin.dart';
import 'package:flutter/material.dart';
import 'workspace_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:file_picker/file_picker.dart';
import 'restore.dart';
import 'company_reset.dart';
import 'reset_confirmation.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({super.key,required this.db});
  final Database db;
  @override
  State<BackupPage> createState()=>_BackupPageState();
}
class _BackupPageState extends State<BackupPage>{
  bool busy=false,companyExists=false;
  String? result;
  String? snapshotPath;
  @override
  void initState(){super.initState();checkCompany();findLatestBackup();}
  Future<void> checkCompany() async {
    try{
      final exists=canResetCompany(widget.db)&&(await widget.db.query('company',columns:['id'],limit:1)).isNotEmpty;
      if(mounted)setState(()=>companyExists=exists);
    }catch(_){}
  }
  Future<void> findLatestBackup() async {
    try{
      final files=await companyLocalBackups(widget.db);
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
    try {await Share.shareXFiles([XFile(path)],subject:'NexaLedger database backup',sharePositionOrigin:nexaShareOrigin(context));}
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

  Future<String?> chooseLocalSnapshot() async {
    final files=await companyLocalBackups(widget.db);
    if(!mounted)return null;
    if(files.isEmpty){setState(()=>result='No private local snapshots yet.');return null;}
    return showDialog<String>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Choose a private local snapshot'),
      content:SizedBox(width:420,height:300,child:ListView.builder(itemCount:files.length,itemBuilder:(context,index){
        final file=files[index],name=p.basename(file.path);
        final stamp=int.tryParse(RegExp(r'^nexaledger-([0-9]+)\.db$').firstMatch(name)?.group(1)??'');
        String title=name;
        if(stamp!=null)try{
          final date=DateTime.fromMicrosecondsSinceEpoch(stamp);
          final day=MaterialLocalizations.of(context).formatFullDate(date);
          final time=MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(date),alwaysUse24HourFormat:true);
          title='$day · $time';
        }catch(_){}
        return ListTile(title:Text(title),subtitle:Text(name),onTap:()=>Navigator.pop(context,file.path));
      })),
      actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel'))],
    ));
  }

  Future<void> resetCompany() async {
    if(busy||!companyExists)return;
    setState((){busy=true;result=null;});
    bool committed=false;
    try{
      final plan=await CompanyResetPlan.prepare(widget.db);
      if(!mounted)return;
      // The confirmed private backup is immediately available for export,
      // even if the user decides not to clear any records.
      setState(()=>snapshotPath=plan.backup.file.path);
      final phrase=await showDialog<String>(context:context,builder:(_)=>ResetCompanyConfirmDialog(
        company:plan.company,products:plan.products,contacts:plan.contacts,documents:plan.documents,
        backupName:p.basename(plan.backup.file.path),
      ));
      if(phrase!='RESET'||!mounted)return;
      await plan.reset(phrase!);committed=true;
      if(!mounted)return;
      final nav=Navigator.of(context);
      setState((){busy=false;companyExists=false;result='Company reset complete. Fresh recovery backup retained.';});
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Company reset. Private recovery backup kept.')));
      await WidgetsBinding.instance.endOfFrame;
      if(!mounted)return;
      // Reset may have been opened from Finance or Settings. Reload the
      // CompanyHome using the existing result contract, then return to setup.
      nav.pop(true);
      nav.popUntil((route)=>route.isFirst);
    }catch(_){
      if(mounted)setState(()=>result=committed?'Company reset completed. Return home to set up or restore your company.':'Reset stopped. Company records were not changed. A fresh verified backup and unchanged data are required.');
    }finally{if(mounted)setState(()=>busy=false);}
  }

  Future<void> restore({bool local=false}) async {
    if(busy)return;
    setState((){busy=true;result=null;});
    bool committed=false;
    try {
      String? path;
      if(local){
        path=await chooseLocalSnapshot();
      }else{
        final selection=await FilePicker.pickFiles(allowMultiple:false,withData:false);
        if(selection==null||!mounted)return;
        path=selection.files.single.path;
        if(path==null)throw const FormatException('Backup file unavailable');
      }
      if(path==null||!mounted)return;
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
      setState((){busy=false;result='Restore completed. Current company reloaded. Pre-restore backup kept locally.';});
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Backup restored successfully.')));
      await WidgetsBinding.instance.endOfFrame;
      if(mounted)Navigator.pop(context,true);
    } catch (_){
      if(mounted)setState(()=>result=committed?'Backup restored. Return to the home screen to reload the company.':'Restore stopped. Existing records were not replaced. Select an intact NexaLedger v2, v3, v4, v5, v6, v7, v8, v9, v10 or v11 database backup.');
    } finally {if(mounted)setState(()=>busy=false);}
  }

  @override
  Widget build(BuildContext context)=>PopScope(canPop:!busy,child:Scaffold(floatingActionButton:nexaWorkspaceMenu(context,WorkspaceSection.more,enabled:!busy),appBar:AppBar(title:const Text('Backup & restore')),body:ListView(padding:nexaPagePadding(context),children:[
    const NexaPageIntro(kicker:'Workspace / backup',title:'Backup & restore',subtitle:'Keep control of your own business data.'),
    NexaSectionCard(title:'Local snapshot',icon:Icons.backup_outlined,children:[
      const Text('Create a consistent database snapshot and check its integrity. This local copy is stored in app-private storage and may be lost if the app is uninstalled or the device is lost. Export a copy to trusted storage. Backups contain unencrypted business data.'),
    FilledButton(onPressed:busy?null:backup,child:Text(busy?'Please wait…':'Create local snapshot')),
    if(snapshotPath!=null)OutlinedButton(onPressed:busy?null:export,child:const Text('Export verified backup')),
    ]),
    NexaSectionCard(title:'Restore',icon:Icons.restore,children:[
    const Text('Restore verifies the selected database, references, posting rules and inventory value before asking to replace your local company. Current data is backed up first and the restore is atomic. Use only backups you trust.'),
    OutlinedButton(onPressed:busy?null:()=>restore(),child:const Text('Choose backup to restore')),
    OutlinedButton(key:const Key('restore-local-snapshot'),onPressed:busy?null:()=>restore(local:true),child:const Text('Restore private local snapshot')),
    ]),
    NexaSectionCard(title:'Reset company',icon:Icons.warning_amber_outlined,children:[
      const Text('Erase the current company and all of its posted records, products, stock and contacts. A fresh fully restorable private backup is required, followed by a separate typed confirmation and five-second countdown. Backups, app lock and appearance are kept.'),
      OutlinedButton(key:const Key('reset-company'),style:OutlinedButton.styleFrom(foregroundColor:Theme.of(context).colorScheme.error),onPressed:busy||!companyExists?null:resetCompany,child:const Text('Reset company')),
      if(!companyExists)const Text('No active company to reset.'),
    ]),
    if(result!=null)SelectableText(result!),
  ])));
}
