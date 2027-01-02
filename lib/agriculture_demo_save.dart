import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'ios_share_origin.dart';
import 'package:sqflite/sqflite.dart';

import 'agriculture_demo.dart';
import 'restore.dart';
import 'workspace_ui.dart';

const agricultureDemoSaveName = 'Sri-Lenggeng-agriculture-demo.nexademo';
const _format = 'NEXALEDGER_AGRICULTURE_DEMO_ONLY';
const _fileLimit = 72 * 1024 * 1024;

/// Wrapper intentionally is NOT a valid SQLite file. The ordinary real-company
/// restore reader cannot ingest it, even if somebody selects it by mistake.
Future<void> writeAgricultureDemoSave(Database db, File destination) async {
  if (!isAgricultureDemo(db))
    throw StateError('Only the isolated demo can be exported in this format.');
  final dir = await Directory.systemTemp.createTemp('nexa-demo-save-');
  try {
    final path = '${dir.path}/demo.db';
    await db.execute('VACUUM INTO ?', [path]);
    final snapshotFile = File(path);
    final length = await snapshotFile.length();
    if (length < 100 || length > RestoreSnapshot.maxBytes)
      throw const FormatException('Demo save is too large or invalid.');
    final copy = await snapshotFile.readAsBytes();
    if (copy.isEmpty || copy.length > RestoreSnapshot.maxBytes)
      throw const FormatException('Demo save is too large.');
    await destination.writeAsString(
        jsonEncode({
          'format': _format,
          'version': 1,
          'company': agricultureDemoCompany,
          'sha256': sha256.convert(copy).toString(),
          'sqlite': base64Encode(copy),
        }),
        flush: true);
  } finally {
    await dir.delete(recursive: true);
  }
}

class AgricultureDemoSave {
  AgricultureDemoSave._(this._snapshot);
  final RestoreSnapshot _snapshot;
  int get documentCount => _snapshot.documents;
  int get productCount => _snapshot.products;
  static Future<AgricultureDemoSave> read(String path,
      {DatabaseFactory? factory}) async {
    final file = File(path), size = await file.length();
    if (size < 100 || size > _fileLimit)
      throw const FormatException('Demo save file size is unsupported.');
    final parsed = jsonDecode(await file.readAsString());
    if (parsed is! Map ||
        parsed['format'] != _format ||
        parsed['version'] != 1 ||
        parsed['company'] != agricultureDemoCompany ||
        parsed['sqlite'] is! String ||
        parsed['sha256'] is! String) {
      throw const FormatException(
          'Select a NexaLedger agriculture demo save, not a real backup.');
    }
    final bytes = base64Decode(parsed['sqlite'] as String);
    if (bytes.length > RestoreSnapshot.maxBytes ||
        sha256.convert(bytes).toString() != parsed['sha256']) {
      throw const FormatException(
          'Demo save file did not pass integrity verification.');
    }
    final dir = await Directory.systemTemp.createTemp('nexa-demo-read-');
    try {
      final copy = File('${dir.path}/sample.db');
      await copy.writeAsBytes(bytes, flush: true);
      final snapshot = await RestoreSnapshot.read(copy.path, factory: factory);
      if (![10, 11].contains(snapshot.version) || snapshot.company != agricultureDemoCompany)
        throw const FormatException('Unsupported demo data.');
      return AgricultureDemoSave._(snapshot);
    } finally {
      await dir.delete(recursive: true);
    }
  }

  Future<void> replaceDemo(Database db) async {
    if (!isAgricultureDemo(db))
      throw StateError('A demo save cannot replace a real company.');
    await _snapshot.replace(db);
  }
}

class AgricultureDemoSavePage extends StatefulWidget {
  const AgricultureDemoSavePage(
      {super.key, required this.db, this.factory, this.pickFile});
  final Database db;
  final DatabaseFactory? factory;
  // Test and platform seam: callers may supply a local file picker.
  final Future<String?> Function()? pickFile;
  @override
  State<AgricultureDemoSavePage> createState() =>
      _AgricultureDemoSavePageState();
}

class _AgricultureDemoSavePageState extends State<AgricultureDemoSavePage> {
  bool busy = false;
  String? message;
  Future<void> exportDemo() async {
    if (busy || !isAgricultureDemo(widget.db)) return;
    setState(() {
      busy = true;
      message = null;
    });
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('nexa-demo-export-');
      final file = File('${dir.path}/$agricultureDemoSaveName');
      await writeAgricultureDemoSave(widget.db, file);
      await AgricultureDemoSave.read(file.path, factory: widget.factory);
      if (!mounted) return;
      await Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/octet-stream')],
          subject: 'Sri Lenggeng — fictional agriculture demo save',
          sharePositionOrigin: nexaShareOrigin(context));
      if (mounted)
        setState(() => message =
            'Demo save verified. Keep the file if you want to resume your practice session.');
    } catch (_) {
      if (mounted)
        setState(() => message =
            'Could not export the demo save. Your data is unchanged.');
    } finally {
      if (dir != null)
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importDemo() async {
    if (busy || !isAgricultureDemo(widget.db)) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      String? path;
      if (widget.pickFile != null) {
        path = await widget.pickFile!();
      } else {
        final picked =
            await FilePicker.pickFiles(allowMultiple: false, withData: false);
        if (picked == null) return;
        path = picked.files.single.path;
        if (path == null) throw const FormatException('Save file unavailable.');
      }
      if (path == null || !mounted) return;
      final snapshot =
          await AgricultureDemoSave.read(path, factory: widget.factory);
      if (!mounted) return;
      final confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                title: const Text('Replace demo practice records?'),
                content: Text(
                    'Verified Sri Lenggeng demo: ${snapshot.productCount} products and ${snapshot.documentCount} posted documents. This replaces only the current temporary demo. Your real company and real backups are untouched.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Load demo save'))
                ],
              ));
      if (confirm != true || !mounted) return;
      await snapshot.replaceDemo(widget.db);
      if (mounted) {
        // Re-enable route popping before returning to the actual company
        // home. The caller refreshes the dashboard after the route returns.
        setState(() => busy = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Demo save loaded. Real company unchanged.')));
        await WidgetsBinding.instance.endOfFrame;
        if (mounted) Navigator.pop(context);
      }
    } catch (_) {
      if (mounted)
        setState(() => message =
            'Could not load this demo save. No records were replaced.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Demo save file')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const NexaPageIntro(
              kicker: 'Practice / save',
              title: 'Sri Lenggeng demo',
              subtitle: 'Save or resume fictional practice data only.'),
          NexaSectionCard(
              title: 'Export demo',
              icon: Icons.save_alt,
              children: [
                const Text(
                    'Create a verified .nexademo file. It is not a real company backup and cannot be loaded into the real company. Keep it privately if you add any personal practice details.'),
                FilledButton(
                    key: const Key('export-agri-demo'),
                    onPressed: busy ? null : exportDemo,
                    child: const Text('Export demo save')),
              ]),
          NexaSectionCard(title: 'Load demo', icon: Icons.restore, children: [
            const Text(
                'Replace the current temporary demo using a verified .nexademo file.'),
            OutlinedButton(
                key: const Key('load-agri-demo'),
                onPressed: busy ? null : importDemo,
                child: const Text('Choose demo save file')),
          ]),
          if (busy) const Center(child: CircularProgressIndicator()),
          if (message != null) Text(message!),
        ]),
      ));
}
