// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

// ignore: implementation_imports, how the SDK locks its keys
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

/// What [sweepOld] has done with the keys of messages.
enum KeyFate {
  /// Used by a message that stays, or by none so far.
  kept,

  /// All its messages are gone, but its owner may go on writing with it. What is
  /// left of it opens only messages after the last one.
  shortened,
  deleted,
}

typedef Swept = ({int messages, Map<String, KeyFate> keys});

/// Deletes from the tables of the SDK every message sent before [before] and
/// what only such messages need. While no client has the database open: the SDK
/// keeps much of it in memory.
///
/// A prototype for docs/prototypes/12. With [shortensKeys] off, a key goes with
/// its last message, also if its owner still uses it.
Future<Swept> sweepOld(
  Database db, {
  required DateTime before,
  required String userId,
  bool shortensKeys = true,
}) async {
  final limit = before.millisecondsSinceEpoch;
  final result = await db.transaction((t) async {
    final waiting = <String>{};
    final lists = <String, List<String>>{};
    for (final row in await t.query('box_timeline_fragments')) {
      final key = row['k']! as String;
      final ids = (jsonDecode(row['v']! as String) as List).cast<String>();
      if (key.endsWith('|SENDING')) {
        final chat = key.substring(0, key.length - 'SENDING'.length);
        waiting.addAll(ids.map((id) => '$chat$id'));
      } else {
        lists[key] = ids;
      }
    }

    // Everything that is stored of a chat, also what is in no list any more:
    // after a gap the SDK drops only the list.
    final gone = <String>{};
    final used = <String>{};
    var last = -1;
    while (true) {
      final rows = await t.rawQuery(
        'SELECT rowid AS n, k, v FROM box_events WHERE rowid > ? '
        'ORDER BY rowid LIMIT 500',
        [last],
      );
      if (rows.isEmpty) break;
      last = rows.last['n']! as int;
      for (final row in rows) {
        final key = row['k']! as String;
        final event = jsonDecode(row['v']! as String) as Map<String, Object?>;
        if (_isOld(event, limit) && !waiting.contains(key)) {
          gone.add(key);
        } else {
          used.addAll(_keysOf(event));
        }
      }
    }
    await _deleteAll(t, 'box_events', gone);
    for (final MapEntry(key: chat, value: ids) in lists.entries) {
      final left = [
        for (final id in ids)
          if (!gone.contains('$chat$id')) id,
      ];
      if (left.length == ids.length) continue;
      await _write(t, 'box_timeline_fragments', chat, left);
    }

    for (final row in await t.query('box_rooms')) {
      final chat = row['k']! as String;
      final room = jsonDecode(row['v']! as String) as Map<String, Object?>;
      final newest = room['last_event'];
      final isOld = newest is Map<String, Object?> && _isOld(newest, limit);
      if (newest is Map<String, Object?> && !isOld) {
        used.addAll(_keysOf(newest));
      }
      final hasHole = gone.any((key) => key.startsWith('$chat|'));
      if (!isOld && !hasHole) continue;
      await _write(t, 'box_rooms', chat, {
        ...room,
        if (isOld) 'last_event': null,
        // It stands before what is gone, so what is loaded there would leave a
        // hole. Without it the history ends here.
        if (hasHole) 'prev_batch': null,
      });
    }

    final keys = <String, KeyFate>{};
    for (final row in await t.query('box_inbound_group_session')) {
      final id = row['k']! as String;
      final key = jsonDecode(row['v']! as String) as Map<String, Object?>;
      final next = _nextIndex(key);
      if (used.contains(id) || next == 0) {
        keys[id] = KeyFate.kept;
        continue;
      }
      final shorter = shortensKeys ? _shorten(key, next, userId) : null;
      if (shorter == null) {
        keys[id] = KeyFate.deleted;
        await _deleteAll(t, 'box_inbound_group_session', [id]);
      } else {
        keys[id] = KeyFate.shortened;
        await _write(t, 'box_inbound_group_session', id, shorter);
      }
      await _deleteAll(t, 'box_inbound_group_sessions_upload_queue', [id]);
      // The SDK keeps the last thing it sent to each device as it was, and that
      // is most often a whole key.
      await t.delete(
        'box_last_sent_olm_messages',
        where: 'instr(v, ?) > 0',
        whereArgs: [id],
      );
    }
    // The next own message in a chat gets a new key. Otherwise the SDK writes
    // on with the old one, and a debug build stops because its twin is gone.
    if (shortensKeys) {
      for (final row in await t.query('box_outbound_group_session')) {
        final chat = row['k']! as String;
        if (gone.any((key) => key.startsWith('$chat|'))) {
          await _deleteAll(t, 'box_outbound_group_session', [chat]);
        }
      }
    }
    return (messages: gone.length, keys: keys);
  });
  await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  return result;
}

bool _isOld(Map<String, Object?> event, int limit) =>
    (event['origin_server_ts'] as int? ?? 0) < limit;

/// The key that has opened [event], or would.
Iterable<String> _keysOf(Map<String, Object?> event) => [
  for (final content in [
    event['content'],
    if (event['original_source'] case {'content': final Object? source}) source,
  ])
    if (content case {'session_id': final String id}) id,
];

/// The number after the last message that was opened with [key].
int _nextIndex(Map<String, Object?> key) {
  final indexes = jsonDecode(key['indexes']! as String) as Map;
  return indexes.keys.fold(0, (next, name) {
    final index = int.parse((name as String).substring('key-'.length));
    return index < next ? next : index + 1;
  });
}

Map<String, Object?>? _shorten(
  Map<String, Object?> key,
  int next,
  String userId,
) {
  final lock = userId.toPickleKey();
  final whole = vod.InboundGroupSession.fromPickleEncrypted(
    pickle: key['pickle']! as String,
    pickleKey: lock,
  );
  final rest = whole.exportAt(next);
  if (rest == null) return null;
  final content = jsonDecode(key['content']! as String) as Map<String, Object?>;
  return {
    ...key,
    'pickle': vod.InboundGroupSession.import(rest).toPickleEncrypted(lock),
    'content': jsonEncode({...content, 'session_key': rest}),
    'indexes': '{}',
  };
}

Future<void> _write(Transaction t, String table, String key, Object value) =>
    t.update(table, {'v': jsonEncode(value)}, where: 'k = ?', whereArgs: [key]);

Future<void> _deleteAll(
  Transaction t,
  String table,
  Iterable<String> keys,
) async {
  final batch = t.batch();
  for (final key in keys) {
    batch.delete(table, where: 'k = ?', whereArgs: [key]);
  }
  await batch.commit(noResult: true);
}

/// A page of the history without what was sent before [before]. It says that
/// there is nothing further back once it has left something out.
Map<String, Object?> cutOld(Map<String, Object?> page, DateTime before) {
  final limit = before.millisecondsSinceEpoch;
  final events = (page['chunk'] as List? ?? const [])
      .cast<Map<String, Object?>>();
  final left = [
    for (final event in events)
      if (!_isOld(event, limit)) event,
  ];
  return {
    for (final MapEntry(:key, :value) in page.entries)
      if (key != 'end' || left.length == events.length) key: value,
    'chunk': left,
  };
}
