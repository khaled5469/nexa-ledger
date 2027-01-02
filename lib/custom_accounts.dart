import 'package:sqflite/sqflite.dart';

import 'ledger.dart';

const customExpenseFirst = 6001;
const customExpenseLast = 6099;
const customExpenseGroup = 'expense';
const customExpensePostingKinds={'manual_journal','manual_journal_reversal','expense','cash_reversal'};
const customExpenseColumns = [
  'id',
  'name',
  'name_key',
  'account_group',
  'archived',
  'created_at',
  'updated_at',
];

Future<void> migrateCustomExpenses(DatabaseExecutor db) => db.execute(
      "CREATE TABLE custom_expense_accounts(id INTEGER PRIMARY KEY CHECK(id BETWEEN 6001 AND 6099), name TEXT NOT NULL CHECK(length(name) BETWEEN 1 AND 100), name_key TEXT NOT NULL UNIQUE, account_group TEXT NOT NULL CHECK(account_group='expense'), archived INTEGER NOT NULL CHECK(archived IN (0,1)), created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    );

String customExpenseName(String input) {
  if (RegExp(r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]').hasMatch(input))
    throw ArgumentError('Enter an account name without control characters.');
  final name = input.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (name.isEmpty || name.length > 100)
    throw ArgumentError('Enter an account name (1–100 characters).');
  if (accounts.values.any((n) => n.toLowerCase() == name.toLowerCase()))
    throw ArgumentError('That name belongs to a built-in account.');
  return name;
}

class CustomExpenseAccount {
  CustomExpenseAccount._(
    this.id,
    this.name,
    this.archived,
    this.createdAt,
    this.updatedAt,
  );
  final int id;
  String get code => id.toString();
  final String name;
  final bool archived;
  final String createdAt, updatedAt;
  Map<String, Object?> get row => {
        'id': id,
        'name': name,
        'name_key': name.toLowerCase(),
        'account_group': customExpenseGroup,
        'archived': archived ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };
  static bool validStamp(Object? value) {
    if (value is! String) return false;
    final date = DateTime.tryParse(value);
    return date != null && date.isUtc && date.toIso8601String() == value;
  }

  static List<CustomExpenseAccount> validateRows(
    List<Map<String, Object?>> rows,
  ) {
    if (rows.length > 99)
      throw const FormatException('Too many expense accounts.');
    final ids = <int>{}, names = <String>{}, result = <CustomExpenseAccount>[];
    for (final r in rows) {
      final id = r['id'],
          name = r['name'],
          archived = r['archived'],
          created = r['created_at'],
          updated = r['updated_at'];
      if (id is! int ||
          id < customExpenseFirst ||
          id > customExpenseLast ||
          !ids.add(id) ||
          name is! String ||
          r['account_group'] != customExpenseGroup ||
          archived is! int ||
          ![0, 1].contains(archived) ||
          !validStamp(created) ||
          !validStamp(updated) ||
          DateTime.parse(updated as String)
              .isBefore(DateTime.parse(created as String)))
        throw const FormatException('Invalid custom expense account.');
      try {
        if (customExpenseName(name) != name)
          throw const FormatException('Invalid expense name.');
      } catch (_) {
        throw const FormatException('Invalid expense name.');
      }
      final key = name.toLowerCase();
      if (r['name_key'] != key || !names.add(key))
        throw const FormatException(
          'Duplicate or invalid expense account name.',
        );
      result.add(
        CustomExpenseAccount._(id, name, archived == 1, created, updated),
      );
    }
    return List.unmodifiable(result);
  }
}

/// Older fixture/backup schemas have no custom chart; current schema must
/// contain the table, and unknown codes are never accepted just by prefix.
Future<List<CustomExpenseAccount>> readCustomExpenses(
  DatabaseExecutor db,
) async {
  final version =
      (await db.rawQuery('PRAGMA user_version')).single.values.single as int;
  if (version < 13) return const [];
  return CustomExpenseAccount.validateRows(
    await db.query('custom_expense_accounts', orderBy: 'id', limit: 100),
  );
}

Map<String, String> chartNames(Iterable<CustomExpenseAccount> custom) {
  final names = {...accounts, for (final a in custom) a.code: a.name};
  final codes = names.keys.toList()..sort();
  return Map.unmodifiable({for (final code in codes) code: names[code]!});
}

bool sameCustomExpenses(
  List<CustomExpenseAccount> a,
  List<CustomExpenseAccount> b,
) =>
    a.length == b.length &&
    a.indexed.every(
      (p) => p.$2.row.entries.every((e) => b[p.$1].row[e.key] == e.value),
    );

class CustomExpenseChart {
  const CustomExpenseChart(this.db);
  final Database db;
  Future<List<CustomExpenseAccount>> load() =>
      db.transaction(readCustomExpenses, exclusive: false);
  Future<Map<String, Object?>> _requireCompany(DatabaseExecutor tx) async {
    final rows = await tx.query('company', limit: 2);
    if (rows.length != 1) throw StateError('Set up a company first.');
    return rows.single;
  }

  Future<CustomExpenseCreateReview> reviewCreate(
      {required int code, required String name}) async {
    final normalized = customExpenseName(name);
    if (code < customExpenseFirst || code > customExpenseLast)
      throw ArgumentError('Choose a code from 6001 to 6099.');
    return db.transaction((tx) async {
      final company = await _requireCompany(tx),
          current = await readCustomExpenses(tx);
      await _ensureAvailable(tx, current, code, normalized);
      return CustomExpenseCreateReview._(
          this, company, current, code, normalized);
    });
  }

  Future<void> create({required int code, required String name}) async =>
      (await reviewCreate(code: code, name: name)).post();
  Future<void> _ensureAvailable(DatabaseExecutor tx,
      List<CustomExpenseAccount> current, int code, String normalized) async {
    if (current.any((a) =>
        a.id == code || a.name.toLowerCase() == normalized.toLowerCase()))
      throw StateError(
          'Account code or name already exists, including archived accounts.');
    if ((await tx.query('journal',
            columns: ['id'],
            where: 'account=?',
            whereArgs: [code.toString()],
            limit: 1))
        .isNotEmpty)
      throw StateError('Account code already has journal history.');
  }

  Future<void> setArchived(CustomExpenseAccount expected, bool archived) async {
    await db.transaction((tx) async {
      await _requireCompany(tx);
      final current = await readCustomExpenses(tx),
          same = current.where((a) => a.id == expected.id).toList();
      if (same.length != 1 ||
          !sameCustomExpenses(same, [expected]) ||
          same.single.archived == archived)
        throw StateError('Account changed. Refresh before updating.');
      final now = DateTime.now().toUtc().toIso8601String();
      if (DateTime.parse(now).isBefore(DateTime.parse(expected.updatedAt)))
        throw StateError('Device clock is earlier than the last update.');
      if (await tx.update(
            'custom_expense_accounts',
            {'archived': archived ? 1 : 0, 'updated_at': now},
            where: 'id=?',
            whereArgs: [expected.id],
          ) !=
          1) throw StateError('Account changed.');
    });
  }
}

/// Read-only preview is single-use, tied to the reviewed company and chart.
class CustomExpenseCreateReview {
  CustomExpenseCreateReview._(
      this._chart, this._company, this._before, this.code, this.name);
  final CustomExpenseChart _chart;
  final Map<String, Object?> _company;
  final List<CustomExpenseAccount> _before;
  final int code;
  final String name;
  bool _attempted = false;
  Future<void> post() async {
    if (_attempted) throw StateError('Review already used.');
    _attempted = true;
    await _chart.db.transaction((tx) async {
      final nowCompany = await _chart._requireCompany(tx),
          nowChart = await readCustomExpenses(tx);
      if (nowCompany.length != _company.length ||
          !_company.entries.every((e) =>
              nowCompany.containsKey(e.key) && nowCompany[e.key] == e.value) ||
          !sameCustomExpenses(nowChart, _before))
        throw StateError('Company or chart changed. Review again.');
      await _chart._ensureAvailable(tx, nowChart, code, name);
      final stamp = DateTime.now().toUtc().toIso8601String();
      await tx.insert('custom_expense_accounts',
          CustomExpenseAccount._(code, name, false, stamp, stamp).row);
    });
  }
}
