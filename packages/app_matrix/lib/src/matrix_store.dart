// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
// Needed for an override, but not exported.
// ignore: implementation_imports
import 'package:matrix/encryption/utils/ssss_cache.dart';
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'file_transfers.dart';
import 'link_preview_event.dart';
import 'message_index.dart';
import 'search_notes.dart';
import 'thread_notes.dart';
import 'trust_store.dart';
import 'untrusted.dart';
import 'workplace.dart';

/// The SDK's tables in our encrypted database. Without `fileStorageLocation`
/// and `secureStorage` the SDK keeps nothing anywhere else.
///
/// On a workplace device it is the last barrier: it refuses in silence what the
/// device may not keep, whatever way it came. A new function of the SDK that
/// writes something fails in `workplace_test.dart` until it is looked at.
final class MatrixStore extends MatrixSdkDatabase {
  MatrixStore._(this._db, this._trust, this._files, this._access, this._limits)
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
  final FileTransfers _files;
  final _Access _access;
  final WorkplaceLimits? _limits;

  /// Which thread each message is in, also a deleted one.
  late final threads = ThreadNotes(_access.require);

  static Future<MatrixStore> init(
    Database db,
    TrustStore trust,
    FileTransfers files, {
    WorkplaceLimits? limits,
  }) async {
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
    final store = MatrixStore._(db, trust, files, _Access(db), limits);
    await store.open();
    await store.threads.install();
    await store._recallMembers();
    return store;
  }

  /// The answers of the server say only who is new or has left.
  Future<void> _recallMembers() async {
    final limits = _limits;
    if (limits == null || limits.chosen.isEmpty) return;
    for (final row in await _access.query('box_room_members')) {
      limits.recall(row['k']! as String, row['v']! as String);
    }
  }

  /// A chat can be here that is not chosen any more: the program can end before
  /// it is deleted.
  @override
  Future<List<Room>> getRoomList(Client client) async =>
      (await super.getRoomList(client))
        ..removeWhere((room) => _refusesChat(room.id));

  @override
  Future<Room?> getSingleRoom(
    Client client,
    RoomId roomId, {
    bool loadImportantStates = true,
  }) async => _refusesChat(roomId)
      ? null
      : await super.getSingleRoom(
          client,
          roomId,
          loadImportantStates: loadImportantStates,
        );

  @override
  Future<Map<String, BasicEvent>> getAccountData() async {
    final all = await super.getAccountData();
    final limits = _limits;
    return limits == null
        ? all
        : {
            for (final data in all.values)
              data.type: ?limits.cutAccountData(data),
          };
  }

  @override
  Future<SSSSCache?> getSSSSCache(String type) async =>
      _limits == null ? await super.getSSSSCache(type) : null;

  bool _refusesChat(RoomId roomId) => !(_limits?.allows(roomId) ?? true);

  bool _refusesPerson(UserId userId) => !(_limits?.knows(userId) ?? true);

  /// Called when messages or keys of this session were written.
  set onWritten(void Function()? tell) => _access.onWritten = tell;

  /// Ends the access of one session once its running writes are done. Work of
  /// the SDK that is still waiting for the server fails from now on, so that it
  /// cannot write into what was deleted or belongs to the next session. The
  /// database itself stays open.
  @override
  Future<void> close() => transaction(() async => _access.isClosed = true);

  /// The access of the session that is here. The two last are null for one that
  /// was begun with a password.
  Future<({String? refresh, String? clientId})> sessionAccess() async {
    final rows = await _access.query(
      'box_client',
      where: "k IN ('refresh_token', 'oidc_client_id')",
    );
    final values = {for (final row in rows) row['k']: row['v'] as String?};
    return (
      refresh: values['refresh_token'],
      clientId: values['oidc_client_id'],
    );
  }

  /// Gives the session new tokens, all or none, and leaves alone what a sync
  /// may be writing meanwhile. Unless [replaces] is still the refresh token:
  /// then somebody has signed in again, and it returns false.
  Future<bool> renewAccess({
    required String token,
    DateTime? expiresAt,
    String? refresh,
    String? clientId,
    String? replaces,
  }) => _access.require().transaction((t) async {
    if (replaces != null) {
      final now = await t.query(
        'box_client',
        where: "k = 'refresh_token' AND v = ?",
        whereArgs: [replaces],
      );
      if (now.isEmpty) return false;
    }
    for (final MapEntry(:key, :value) in {
      'token': token,
      'token_expires_at': expiresAt?.millisecondsSinceEpoch.toString(),
      'refresh_token': refresh,
      'oidc_client_id': clientId,
    }.entries) {
      if (value == null) {
        await t.delete('box_client', where: 'k = ?', whereArgs: [key]);
      } else {
        await t.insert('box_client', {
          'k': key,
          'v': value,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
    return true;
  });

  /// Every state of a chat the SDK learns about passes here.
  @override
  Future<void> storeEventUpdate(
    RoomId roomId,
    StrippedStateEvent event,
    EventUpdateType type,
    Client client,
  ) async {
    _access.require();
    if (_limits case final limits?) {
      if (!limits.allows(roomId) || type == EventUpdateType.inviteState) return;
      final user = event.stateKey;
      if (user != null &&
          event.type == EventTypes.RoomMember &&
          type != EventUpdateType.history) {
        limits.noteMember(roomId, user, event.content);
      }
      final now = limits.now();
      if (event is MatrixEvent &&
          isEventId(event.eventId) &&
          event.originServerTs.isAfter(now)) {
        await _trust.noteArrival(roomId, event.eventId, now);
      }
      if (event is MatrixEvent) _cutPreviews(event);
    }
    // An invitation only claims it: whoever sends one could make a chat of
    // others unusable here.
    // And without a state key it is a message, which every member can write.
    if (event.type == EventTypes.Encryption &&
        event.stateKey == '' &&
        type != EventUpdateType.inviteState) {
      await _trust.rememberEncryptedRoom(roomId);
    }
    final deleted = event is MatrixEvent && event.type == EventTypes.Redaction
        ? event.redacts
        : null;
    final room = deleted == null ? null : client.getRoomById(roomId);
    final before = room == null ? null : await getEventById(deleted!, room);
    // It can also come deleted already.
    final isDeleted =
        event is MatrixEvent && event.unsigned?['redacted_because'] != null;
    await _keepThread(
      isDeleted
          ? await getEventById(
              event.eventId,
              client.getRoomById(roomId) ?? Room(id: roomId, client: client),
            )
          : before,
    );
    if (event is MatrixEvent) {
      final root = threadOf(event);
      if (isEventId(root)) {
        threads.remember(rowKey(roomId, event.eventId), root!);
      }
    }
    await super.storeEventUpdate(roomId, event, type, client);
    for (final id in [?deleted, if (isDeleted) event.eventId]) {
      await _files.forget(roomId, id);
      // Once this has been written.
      if (client.getRoomById(roomId) case final room?) {
        unawaited(_forgetFilesOfEdits(room, id).onError((_, _) {}));
      }
    }
    if (event is MatrixEvent && type == EventUpdateType.timeline) {
      final edited = relatedTo(event, RelationshipTypes.edit);
      final room = client.getRoomById(roomId);
      if (isEventId(edited) && isEventId(event.eventId) && room != null) {
        unawaited(
          _forgetFormerPictures(room, edited!, event).onError((_, _) {}),
        );
      }
    }
    // An own message can come back before the answer to it does, or without one.
    // Its files go with it at once, or a second try would not find them.
    if (event is MatrixEvent &&
        event.senderId == client.userID &&
        isEventId(event.eventId)) {
      final sentAs = event.unsigned?['transaction_id'];
      if (sentAs is String) {
        await _files.markSent(roomId, sentAs, event.eventId);
      }
    }
    if (before != null && isHiddenMessage(before)) {
      final gone = (await getEventById(deleted!, room!))!;
      gone.unsigned = {...?gone.unsigned, deletedNoMessage: true};
      // As history it keeps its place.
      await super.storeEventUpdate(
        roomId,
        gone,
        EventUpdateType.history,
        client,
      );
    }
  }

  /// A workplace device never shows the preview of a link, so it keeps none.
  static void _cutPreviews(MatrixEvent event) {
    if (event.type != EventTypes.Message) return;
    event.content = withoutPreviews(event.content);
    if (event.unsigned case final unsigned?) {
      event.unsigned = withoutPreviews(unsigned);
    }
  }

  /// The picture of a preview belongs to the edit that brought it.
  Future<void> _forgetFilesOfEdits(Room room, String messageId) async {
    if (!await _files.hasLinkPictures(room.id)) return;
    for (final edit
        in (await editsOf(room, {messageId}))[messageId] ?? <Event>[]) {
      await _files.forget(room.id, edit.eventId);
    }
  }

  /// Only the newest words of a message show a preview, so the pictures of the
  /// others go. If one of them counts again, its picture is loaded again.
  Future<void> _forgetFormerPictures(
    Room room,
    String messageId,
    MatrixEvent edit,
  ) async {
    if (!await _files.hasLinkPictures(room.id)) return;
    final sender = edit.senderId;
    // Nobody else can change it.
    if ((await getEventById(EventId(messageId), room))?.senderId != sender) {
      return;
    }
    // This one is perhaps not written yet.
    final times = {
      for (final other
          in (await editsOf(room, {messageId}))[messageId] ?? <Event>[])
        if (other.senderId == sender) other.eventId: other.originServerTs,
      edit.eventId: edit.originServerTs,
    };
    final newest = times.keys.reduce(
      (a, b) => times[a]!.isAfter(times[b]!) ? a : b,
    );
    for (final id in {messageId, ...times.keys}..remove(newest)) {
      await _files.forget(room.id, id, part: AttachmentPart.linkPicture);
    }
  }

  /// Before [event] is deleted. The database has noted its thread by itself,
  /// unless it was stored before there were notes, or a moment ago.
  Future<void> _keepThread(Event? event) async {
    if (event == null) return;
    final key = rowKey(event.room.id, event.eventId);
    final root = threadOf(event) ?? threads.justStored(key);
    if (isEventId(root)) await threads.add(key, root!);
    await threads.recall([key]);
  }

  /// With the thread of a deleted one, see [ThreadNotes.ofDeleted].
  @override
  Future<Event?> getEventById(EventId eventId, Room room) async {
    final event = await super.getEventById(eventId, room);
    if (event?.redacted ?? false) {
      await threads.recall([rowKey(room.id, eventId)]);
    }
    return event;
  }

  /// The message that was written last in the thread [root] of [room], as far
  /// as they are here in one piece with now. Null if there is none that is not
  /// deleted.
  Future<String?> newestInThread(Room room, String root) async {
    // Writes of the SDK that are not finished.
    await transaction(() async {});
    final all = await threads.messagesIn(room.id, root);
    if (all.isEmpty) return null;
    for (final id in await eventIds(room)) {
      if (!all.contains(id)) continue;
      final event = await getEventById(EventId(id), room);
      if (event != null && !needsOthers(event)) return id;
    }
    return null;
  }

  @override
  Future<void> forgetRoom(RoomId roomId) async {
    _access.require();
    await super.forgetRoom(roomId);
    _limits?.forget(roomId);
    await _files.forgetChat(roomId);
  }

  /// With the keys, which tell who wrote a message, and the threads of deleted
  /// ones.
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
    await threads.recall([
      for (final event in events)
        if (event.redacted) rowKey(room.id, event.eventId),
    ]);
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
    if (_refusesPerson(deviceKeysList.userId)) return;
    final masterKey = deviceKeysList.masterKey?.publicKey;
    if (masterKey != null) {
      await _trust.remember(deviceKeysList.userId, masterKey);
    }
    await super.storeDeviceKeysList(deviceKeysList);
  }

  @override
  Future<void> storeRoomUpdate(
    RoomId roomId,
    SyncRoomUpdate roomUpdate,
    Event? lastEvent,
    Client client,
  ) async {
    // One that was left is deleted, whether it was chosen or not.
    if (roomUpdate is! LeftRoomUpdate &&
        (_refusesChat(roomId) ||
            _limits != null && roomUpdate is! JoinedRoomUpdate)) {
      return;
    }
    if (_limits != null && lastEvent != null) _cutPreviews(lastEvent);
    await super.storeRoomUpdate(roomId, roomUpdate, lastEvent, client);
  }

  @override
  Future<void> storeRoomAccountData(RoomId roomId, BasicEvent event) async {
    if (_refusesChat(roomId)) return;
    final part = _limits == null ? event : WorkplaceLimits.cutChatData(event);
    if (part != null) await super.storeRoomAccountData(roomId, part);
  }

  @override
  Future<void> storeLatestReceiptState(
    RoomId roomId,
    LatestReceiptState receiptState,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.storeLatestReceiptState(roomId, receiptState);
  }

  /// The SDK does not ask whether it knows the chat of a key.
  @override
  Future<void> storeInboundGroupSession(
    RoomId roomId,
    String sessionId,
    String pickle,
    String content,
    String indexes,
    String allowedAtIndex,
    String senderKey,
    String senderClaimedKey,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.storeInboundGroupSession(
      roomId,
      sessionId,
      pickle,
      content,
      indexes,
      allowedAtIndex,
      senderKey,
      senderClaimedKey,
    );
    // It never gets into a backup from here, so nothing waits for that.
    if (_limits case final limits?) {
      await super.markInboundGroupSessionAsUploaded(roomId, sessionId);
      await _trust.noteKey(roomId, sessionId, limits.now());
    }
  }

  /// The SDK writes the whole key again with this, from its memory.
  @override
  Future<void> updateInboundGroupSessionIndexes(
    String indexes,
    RoomId roomId,
    String sessionId,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.updateInboundGroupSessionIndexes(indexes, roomId, sessionId);
  }

  @override
  Future<void> updateInboundGroupSessionAllowedAtIndex(
    String allowedAtIndex,
    RoomId roomId,
    String sessionId,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.updateInboundGroupSessionAllowedAtIndex(
      allowedAtIndex,
      roomId,
      sessionId,
    );
  }

  @override
  Future<void> markInboundGroupSessionsAsNeedingUpload() async {
    if (_limits == null) await super.markInboundGroupSessionsAsNeedingUpload();
  }

  @override
  Future<void> storeOutboundGroupSession(
    RoomId roomId,
    String pickle,
    String deviceIds,
    int creationTime,
  ) async {
    if (_refusesChat(roomId)) return;
    await super.storeOutboundGroupSession(
      roomId,
      pickle,
      deviceIds,
      creationTime,
    );
  }

  @override
  Future<void> storeAccountData(
    String type,
    Map<String, Object?> content,
  ) async {
    if (_limits case final limits?) {
      final part = limits.cutAccountData(
        BasicEvent(type: type, content: content),
      );
      if (part == null) return;
      content = part.content;
    }
    await super.storeAccountData(type, content);
  }

  @override
  Future<void> storePresence(UserId userId, CachedPresence presence) async {
    if (_limits == null) await super.storePresence(userId, presence);
  }

  /// The secret parts of the identity and the key of the backup.
  @override
  Future<void> storeSSSSCache(
    String type,
    String keyId,
    String ciphertext,
    String content,
  ) async {
    if (_limits != null) return;
    await super.storeSSSSCache(type, keyId, ciphertext, content);
  }

  @override
  Future<void> storeUserProfile(
    UserId userId,
    CachedProfileInformation profile,
  ) async {
    if (_refusesPerson(userId)) return;
    await super.storeUserProfile(userId, profile);
  }

  @override
  Future<void> setLastSentMessageUserDeviceKey(
    String lastSentMessage,
    UserId userId,
    DeviceId deviceId,
  ) async {
    if (_refusesPerson(userId)) return;
    await super.setLastSentMessageUserDeviceKey(
      lastSentMessage,
      userId,
      deviceId,
    );
  }

  /// The keys of the device that was noted last. The next function does not say
  /// whose key it gets.
  String? _seenKeys;

  @override
  Future<void> addSeenDeviceId(
    UserId userId,
    DeviceId deviceId,
    String publicKeys,
  ) async {
    if (_refusesPerson(userId)) return;
    _seenKeys = publicKeys;
    await super.addSeenDeviceId(userId, deviceId, publicKeys);
  }

  @override
  Future<void> addSeenPublicKey(String publicKey, DeviceId deviceId) async {
    if (_limits != null && !(_seenKeys?.contains(publicKey) ?? false)) return;
    await super.addSeenPublicKey(publicKey, deviceId);
  }

  /// By person, and what they get. The SDK also answers people whom it does not
  /// know, such as when it could not open what they sent.
  @override
  Future<int> insertIntoToDeviceQueue(
    String type,
    String txnId,
    String content,
  ) async {
    if (_limits case final limits?) {
      final people = jsonDecode(content) as Map<String, Object?>
        ..removeWhere((user, _) => !limits.knows(user));
      if (people.isEmpty) return 0;
      content = jsonEncode(people);
    }
    return await super.insertIntoToDeviceQueue(type, txnId, content);
  }

  /// Would write into every table at once.
  @override
  Future<bool> importDump(String export) async =>
      _limits == null && await super.importDump(export);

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

  /// The event that was sent as [transaction], also before the last start.
  Future<EventId?> sentIdOf(Room room, String transaction) async {
    for (final event in await _eventsWith(room, transaction)) {
      if (event.transactionId == transaction && event.status.isSent) {
        return event.eventId;
      }
    }
    return null;
  }

  /// Stored edits of each of [ids], whoever sent them.
  Future<Map<String, List<Event>>> editsOf(Room room, Set<String> ids) async {
    final result = <String, List<Event>>{};
    if (ids.isEmpty) return result;
    final needle = ids.length == 1 ? ids.single : RelationshipTypes.edit;
    for (final event in await _eventsWith(room, needle)) {
      final id = relatedTo(event, RelationshipTypes.edit);
      if (ids.contains(id)) (result[id!] ??= []).add(event);
    }
    return result;
  }

  /// The events of one chat, through the index of the table. Its size must not
  /// depend on how much there is in others.
  @visibleForTesting
  static const inChat = 'k >= ? AND k < ?';

  /// Events of [room] that contain [text] anywhere. The SDK could only load
  /// all.
  Future<List<Event>> _eventsWith(Room room, String text) async {
    // Writes of the SDK that are not finished.
    await transaction(() async {});
    final first = TupleKey(room.id, '').toString();
    final end = first.length - 1;
    final last =
        first.substring(0, end) +
        String.fromCharCode(first.codeUnitAt(end) + 1);
    final rows = await _access.query(
      'box_events',
      columns: ['v'],
      where: '$inChat AND instr(v, ?) > 0',
      whereArgs: [first, last, text],
    );
    return [
      for (final row in rows)
        Event.fromJson(
          jsonDecode(row['v']! as String) as Map<String, Object?>,
          room,
        ),
    ];
  }

  /// Whether the user has written a message in [room] that is stored here.
  Future<bool> hasOwnMessage(Room room, String userId) async =>
      (await _eventsWith(room, userId)).any(
        (event) =>
            event.senderId == userId &&
            event.stateKey == null &&
            event.status.isSent &&
            const {
              EventTypes.Message,
              EventTypes.Encrypted,
            }.contains(event.type),
      );

  /// IDs of the stored events of [room] that the server has, newest first.
  Future<List<String>> eventIds(Room room) async {
    await transaction(() async {});
    final rows = await _access.query(
      'box_timeline_fragments',
      columns: ['v'],
      where: 'k = ?',
      whereArgs: [TupleKey(room.id, '').toString()],
    );
    return rows.isEmpty
        ? const []
        : [...(jsonDecode(rows.single['v']! as String) as List).cast<String>()];
  }

  /// The SDK calls this when [clear] fails, and would delete the file.
  @override
  Future<void> delete() => wipe(_db);

  /// The server of the session in [db], before a client opens it. Null if there
  /// is none.
  static Future<Uri?> serverIn(Database db) async {
    if (!(await _tables(db)).contains('box_client')) return null;
    final rows = await db.query('box_client', where: "k = 'homeserver_url'");
    return switch (rows.firstOrNull?['v']) {
      final String address => Uri.tryParse(address),
      _ => null,
    };
  }

  static Future<void> wipe(Database db, {bool keepMessages = false}) async {
    final tables = await _tables(db);
    await db.transaction((t) async {
      // First, or every message that goes would be noted for the search.
      await SearchNotes.remove(t);
      // What is kept keeps its threads, which nothing could tell again.
      if (!keepMessages) await ThreadNotes.remove(t);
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
  void Function()? onWritten;

  /// What the search has to look at.
  static const _watched = {'box_events', 'box_inbound_group_session'};

  Database require() =>
      isClosed ? throw const AccountException(AccountFailure.wrongState) : _db;

  @override
  Batch batch() => _Batch(require().batch(), () => onWritten?.call());

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final result = await require().insert(
      table,
      values,
      nullColumnHack: nullColumnHack,
      conflictAlgorithm: conflictAlgorithm,
    );
    if (_watched.contains(table)) onWritten?.call();
    return result;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final result = await require().delete(
      table,
      where: where,
      whereArgs: whereArgs,
    );
    if (_watched.contains(table)) onWritten?.call();
    return result;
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

/// Several writes of the SDK, which tells of them once they are done.
final class _Batch implements Batch {
  _Batch(this._batch, this._onWritten);

  final Batch _batch;
  final void Function() _onWritten;
  var _isWatched = false;

  @override
  void execute(String sql, [List<Object?>? arguments]) =>
      _batch.execute(sql, arguments);

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _isWatched |= _Access._watched.contains(table);
    _batch.insert(
      table,
      values,
      nullColumnHack: nullColumnHack,
      conflictAlgorithm: conflictAlgorithm,
    );
  }

  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) {
    _isWatched |= _Access._watched.contains(table);
    _batch.delete(table, where: where, whereArgs: whereArgs);
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    final result = await _batch.commit(
      exclusive: exclusive,
      noResult: noResult,
      continueOnError: continueOnError,
    );
    if (_isWatched) _onWritten();
    return result;
  }

  // As above: the SDK uses nothing else.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
