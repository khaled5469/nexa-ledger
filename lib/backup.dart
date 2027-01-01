import 'dart:io';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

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
  Future<void> export() async {
    final path=snapshotPath;
    if(path==null||busy)return;
    try { await Share.shareXFiles([XFile(path)],subject:'NexaLedger database backup'); }
    catch(e){if(mounted)setState(()=>result='Export failed: $e');}
  }
  Future<void> backup() async {
    if(busy)return;
    setState(()=>busy=true);
    File? target;
    try {
      final dir=Directory(p.join(p.dirname(widget.db.path),'backups'));
      await dir.create(recursive:true);
      final path=p.join(dir.path,'nexaledger-${DateTime.now().microsecondsSinceEpoch}.db');
      target=File(path);
      await widget.db.execute('VACUUM INTO ?', [path]);
      final copy=await openDatabase(path,readOnly:true,singleInstance:false);
      try {
        final check=await copy.rawQuery('PRAGMA integrity_check');
        if(check.length!=1||check.single.values.first!='ok')throw StateError('Backup integrity check failed');
      }finally{await copy.close();}
      final bytes=await target.length();
      if(mounted)setState((){snapshotPath=path;result='Verified local snapshot: $path ($bytes bytes)';});
    }catch(e){
      if(target!=null&&await target.exists())await target.delete();
      if(mounted)setState(()=>result='Backup failed: $e');
    }finally{if(mounted)setState(()=>busy=false);}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Local backup')),body:ListView(padding:const EdgeInsets.all(16),children:[
    const Text('Create a consistent database snapshot and check its integrity. This local copy is stored in app-private storage and may be lost if the app is uninstalled or the device is lost. Export a copy to trusted storage. Backups contain unencrypted business data. Restore is not yet supported.'),
    FilledButton(onPressed:busy?null:backup,child:Text(busy?'Creating snapshot…':'Create local snapshot')),
    if(snapshotPath!=null) OutlinedButton(onPressed:busy?null:export,child:const Text('Export verified backup')),
    if(result!=null)SelectableText(result!),
  ]));
}
