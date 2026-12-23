// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// A session that the server ended, until its messages are deleted.
typedef EndedSession = ({AccountIdentity identity, DateTime since});

/// Whom this account trusts. Kept apart from the SDK, which forgets the
/// earlier identity of a person as soon as the server names another one.
final class TrustStore {
  TrustStore._(
    this._db,
    this._identities,
    this._fullDevices,
    this._encryptedRooms,
    this._confirmedSenders,
    this._ended,
  );

  static const _version = 1;

  final Database _db;
  final Map<String, String> _identities;
  final Set<(String, String)> _fullDevices;
  final Set<String> _encryptedRooms;
  final Set<(String, String, String)> _confirmedSenders;
  EndedSession? _ended;

  static Future<TrustStore> open(Database db) async {
    final version =
        (await db.rawQuery('PRAGMA user_version')).single.values.single! as int;
    if (version > _version) {
      throw const AccountException(AccountFailure.startFailed);
    }
    if (version == 0) {
      await db.transaction((t) async {
        await t.execute(
          'CREATE TABLE identities (user_id TEXT PRIMARY KEY, master_key TEXT NOT NULL)',
        );
        await t.execute(
          'CREATE TABLE full_devices (device_id TEXT, ed25519_key TEXT, '
          'PRIMARY KEY (device_id, ed25519_key))',
        );
        await t.execute(
          'CREATE TABLE encrypted_rooms (room_id TEXT PRIMARY KEY)',
        );
        await t.execute(
          'CREATE TABLE confirmed_senders (room_id TEXT, session_id TEXT, '
          'user_id TEXT, PRIMARY KEY (room_id, session_id, user_id))',
        );
        await t.execute(
          'CREATE TABLE ended_session (user_id TEXT NOT NULL, server TEXT NOT NULL, '
          'since INTEGER NOT NULL)',
        );
        await t.execute('PRAGMA user_version = $_version');
      });
    }
    final ended = (await db.query('ended_session')).firstOrNull;
    return TrustStore._(
      db,
      {
        for (final row in await db.query('identities'))
          row['user_id']! as String: row['master_key']! as String,
      },
      {
        for (final row in await db.query('full_devices'))
          (row['device_id']! as String, row['ed25519_key']! as String),
      },
      {
        for (final row in await db.query('encrypted_rooms'))
          row['room_id']! as String,
      },
      {
        for (final row in await db.query('confirmed_senders'))
          (
            row['room_id']! as String,
            row['session_id']! as String,
            row['user_id']! as String,
          ),
      },
      ended == null
          ? null
          : (
              identity: AccountIdentity(
                userId: ended['user_id']! as String,
                server: Uri.parse(ended['server']! as String),
              ),
              since: DateTime.fromMillisecondsSinceEpoch(
                ended['since']! as int,
              ),
            ),
    );
  }

  EndedSession? get ended => _ended;

  String? identityOf(String userId) => _identities[userId];

  /// Remembers the first identity seen of [userId]. Later ones change nothing.
  Future<void> remember(String userId, String masterKey) async {
    if (_identities.containsKey(userId)) return;
    await confirm(userId, masterKey);
  }

  Future<void> confirm(String userId, String masterKey) async {
    _identities[userId] = masterKey;
    await _db.insert('identities', {
      'user_id': userId,
      'master_key': masterKey,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// The key belongs to it, because a device chooses its ID itself.
  bool isFullDevice(String? deviceId, String? ed25519Key) =>
      _fullDevices.contains((deviceId, ed25519Key));

  Future<void> addFullDevice(String deviceId, String ed25519Key) async {
    await _db.insert('full_devices', {
      'device_id': deviceId,
      'ed25519_key': ed25519Key,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    _fullDevices.add((deviceId, ed25519Key));
  }

  Future<void> removeFullDevice(String deviceId) async {
    _fullDevices.removeWhere((device) => device.$1 == deviceId);
    await _db.delete(
      'full_devices',
      where: 'device_id = ?',
      whereArgs: [deviceId],
    );
  }

  /// The SDK forgets this when the server says that the user left and joined.
  bool isEncryptedRoom(String roomId) => _encryptedRooms.contains(roomId);

  Future<void> rememberEncryptedRoom(String roomId) async {
    if (!_encryptedRooms.add(roomId)) return;
    await _db.insert('encrypted_rooms', {
      'room_id': roomId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Whether [userId] was seen to own the message keys [sessionId]. Kept,
  /// because the device can be gone when an old message is read again.
  bool isConfirmedSender(String roomId, String sessionId, String userId) =>
      _confirmedSenders.contains((roomId, sessionId, userId));

  Future<void> confirmSender(
    String roomId,
    String sessionId,
    String userId,
  ) async {
    if (!_confirmedSenders.add((roomId, sessionId, userId))) return;
    await _db.insert('confirmed_senders', {
      'room_id': roomId,
      'session_id': sessionId,
      'user_id': userId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> markEnded(EndedSession session) async {
    _ended = session;
    await _db.insert('ended_session', {
      'user_id': session.identity.userId,
      'server': '${session.identity.server}',
      'since': session.since.millisecondsSinceEpoch,
    });
  }

  Future<void> clear() async {
    await _db.transaction((t) async {
      await t.delete('identities');
      await t.delete('full_devices');
      await t.delete('encrypted_rooms');
      await t.delete('confirmed_senders');
      await t.delete('ended_session');
    });
    _identities.clear();
    _fullDevices.clear();
    _encryptedRooms.clear();
    _confirmedSenders.clear();
    _ended = null;
  }
}
