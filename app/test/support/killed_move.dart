// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Moves the drafts of an earlier version as the app does when it starts, and
// kills itself at a given point: before any statement and before the end of any
// transaction, in either file. Started by former_drafts_test.dart as:
// killed_move <folder> <key> <point>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/src/start/former_drafts.dart';
import 'package:app/src/start/local_store.dart';
// The part of the account that keeps the drafts. All of it needs a server.
// ignore: implementation_imports
import 'package:app_matrix/src/work_store.dart';
import 'package:app_vault/testing.dart';
import 'package:sqflite_common/sqlite_api.dart';

const anna = '@anna:example.test';
const mainFile = 'app';
const workFile = 'matrix_work';

typedef Point = Future<void> Function();

final class _Stepped implements Database {
  _Stepped(this._db, this._point);

  final Database _db;
  final Point _point;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction t) action, {
    bool? exclusive,
  }) => _db.transaction((t) async {
    final result = await action(_SteppedTransaction(t, _point));
    await _point();
    return result;
  }, exclusive: exclusive);

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    await _point();
    await _db.execute(sql, arguments);
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) => _db.rawQuery(sql, arguments);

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
  }) => _db.query(table, where: where, whereArgs: whereArgs, orderBy: orderBy);

  /// Whatever else is needed has to be added here.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _SteppedTransaction implements Transaction {
  _SteppedTransaction(this._t, this._point);

  final Transaction _t;
  final Point _point;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    await _point();
    await _t.execute(sql, arguments);
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    await _point();
    return _t.delete(table, where: where, whereArgs: whereArgs);
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    await _point();
    return _t.insert(table, values, conflictAlgorithm: conflictAlgorithm);
  }

  /// Whatever else is needed has to be added here.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// What the app does with the two files when it starts.
Future<(LocalStore, WorkStore)> startWith(Database main, Database work) async {
  final store = await LocalStore.open(main);
  final drafts = await WorkStore.open(work);
  drafts.shared.device = 'PHONE';
  store.belongTo(anna);
  await moveFormerDrafts(store, (all) => drafts.moveDrafts(anna, all));
  return (store, drafts);
}

Future<void> main(List<String> arguments) async {
  final [folder, keyText, last] = arguments;
  var left = int.parse(last);
  Future<void> point() async {
    if (left-- > 0) return;
    Process.killPid(pid, ProcessSignal.sigkill);
    await Completer<void>().future;
  }

  final key = await testKey(base64Decode(keyText));
  Future<Database> open(String name) async =>
      _Stepped(await EncryptedDatabase.open('$folder/$name.db', key), point);
  await startWith(await open(mainFile), await open(workFile));
  // The end of the app is one of the points too.
  exit(0);
}
