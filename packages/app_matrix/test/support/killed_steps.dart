// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Opens a store and kills itself at a given point between two statements of its
// steps. Started by schema_steps_test.dart as:
// killed_steps <folder> <key> <store> <point>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_matrix/src/schema_steps.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:app_vault/testing.dart';
import 'package:sqflite_common/sqlite_api.dart';

typedef Point = Future<void> Function();

/// Calls [_point] before every statement and before the end of a transaction,
/// and [_ends] right before that end is written.
final class SteppedDatabase implements Database {
  SteppedDatabase(this._db, this._point, this._ends);

  final Database _db;
  final Point _point;
  final Point _ends;

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction t) action, {
    bool? exclusive,
  }) => _db.transaction((t) async {
    final result = await action(_SteppedTransaction(t, _point));
    await _point();
    await _ends();
    return result;
  }, exclusive: exclusive);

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

  /// Whatever else a store needs while it opens has to be added here.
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

  /// Whatever else a step needs has to be added here.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const sampleRows = 4000;

String sampleText(int id) => 'row $id ${'of a long text ' * 20}';

/// Two steps that move many rows from one table to another, as a real one may.
/// With the small cache of [main] SQLite writes to the file long before the end.
final sampleSteps = <SchemaStep>[
  (t) async {
    await t.execute('CREATE TABLE new (id INTEGER PRIMARY KEY, text TEXT)');
    for (var first = 0; first < sampleRows; first += sampleRows ~/ 4) {
      await t.execute(
        'INSERT INTO new SELECT * FROM old WHERE id >= ? AND id < ?',
        [first, first + sampleRows ~/ 4],
      );
    }
  },
  (t) async {
    await t.execute('ALTER TABLE new ADD COLUMN size INTEGER');
    await t.execute('UPDATE new SET size = length(text)');
    await t.execute('DROP TABLE old');
  },
];

Future<void> main(List<String> arguments) async {
  final [folder, key, store, last] = arguments;
  var left = int.parse(last);
  Future<void> point() async {
    if (left-- > 0) return;
    Process.killPid(pid, ProcessSignal.sigkill);
    await Completer<void>().future;
  }

  Future<void> say(String line) {
    stdout.writeln(line);
    return stdout.flush();
  }

  final db = await EncryptedDatabase.open(
    '$folder/$store.db',
    await testKey(base64Decode(key)),
  );
  final stepped = SteppedDatabase(db, point, () => say('ends'));
  await say('begins');
  switch (store) {
    case 'work':
      await WorkStore.open(stepped);
    case 'trust':
      await TrustStore.open(stepped);
    case 'sample':
      await db.execute('PRAGMA cache_size = 10');
      await takeSteps(stepped, sampleSteps);
  }
  await db.close();
  exit(0);
}
