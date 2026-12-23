// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'trust_store.dart';

/// The SDK's tables in our encrypted database. Without `fileStorageLocation`
/// and `secureStorage` the SDK keeps nothing anywhere else.
final class MatrixStore extends MatrixSdkDatabase {
  MatrixStore._(this._db, this._trust, this._access)
    : super.buildWithoutOpen('account', database: _access);

  /// What is left of an ended session: messages and the chats they are in.
  static const _messageTables = {
    'box_events',
    'box_timeline_fragments',
    'box_rooms',
    'box_room_members',
    'box_preload_room_states',
    'box_non_preload_room_states',
  };

  final Database _db;
  final TrustStore _trust;
  final _Access _access;

  static Future<MatrixStore> init(Database db, TrustStore trust) async {
    // The SDK would clear its cache for a newer version as for an older one.
    if ((await _tables(db)).contains('box_client')) {
      final rows = await db.query(
        'box_client',
        columns: ['v'],
        where: "k = 'version'",
      );
      final version = rows.isEmpty ? 0 : int.parse(rows.single['v']! as String);
      if (version > MatrixSdkDatabase.version) {
        throw const AccountException(AccountFailure.startFailed);
      }
    }
    final store = MatrixStore._(db, trust, _Access(db));
    await store.open();
    return store;
  }

  /// Ends the access of one session once its running writes are done. Work of
  /// the SDK that is still waiting for the server fails from now on, so that it
  /// cannot write into what was deleted or belongs to the next session. The
  /// database itself stays open.
  @override
  Future<void> close() => transaction(() async => _access.isClosed = true);

  /// Every state of a chat the SDK learns about passes here.
  @override
  Future<void> storeEventUpdate(
    RoomId roomId,
    StrippedStateEvent event,
    EventUpdateType type,
    Client client,
  ) async {
    _access.require();
    if (event.type == EventTypes.Encryption) {
      await _trust.rememberEncryptedRoom(roomId);
    }
    await super.storeEventUpdate(roomId, event, type, client);
  }

  /// With the keys, which tell who wrote a message.
  @override
  Future<List<Event>> getEventList(
    Room room, {
    int start = 0,
    bool onlySending = false,
    int? limit,
  }) async {
    final events = await super.getEventList(
      room,
      start: start,
      onlySending: onlySending,
      limit: limit,
    );
    for (final event in events) {
      if (event.originalSource?.content['session_id'] case final String id) {
        await room.client.encryption?.keyManager.loadInboundGroupSession(
          room.id,
          id,
        );
      }
    }
    return events;
  }

  /// Every list of devices the SDK learns about passes here.
  @override
  Future<void> storeDeviceKeysList(DeviceKeysList deviceKeysList) async {
    _access.require();
    final masterKey = deviceKeysList.masterKey?.publicKey;
    if (masterKey != null) {
      await _trust.remember(deviceKeysList.userId, masterKey);
    }
    await super.storeDeviceKeysList(deviceKeysList);
  }

  /// IDs of the messages that are not sent, by room and oldest first. Read
  /// past the SDK, which would load every chat for this.
  Future<Map<RoomId, List<EventId>>> unsentIds() async {
    final rows = await _db.query(
      'box_timeline_fragments',
      where: "k LIKE '%|SENDING'",
    );
    return {
      for (final row in rows)
        RoomId(TupleKey.fromString(row['k']! as String).parts.first): [
          for (final id in (jsonDecode(row['v']! as String) as List).reversed)
            EventId(id as String),
        ],
    };
  }

  /// The SDK calls this when [clear] fails, and would delete the file.
  @override
  Future<void> delete() => wipe(_db);

  static Future<void> wipe(Database db, {bool keepMessages = false}) async {
    final tables = await _tables(db);
    await db.transaction((t) async {
      for (final table in tables) {
        if (!keepMessages || !_messageTables.contains(table)) {
          await t.delete(table);
        }
      }
    });
    // Otherwise the old pages stay in the journal for a while.
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  static Future<Set<String>> _tables(Database db) async => {
    for (final row in await db.query(
      'sqlite_master',
      columns: ['name'],
      where: "type = 'table' AND name LIKE 'box_%'",
    ))
      row['name']! as String,
  };
}

/// The database as one session of the SDK sees it: the calls its tables use.
final class _Access implements Database {
  _Access(this._db);

  final Database _db;
  var isClosed = false;

  Database require() =>
      isClosed ? throw const AccountException(AccountFailure.wrongState) : _db;

  @override
  Batch batch() => require().batch();

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async => require().insert(
    table,
    values,
    nullColumnHack: nullColumnHack,
    conflictAlgorithm: conflictAlgorithm,
  );

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async => require().delete(table, where: where, whereArgs: whereArgs);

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
  }) async => require().query(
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

  // The SDK uses nothing else. A new call after an update fails in the tests.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
