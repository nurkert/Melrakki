// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

// ignore: implementation_imports, how the SDK locks its keys
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

/// What [sweepOld] has done with the keys of messages.
enum KeyFate {
  /// Has opened nothing that is gone.
  kept,

  /// What is left of it opens only the first message that stays and later ones.
  /// If none stays, only those after the last one that is gone, because its
  /// owner may go on writing with it.
  shortened,
  deleted,
}

typedef Swept = ({int messages, Map<String, KeyFate> keys});

/// Deletes from the tables of the SDK every message sent before [before] and
/// what only such messages need. While no client has the database open: the SDK
/// keeps much of it in memory.
///
/// Keys in [expired] came so long ago that nobody writes with them any more.
/// They go if no message that stays needs them. Until then a key that has opened
/// nothing stays whole, as nobody can tell where its messages begin.
///
/// A prototype for docs/prototypes/12. With [shortensKeys] off, a key goes with
/// its last message, also if its owner still uses it.
Future<Swept> sweepOld(
  Database db, {
  required DateTime before,
  required String userId,
  Set<String> expired = const {},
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
    final goneTexts = <String, List<_Sealed>>{};
    final leftTexts = <String, List<_Sealed>>{};
    void note(Map<String, Object?> event, {required bool isGone}) {
      for (final (key, sealed) in _sealedIn(event)) {
        ((isGone ? goneTexts : leftTexts)[key] ??= []).add(sealed);
      }
    }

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
        final isGone = _isOld(event, limit) && !waiting.contains(key);
        if (isGone) gone.add(key);
        note(event, isGone: isGone);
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
      if (newest is Map<String, Object?>) note(newest, isGone: isOld);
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
      final left = leftTexts[id] ?? const [];
      final part = _Key(key, userId);
      // A number that cannot be found belongs to a message that this key does
      // not open.
      final first = left.map(part.numberOf).nonNulls.fold<int?>(null, _lower);
      final next =
          first ??
          [
            for (final number in part.known.keys) number + 1,
            for (final text in goneTexts[id] ?? const <_Sealed>[])
              if (part.numberOf(text) case final number?) number + 1,
          ].fold<int>(0, max);
      final isUnneeded =
          left.isEmpty && (expired.contains(id) || !shortensKeys && next > 0);
      if (!isUnneeded && next <= part.whole.firstKnownIndex) {
        keys[id] = KeyFate.kept;
        continue;
      }
      if (isUnneeded) {
        keys[id] = KeyFate.deleted;
        await _deleteAll(t, 'box_inbound_group_session', [id]);
      } else {
        keys[id] = KeyFate.shortened;
        await _write(t, 'box_inbound_group_session', id, part.from(next));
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

int _lower(int? a, int b) => a == null ? b : min(a, b);

typedef _Sealed = ({String id, String ciphertext});

/// What the server has of [event], by the key that opens it.
Iterable<(String, _Sealed)> _sealedIn(Map<String, Object?> event) => [
  for (final content in [
    event['content'],
    if (event['original_source'] case {'content': final Object? source}) source,
  ])
    if (content case {
      'session_id': final String key,
      'ciphertext': final String ciphertext,
    })
      (key, (id: event['event_id']! as String, ciphertext: ciphertext)),
];

/// A stored key of messages.
final class _Key {
  _Key(this._row, String userId) : _lock = userId.toPickleKey();

  final Map<String, Object?> _row;
  final Uint8List _lock;

  late final whole = vod.InboundGroupSession.fromPickleEncrypted(
    pickle: _row['pickle']! as String,
    pickleKey: _lock,
  );

  /// Which message has which number, as far as the SDK has noted it.
  late final Map<int, String> known = {
    for (final MapEntry(:key, :value) in (jsonDecode(
      _row['indexes']! as String,
    ) as Map<String, Object?>).entries)
      int.parse(key.substring('key-'.length)): value! as String,
  };

  late final _numbers = {
    for (final MapEntry(:key, :value) in known.entries)
      value.substring(0, value.lastIndexOf('|')): key,
  };

  int? numberOf(_Sealed text) {
    if (_numbers[text.id] case final number?) return number;
    // Came before its key and was never shown, so nobody has opened it yet.
    try {
      return whole.decrypt(text.ciphertext).messageIndex;
    } on Exception {
      return null;
    }
  }

  /// The row of the same key, which opens nothing before [number].
  Map<String, Object?> from(int number) {
    final rest = whole.exportAt(number)!;
    final content =
        jsonDecode(_row['content']! as String) as Map<String, Object?>;
    return {
      ..._row,
      'pickle': vod.InboundGroupSession.import(rest).toPickleEncrypted(_lock),
      'content': jsonEncode({...content, 'session_key': rest}),
      'indexes': jsonEncode({
        for (final MapEntry(:key, :value) in known.entries)
          if (key >= number) 'key-$key': value,
      }),
    };
  }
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
