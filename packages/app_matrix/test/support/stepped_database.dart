// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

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
    return _to.update(
      table,
      values,
      where: where,
      whereArgs: whereArgs,
      conflictAlgorithm: conflictAlgorithm,
    );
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
  void rawUpdate(String sql, [List<Object?>? arguments]) =>
      _to.rawUpdate(sql, arguments);

  @override
  void rawDelete(String sql, [List<Object?>? arguments]) =>
      _to.rawDelete(sql, arguments);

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

base class SteppedDatabase extends _Stepped implements Database {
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

/// One without encryption that says it has some, or no account would take it.
final class PlainDatabase extends SteppedDatabase {
  PlainDatabase(Database to) : super(to, _none);

  static Future<void> _none() async {}

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async => sql == 'PRAGMA cipher_status'
      ? const [
          {'cipher_status': '1'},
        ]
      : await super.rawQuery(sql, arguments);
}
