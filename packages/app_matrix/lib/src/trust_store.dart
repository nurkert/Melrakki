// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'browser_attempt.dart';

/// A session that the server ended, until its messages are deleted.
typedef EndedSession = ({AccountIdentity identity, DateTime since});

/// What this device knows of the user's own identity.
enum OwnNote {
  /// The public key that was proven to be the user's: by the recovery key, by a
  /// comparison, or because it was created here.
  proven,

  /// The public key of an identity that is being created here. It stays if
  /// that was interrupted.
  pending,

  /// The IDs of the recovery keys that were in use before [pending], with a
  /// space between them. What they open belongs to another identity.
  former,

  /// The ID of the recovery key that was shown last, until it is certain that
  /// it counts and the user knows it.
  shown,

  /// The version of the backup whose keys are all here.
  restored,

  /// The server may have forgotten the keys of this device together with the
  /// session that was here before.
  unlisted,
}

/// Whom this account trusts. Kept apart from the SDK, which forgets the
/// earlier identity of a person as soon as the server names another one.
final class TrustStore {
  TrustStore._(
    this._db,
    this._identities,
    this._fullDevices,
    this._refusedDevices,
    this._comparedDevices,
    this._encryptedRooms,
    this._confirmedSenders,
    this._ownIdentity,
    this._ended,
    this._attempt,
  );

  static const _version = 4;

  final Database _db;
  final Map<String, String> _identities;
  final Set<(String, String)> _fullDevices;
  final Set<(String, String)> _refusedDevices;
  final Set<(String, String)> _comparedDevices;

  /// Devices that are being put on the list. Whatever takes one off meanwhile
  /// takes it from here too, so that the yes does not count when it is stored.
  final _listing = <(String, String), Object>{};
  final Set<String> _encryptedRooms;
  final Map<(String, String), String> _confirmedSenders;
  final Map<OwnNote, String> _ownIdentity;
  EndedSession? _ended;
  BrowserAttempt? _attempt;

  static Future<TrustStore> open(Database db) async {
    final version =
        (await db.rawQuery('PRAGMA user_version')).single.values.single! as int;
    if (version > _version) {
      throw const AccountException(AccountFailure.startFailed);
    }
    if (version < _version) {
      await db.transaction((t) async {
        if (version < 1) await _createFirst(t);
        if (version < 2) {
          await t.execute(
            'CREATE TABLE own_identity (name TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
        }
        if (version < 3) {
          await t.execute(
            'CREATE TABLE browser_sign_in (content TEXT NOT NULL)',
          );
        }
        if (version < 4) await _askForOwners(t);
        await t.execute('PRAGMA user_version = $_version');
      });
    }
    final ended = (await db.query('ended_session')).firstOrNull;
    final attempt = (await db.query('browser_sign_in')).firstOrNull;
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
        for (final row in await db.query('refused_devices'))
          (row['device_id']! as String, row['ed25519_key']! as String),
      },
      {
        for (final row in await db.query('compared_devices'))
          (row['device_id']! as String, row['ed25519_key']! as String),
      },
      {
        for (final row in await db.query('encrypted_rooms'))
          row['room_id']! as String,
      },
      {
        for (final row in await db.query('confirmed_senders'))
          (row['room_id']! as String, row['session_id']! as String):
              row['user_id']! as String,
      },
      {
        for (final row in await db.query('own_identity'))
          ?OwnNote.values.asNameMap()[row['name']]: row['value']! as String,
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
      attempt == null
          ? null
          : BrowserAttempt.fromJson(attempt['content']! as String),
    );
  }

  static Future<void> _createFirst(Transaction t) async {
    await t.execute(
      'CREATE TABLE identities (user_id TEXT PRIMARY KEY, master_key TEXT NOT NULL)',
    );
    await t.execute(
      'CREATE TABLE full_devices (device_id TEXT, ed25519_key TEXT, '
      'PRIMARY KEY (device_id, ed25519_key))',
    );
    await t.execute('CREATE TABLE encrypted_rooms (room_id TEXT PRIMARY KEY)');
    await t.execute(
      'CREATE TABLE confirmed_senders (room_id TEXT, session_id TEXT, '
      'user_id TEXT, PRIMARY KEY (room_id, session_id, user_id))',
    );
    await t.execute(
      'CREATE TABLE ended_session (user_id TEXT NOT NULL, server TEXT NOT NULL, '
      'since INTEGER NOT NULL)',
    );
  }

  /// Before, a comparison put a device on the list. Nobody was asked, so
  /// nothing on it is known to be the user's.
  static Future<void> _askForOwners(Transaction t) async {
    await t.delete('full_devices');
    for (final table in const ['refused_devices', 'compared_devices']) {
      await t.execute(
        'CREATE TABLE $table (device_id TEXT, ed25519_key TEXT, '
        'PRIMARY KEY (device_id, ed25519_key))',
      );
    }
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

  /// Whether the user said that somebody else manages it. Then it does not get
  /// onto the list by itself.
  bool isRefusedDevice(String? deviceId, String? ed25519Key) =>
      _refusedDevices.contains((deviceId, ed25519Key));

  /// Whether the user compared it with this one. What the SDK calls verified is
  /// no proof of that.
  bool isComparedDevice(String? deviceId, String? ed25519Key) =>
      _comparedDevices.contains((deviceId, ed25519Key));

  Future<void> noteCompared(String deviceId, String ed25519Key) async {
    _comparedDevices.add((deviceId, ed25519Key));
    await _db.insert('compared_devices', {
      'device_id': deviceId,
      'ed25519_key': ed25519Key,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// Counts once it is stored, and only if nothing took the device off the list
  /// meanwhile.
  Future<void> addFullDevice(String deviceId, String ed25519Key) async {
    final device = (deviceId, ed25519Key);
    final attempt = _listing[device] = Object();
    await _moveDevice(deviceId, ed25519Key, to: 'full_devices');
    if (!identical(_listing[device], attempt)) return;
    _listing.remove(device);
    _refusedDevices.remove(device);
    _fullDevices.add(device);
  }

  Future<void> refuseDevice(String deviceId, String ed25519Key) async {
    // First here: it counts even if it cannot be written down.
    _listing.remove((deviceId, ed25519Key));
    _fullDevices.remove((deviceId, ed25519Key));
    _refusedDevices.add((deviceId, ed25519Key));
    await _moveDevice(deviceId, ed25519Key, to: 'refused_devices');
  }

  Future<void> _moveDevice(
    String deviceId,
    String ed25519Key, {
    required String to,
  }) => _db.transaction((t) async {
    for (final table in const ['full_devices', 'refused_devices']) {
      await t.delete(
        table,
        where: 'device_id = ? AND ed25519_key = ?',
        whereArgs: [deviceId, ed25519Key],
      );
    }
    await t.insert(to, {'device_id': deviceId, 'ed25519_key': ed25519Key});
  });

  Future<void> removeFullDevice(String deviceId) async {
    _listing.removeWhere((device, _) => device.$1 == deviceId);
    _fullDevices.removeWhere((device) => device.$1 == deviceId);
    await _db.delete(
      'full_devices',
      where: 'device_id = ?',
      whereArgs: [deviceId],
    );
  }

  /// It is signed out.
  Future<void> forgetDevice(String deviceId) async {
    await removeFullDevice(deviceId);
    _refusedDevices.removeWhere((device) => device.$1 == deviceId);
    _comparedDevices.removeWhere((device) => device.$1 == deviceId);
    for (final table in const ['refused_devices', 'compared_devices']) {
      await _db.delete(table, where: 'device_id = ?', whereArgs: [deviceId]);
    }
  }

  /// The user has a new identity: devices have to be compared again. What was
  /// refused stays refused.
  Future<void> clearFullDevices() async {
    _listing.clear();
    _fullDevices.clear();
    _comparedDevices.clear();
    await _db.delete('full_devices');
    await _db.delete('compared_devices');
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
      _confirmedSenders[(roomId, sessionId)] == userId;

  /// The first one counts. Whoever receives message keys can pass them on.
  Future<void> confirmSender(
    String roomId,
    String sessionId,
    String userId,
  ) async {
    if (_confirmedSenders.containsKey((roomId, sessionId))) return;
    _confirmedSenders[(roomId, sessionId)] = userId;
    await _db.insert('confirmed_senders', {
      'room_id': roomId,
      'session_id': sessionId,
      'user_id': userId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  String? own(OwnNote note) => _ownIdentity[note];

  /// Null removes it.
  Future<void> noteOwn(OwnNote note, String? value) async {
    if (_ownIdentity[note] == value) return;
    if (value == null) {
      await _db.delete(
        'own_identity',
        where: 'name = ?',
        whereArgs: [note.name],
      );
      _ownIdentity.remove(note);
    } else {
      await _db.insert('own_identity', {
        'name': note.name,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      _ownIdentity[note] = value;
    }
  }

  /// The sign-in that waits for an answer from the browser.
  BrowserAttempt? get attempt => _attempt;

  /// Only one waits. Null forgets it.
  Future<void> setAttempt(BrowserAttempt? next) async {
    await _db.transaction((t) async {
      await t.delete('browser_sign_in');
      if (next != null) {
        await t.insert('browser_sign_in', {'content': next.toJson()});
      }
    });
    _attempt = next;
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
      await t.delete('refused_devices');
      await t.delete('compared_devices');
      await t.delete('encrypted_rooms');
      await t.delete('confirmed_senders');
      await t.delete('own_identity');
      await t.delete('ended_session');
      await t.delete('browser_sign_in');
    });
    _identities.clear();
    _fullDevices.clear();
    _refusedDevices.clear();
    _comparedDevices.clear();
    _encryptedRooms.clear();
    _confirmedSenders.clear();
    _ownIdentity.clear();
    _ended = null;
    _attempt = null;
  }
}
