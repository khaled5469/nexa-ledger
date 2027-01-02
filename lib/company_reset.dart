import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'agriculture_demo.dart';
import 'restore.dart';

/// The reset is only supported on the persistent real company, never a demo
/// DB or a path-free transient DB. Existing backup files remain untouched.
bool canResetCompany(Database db) =>
    db.isOpen && !isAgricultureDemo(db) && p.isAbsolute(db.path);

Directory companyBackupDirectory(Database db) =>
    Directory(p.join(p.dirname(db.path), 'backups'));

Future<List<File>> companyLocalBackups(Database db) async {
  if (!canResetCompany(db)) return [];
  final dir = companyBackupDirectory(db);
  if (!await dir.exists()) return [];
  final files = await dir
      .list(followLinks: false)
      .where((f) =>
          f is File &&
          RegExp(r'^nexaledger-[0-9]+\.db$').hasMatch(p.basename(f.path)))
      .cast<File>()
      .toList();
  files.sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
  return files;
}

class VerifiedCompanyBackup {
  VerifiedCompanyBackup._(this.file, this._snapshot, this._digest);
  final File file;
  final RestoreSnapshot _snapshot;
  final String _digest;
}

Future<String> _digest(File file) async {
  final length = await file.length();
  if (length < 100 || length > RestoreSnapshot.maxBytes)
    throw const FormatException('Backup size is unsupported.');
  return (await sha256.bind(file.openRead()).first).toString();
}

/// Consistent SQLite snapshot, fully restorable under the app's known schema.
/// Stage privately and publish to a fresh reserved filename only after
/// validation. Never remove or overwrite an existing recovery copy.
Future<VerifiedCompanyBackup> createVerifiedCompanyBackup(Database db,
    {DatabaseFactory? factory}) async {
  if (!canResetCompany(db))
    throw StateError('Only a persistent real company may create this backup.');
  final dir = companyBackupDirectory(db);
  await dir.create(recursive: true);
  final staging = await dir.createTemp('.snapshot-');
  File? reserved;
  bool retained = false;
  try {
    final source = File(p.join(staging.path, 'snapshot.db'));
    await db.execute('VACUUM INTO ?', [source.path]);
    final snapshot = await RestoreSnapshot.read(source.path, factory: factory);
    final digest = await _digest(source);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < 1000; i++) {
      final candidate = File(p.join(dir.path, 'nexaledger-${suffix + i}.db'));
      try {
        await candidate.create(exclusive: true);
        reserved = candidate;
        break;
      } on FileSystemException {
        if (!await candidate.exists()) rethrow;
      }
    }
    if (reserved == null)
      throw StateError('Could not reserve a new backup filename.');
    final target = await source.rename(reserved.path);
    // VACUUM INTO alone need not sync its output. Explicitly flush the
    // final recovery file before allowing a destructive transaction.
    final handle = await target.open(mode: FileMode.append);
    try {
      await handle.flush();
    } finally {
      await handle.close();
    }
    if (await _digest(target) != digest)
      throw StateError('Backup bytes changed while retaining the snapshot.');
    retained = true;
    return VerifiedCompanyBackup._(target, snapshot, digest);
  } finally {
    if (!retained && reserved != null) {
      try {
        if (await reserved.exists()) await reserved.delete();
      } catch (_) {}
    }
    try {
      await staging.delete(recursive: true);
    } catch (_) {}
  }
}

bool _sameRows(List<Map<String, Object?>> a, List<Map<String, Object?>> b,
    List<String> columns) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final x = a[i], y = b[i];
    if (x.length != columns.length || y.length != columns.length) return false;
    for (final c in columns) {
      if (!x.containsKey(c) || !y.containsKey(c) || x[c] != y[c]) return false;
    }
  }
  return true;
}

/// A single-use authorization plan binds the exact fully verified private
/// backup to the subsequently confirmed reset. Any changed, missing or newly
/// invalid data fails closed; comparison and all deletes share one exclusive
/// SQLite transaction. No call may ever clear a demo's DB or preferences.
class CompanyResetPlan {
  CompanyResetPlan._(this._db, this.backup, this._factory);
  final Database _db;
  final VerifiedCompanyBackup backup;
  final DatabaseFactory? _factory;
  bool _attempted = false;
  String get company => backup._snapshot.company;
  int get products => backup._snapshot.products;
  int get contacts => backup._snapshot.parties;
  int get documents => backup._snapshot.documents;

  static Future<CompanyResetPlan> prepare(Database db,
      {DatabaseFactory? factory}) async {
    if (!canResetCompany(db))
      throw StateError('Reset is unavailable for this workspace.');
    final rows = await db.query('company', columns: ['id'], limit: 2);
    if (rows.length != 1)
      throw StateError('There is no established company to reset.');
    final backup = await createVerifiedCompanyBackup(db, factory: factory);
    if (backup._snapshot.tables['company']!.length != 1)
      throw StateError('The company changed before backup completed.');
    return CompanyResetPlan._(db, backup, factory);
  }

  Future<void> reset(String confirmation) async {
    if (confirmation != 'RESET') throw ArgumentError('Type RESET to confirm.');
    if (_attempted || !canResetCompany(_db))
      throw StateError('Prepare a new reset confirmation.');
    _attempted = true;
    // Re-read the retained file before clearing anything. Ensure it contains
    // precisely the same data that the user reviewed in the confirmation.
    if (await _digest(backup.file) != backup._digest)
      throw StateError('The recovery backup changed.');
    final snapshot =
        await RestoreSnapshot.read(backup.file.path, factory: _factory);
    final expected = backup._snapshot;
    if (snapshot.version != expected.version ||
        RestoreSnapshot.columns.entries.any((e) => !_sameRows(
            snapshot.tables[e.key]!, expected.tables[e.key]!, e.value)))
      throw StateError('The recovery backup no longer matches.');
    await _db.transaction((tx) async {
      final version =
          (await tx.rawQuery('PRAGMA user_version')).single.values.single;
      final fk =
          (await tx.rawQuery('PRAGMA foreign_keys')).single.values.single;
      if (version != snapshot.version || fk != 1)
        throw StateError('Company schema or reference checks changed.');
      final schemas = await tx.rawQuery(
          "SELECT name,type FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'");
      final names = schemas
          .where((r) => r['type'] == 'table' && r['name'] != 'android_metadata')
          .map((r) => r['name'])
          .toSet();
      final columns = RestoreSnapshot.columns;
      if (names.length != columns.length ||
          !names.containsAll(columns.keys) ||
          schemas.any((r) => r['type'] == 'view' || r['type'] == 'trigger')) {
        throw StateError('Unsupported company schema. Reset stopped.');
      }
      for (final e in columns.entries) {
        final info = await tx.rawQuery('PRAGMA table_info(${e.key})');
        if (info.length != e.value.length ||
            !info.map((r) => r['name']).toSet().containsAll(e.value))
          throw StateError('Company schema changed.');
        final rows = await tx.query(e.key,
            columns: e.value,
            orderBy: 'id',
            limit: RestoreSnapshot.limits[e.key]! + 1);
        if (!_sameRows(rows, snapshot.tables[e.key]!, e.value))
          throw StateError(
              'Company data changed since the backup. Prepare a new reset.');
      }
      if ((await tx.rawQuery('PRAGMA foreign_key_check')).isNotEmpty)
        throw StateError('Company references need review.');
      // Children first, parents last; use exactly the backup's known schema.
      for (final table in columns.keys.toList().reversed) {
        await tx.delete(table);
      }
      for (final table in columns.keys) {
        if ((await tx.query(table, columns: ['id'], limit: 1)).isNotEmpty)
          throw StateError('Reset left records behind.');
      }
      final integrity = await tx.rawQuery('PRAGMA integrity_check');
      if (integrity.length != 1 ||
          integrity.single.values.single != 'ok' ||
          (await tx.rawQuery('PRAGMA foreign_key_check')).isNotEmpty)
        throw StateError('Reset integrity checks failed.');
      // Check the retained recovery file while the transaction is still
      // uncommitted so loss or alteration at this point also rolls it back.
      if (await _digest(backup.file) != backup._digest)
        throw StateError('Recovery backup is unavailable. Reset stopped.');
    }, exclusive: true);
  }
}
