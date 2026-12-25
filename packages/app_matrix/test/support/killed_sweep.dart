// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Deletes on a workplace device and kills itself at a given point before one of
// the calls to its databases. Started by kept_killed_test.dart as:
// killed_sweep <package> <folder> <key> <task> <time> <point>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_vault/testing.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'fake_server.dart';
import 'storage.dart';

typedef Point = Future<void> Function();

/// Calls [_point] before every call.
abstract base class _Stepped implements DatabaseExecutor {
  _Stepped(this._point);

  final Point _point;
  DatabaseExecutor get _to;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    await _point();
    await _to.execute(sql, arguments);
  }

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async {
    await _point();
    return _to.rawInsert(sql, arguments);
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    await _point();
    return _to.insert(table, values, conflictAlgorithm: conflictAlgorithm);
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) => _to.query(
    table,
    distinct: distinct,
    columns: columns,
    where: where,
    whereArgs: whereArgs,
    groupBy: groupBy,
    having: having,
    orderBy: orderBy,
    limit: limit,
    offset: offset,
  );

  /// Also what writes, such as the end of a journal.
  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    if (sql.startsWith('PRAGMA')) await _point();
    return _to.rawQuery(sql, arguments);
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    await _point();
    return _to.rawUpdate(sql, arguments);
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    await _point();
    return _to.update(table, values, where: where, whereArgs: whereArgs);
  }

  @override
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) async {
    await _point();
    return _to.rawDelete(sql, arguments);
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    await _point();
    return _to.delete(table, where: where, whereArgs: whereArgs);
  }

  @override
  Batch batch() => _SteppedBatch(_to.batch(), _point);

  /// Whatever else is needed has to be added here.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _SteppedBatch implements Batch {
  _SteppedBatch(this._to, this._point);

  final Batch _to;
  final Point _point;

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    await _point();
    return _to.commit(noResult: noResult);
  }

  @override
  void execute(String sql, [List<Object?>? arguments]) =>
      _to.execute(sql, arguments);

  @override
  void rawInsert(String sql, [List<Object?>? arguments]) =>
      _to.rawInsert(sql, arguments);

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) => _to.insert(table, values, conflictAlgorithm: conflictAlgorithm);

  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _to.delete(table, where: where, whereArgs: whereArgs);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _SteppedTransaction extends _Stepped implements Transaction {
  _SteppedTransaction(this._to, super._point);

  @override
  final Transaction _to;
}

final class SteppedDatabase extends _Stepped implements Database {
  SteppedDatabase(this._to, super._point);

  @override
  final Database _to;

  @override
  Database get database => this;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction t) action, {
    bool? exclusive,
  }) => _to.transaction((t) async {
    final result = await action(_SteppedTransaction(t, _point));
    await _point();
    return result;
  }, exclusive: exclusive);

  @override
  Future<void> close() => _to.close();

  @override
  bool get isOpen => _to.isOpen;

  @override
  String get path => _to.path;
}

Future<void> main(List<String> arguments) async {
  final [root, folder, key, task, time, last] = arguments;
  await loadLibrary(root: root);
  final storage = Storage(Directory(folder), await testKey(base64Decode(key)));
  final server = FakeServer()..isOnline = task == 'end';
  var passed = 0;
  var isCounting = task == 'sweep';
  Future<void> point() async {
    if (!isCounting || passed++ < int.parse(last)) return;
    Process.killPid(pid, ProcessSignal.sigkill);
    await Completer<void>().future;
  }

  Future<Database> open(String name) async =>
      SteppedDatabase(await storage.open(name), point);
  final account = await MatrixAccount.open(
    profile: const WorkplaceProfile(KeptDays.seven),
    openDatabase: open,
    openSearchIndex: (name) => EncryptedSearchIndex.open(
      () => open(name),
      () => throw StateError('the index is there'),
    ),
    httpClient: server,
    now: () => DateTime.fromMillisecondsSinceEpoch(int.parse(time)),
    loadLibrary: () => loadLibrary(root: root),
  );
  isCounting = true;
  if (task.startsWith('!')) {
    await account.keptChats!.remove(task, loseUnsent: true);
  } else if (task == 'end') {
    // The token of the last session is none for this server.
    await account.reaches(AccountState.ended);
  }
  isCounting = false;
  stdout.writeln(passed);
  await stdout.flush();
  exit(0);
}
