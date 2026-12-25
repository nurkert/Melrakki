// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports, how the SDK locks its keys
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'fake_server.dart';
import 'storage.dart';

typedef Rows = Map<String, Map<String, Object?>>;

/// Looks into the files of an account, past all of its code.
extension KeptVault on Storage {
  /// The rows of one table of the SDK that hold an object.
  Future<Rows> rows(String table) => inspect(
    'matrix',
    (db) async => {
      for (final row in await db.query(table))
        if (jsonDecode(row['v']! as String) case final Map<String, Object?> v)
          row['k']! as String: v,
    },
  );

  /// How many rows of each table have [text] anywhere, in what would be left if
  /// the program was killed now.
  Future<Map<String, int>> traces(Pattern text) async {
    final copy = snapshot();
    try {
      final result = <String, int>{};
      for (final line in (await copy.dump()).split('\n')) {
        if (!line.contains(text)) continue;
        final table = line.split(' ').first;
        result[table] = (result[table] ?? 0) + 1;
      }
      return result;
    } finally {
      copy.delete();
    }
  }

  /// Makes every deletion from [table] fail, or with [event] another change,
  /// until the returned function is called.
  Future<Future<void> Function()> jam(
    String name,
    String table, {
    String event = 'DELETE',
  }) async {
    await inspect(
      name,
      (db) => db.execute(
        'CREATE TRIGGER jam BEFORE $event ON $table '
        "BEGIN SELECT RAISE(ABORT, 'invented'); END",
      ),
    );
    return () => inspect(name, (db) => db.execute('DROP TRIGGER jam'));
  }
}

/// Which of [ids] the keys in [sessions] open, whichever form of a key somebody
/// takes. [rows] have the messages as the server does.
Set<String> openedBy(
  Rows sessions,
  Rows rows,
  Iterable<String> ids,
  String userId,
) {
  final forms = {
    for (final MapEntry(key: id, value: session) in sessions.entries)
      id: [
        vod.InboundGroupSession.fromPickleEncrypted(
          pickle: session['pickle']! as String,
          pickleKey: userId.toPickleKey(),
        ),
        if ((jsonDecode(session['content']! as String) as Map)['session_key']
            case final String key)
          key.startsWith('Ag')
              ? vod.InboundGroupSession(key)
              : vod.InboundGroupSession.import(key),
      ],
  };
  bool opens(vod.InboundGroupSession key, String text) {
    try {
      key.decrypt(text);
      return true;
    } on Exception {
      return false;
    }
  }

  return {
    for (final id in ids)
      for (final content in [
        rows[id]!['content'],
        (rows[id]!['original_source'] as Map?)?['content'],
      ])
        if (content case {
          'session_id': final String key,
          'ciphertext': final String text,
        })
          if ((forms[key] ?? const []).any((form) => opens(form, text))) id,
  };
}

/// The tables of [db] in a file without encryption, where bytes can be found.
Future<void> writePlain(Database db, String path) async {
  await db.execute("ATTACH DATABASE '$path' AS plain KEY ''");
  await db.rawQuery("SELECT sqlcipher_export('plain')");
  final version = (await db.rawQuery('PRAGMA user_version')).single.values;
  await db.execute('PRAGMA plain.user_version = ${version.single}');
  await db.execute('DETACH DATABASE plain');
  expect((await db.rawQuery('PRAGMA secure_delete')).single.values.single, 1);
}

/// Everything that [server] has said so far is in the files.
Future<void> settle(FakeServer server, Client client) async {
  var hasCome = false;
  final coming = client.onSync.stream.listen((sync) {
    hasCome |= sync.deviceOneTimeKeysCount?['signed_curve25519'] == 77;
  });
  // Listened to beforehand, because the end follows at once.
  final done = client.onSyncStatus.stream.firstWhere(
    (status) => hasCome && status.status == SyncStatus.finished,
  );
  server.push({
    'device_one_time_keys_count': {'signed_curve25519': 77},
  });
  await done;
  await coming.cancel();
  await client.database.transaction(() async {});
}
