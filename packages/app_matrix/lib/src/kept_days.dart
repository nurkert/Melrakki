// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
// ignore: implementation_imports, how the SDK locks its keys
import 'package:matrix/encryption/utils/pickle_key.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'file_store.dart';
import 'message_search.dart';
import 'schema_steps.dart';
import 'search_notes.dart' show rowKey;
import 'trust_store.dart';
import 'work_store.dart';
import 'workplace.dart';

/// Deletes on a workplace device what may not be there any more: everything of
/// chats that are not chosen, and what is older than the days.
///
/// [all] runs while no client has the databases open, because the SDK keeps
/// much of them in memory. If it fails, the account must not open.
///
/// Each part finds out by itself what has to go, from what is left of the
/// messages. So whatever was interrupted is made good the next time.
final class KeptSweep {
  KeptSweep(
    this._messages,
    this._trust,
    this._work,
    this._files,
    this._search,
    this._limits,
  );

  final Database _messages;
  final TrustStore _trust;
  final WorkStore _work;
  final FileStore _files;
  final MatrixSearch _search;
  final WorkplaceLimits _limits;

  Future<void> all() async {
    if (await _hasTables()) {
      final owner = await _owner(_messages);
      _limits.owner = () => owner;
      await _recallMembers();
      await deleteForGood(_messages, () async {
        await _dropOthers();
        await _dropOld();
        // Within, because the search notes here what it still has to delete.
        await _dropRest(isRunning: false);
      });
    } else {
      await _dropRest(isRunning: false);
    }
    await _work.dropOld(_limits.oldest, now: _limits.now());
  }

  /// After the choice has changed, while the account is open. The chats that
  /// went have to be out of the memory of the SDK.
  Future<void> others() => deleteForGood(_messages, () async {
    await _dropOthers();
    await _dropRest(isRunning: true);
  });

  /// What lies outside the database of the messages.
  Future<void> _dropRest({required bool isRunning}) async {
    await _trust.keepOnly(chosen: _limits.chosen, known: _limits.knows);
    await _work.keepOnly(_limits.chosen);
    // While it runs, a file can come a moment before its message.
    final stored = isRunning
        ? null
        : await _hasTables()
        ? {
            for (final row in await _messages.rawQuery(
              'SELECT k FROM box_events',
            ))
              row['k']! as String,
          }
        : const <String>{};
    await _files.keepOnly(
      _limits.chosen,
      isStored: stored == null
          ? null
          : (chat, message) => stored.contains(rowKey(chat, message)),
    );
    await _search.dropGone(_isKnown);
  }

  bool _isKnown(String id) => _limits.allows(id) || _limits.knows(id);

  Future<bool> _hasTables() async => (await _messages.query(
    'sqlite_master',
    where: "type = 'table' AND name = 'box_events'",
  )).isNotEmpty;

  /// Who is in the chosen chats, as the store does it for a session.
  Future<void> _recallMembers() async {
    for (final row in await _messages.query('box_room_members')) {
      _limits.recall(row['k']! as String, row['v']! as String);
    }
  }

  Future<void> _dropOthers() async {
    final chosen = jsonEncode([..._limits.chosen]);
    await _messages.transaction((t) async {
      const isOther = 'NOT IN (SELECT value FROM json_each(?))';
      // Before their keys go, which name them.
      final keys = [
        for (final row in await t.rawQuery(
          'SELECT k FROM box_inbound_group_session '
          "WHERE json_extract(v, '\$.room_id') $isOther",
          [chosen],
        ))
          row['k']! as String,
      ];
      await _forgetSent(t, keys);
      await _deleteAll(t, 'box_inbound_group_session', keys);
      await _deleteAll(t, 'box_inbound_group_sessions_upload_queue', keys);
      await t.delete(
        'box_inbound_group_sessions_upload_queue',
        where: 'v $isOther',
        whereArgs: [chosen],
      );
      for (final table in const [
        'box_events',
        'box_timeline_fragments',
        'box_room_members',
        'box_preload_room_states',
        'box_non_preload_room_states',
        'box_room_account_data',
      ]) {
        await t.delete(
          table,
          where: "substr(k, 1, instr(k, '|') - 1) $isOther",
          whereArgs: [chosen],
        );
      }
      for (final table in const [
        'box_rooms',
        'box_read_receipts',
        'box_outbound_group_session',
      ]) {
        await t.delete(table, where: 'k $isOther', whereArgs: [chosen]);
      }
      // Stored by an earlier version, which let everything through.
      for (final row in await t.query('box_room_account_data')) {
        final key = row['k']! as String;
        final part = WorkplaceLimits.cutChatData(
          BasicEvent.fromJson(
            jsonDecode(row['v']! as String) as Map<String, Object?>,
          ),
        );
        if (part == null) {
          await _deleteAll(t, 'box_room_account_data', [key]);
        } else if (jsonEncode(part.toJson()) != row['v']) {
          await _write(t, 'box_room_account_data', key, part.toJson());
        }
      }
      await _dropPeople(t);
      await _dropQueued(t);
      for (final row in await t.query('box_account_data')) {
        final type = row['k']! as String;
        final content = jsonDecode(row['v']! as String) as Map<String, Object?>;
        final part = _limits.cutAccountData(
          BasicEvent(type: type, content: content),
        );
        if (part == null) {
          await _deleteAll(t, 'box_account_data', [type]);
        } else if (jsonEncode(part.content) != row['v']) {
          await _write(t, 'box_account_data', type, part.content);
        }
      }
    });
  }

  /// Those who are in no chosen chat.
  Future<void> _dropPeople(Transaction t) async {
    for (final table in const ['box_user_profiles', 'box_device_keys_list']) {
      await _deleteAll(t, table, [
        for (final row in await t.query(table, columns: ['k']))
          if (row['k'] case final String id when !_limits.knows(id)) id,
      ]);
    }
    // The IDs of people can have the sign that divides them from a device.
    String owner(Object? key) =>
        (key! as String).substring(0, (key as String).lastIndexOf('|'));
    await _deleteAll(t, 'box_last_sent_olm_messages', [
      for (final row in await t.query(
        'box_last_sent_olm_messages',
        columns: ['k'],
      ))
        if (!_limits.knows(owner(row['k']))) row['k']! as String,
    ]);
    final seen = await t.query('box_seen_device_ids');
    final strange = [
      for (final row in seen)
        if (!_limits.knows(owner(row['k']))) row,
    ];
    await _deleteAll(t, 'box_seen_device_ids', [
      for (final row in strange) row['k']! as String,
    ]);
    if (strange.isNotEmpty) {
      final left = [
        for (final row in seen)
          if (!strange.contains(row)) row['v'],
      ].join(' ');
      await _deleteAll(t, 'box_seen_device_keys', [
        for (final row in await t.query('box_seen_device_keys'))
          if (row['k'] case final String key when !left.contains(key)) key,
      ]);
    }
  }

  /// What waits to be sent to their devices.
  Future<void> _dropQueued(Transaction t) async {
    for (final row in await t.query('box_to_device_queue')) {
      final entry = jsonDecode(row['v']! as String) as Map<String, Object?>;
      final people =
          jsonDecode(entry['content']! as String) as Map<String, Object?>;
      final left = {
        for (final MapEntry(:key, :value) in people.entries)
          if (_limits.knows(key)) key: value,
      };
      if (left.length == people.length) continue;
      final key = row['k']! as String;
      left.isEmpty
          ? await _deleteAll(t, 'box_to_device_queue', [key])
          : await _write(t, 'box_to_device_queue', key, {
              ...entry,
              'content': jsonEncode(left),
            });
    }
  }

  /// The SDK keeps the last thing it sent to each device as it was, and that is
  /// most often a whole message key.
  static Future<void> _forgetSent(
    Transaction t,
    Iterable<String> sessions,
  ) async {
    final ids = {...sessions};
    if (ids.isEmpty) return;
    await _deleteAll(t, 'box_last_sent_olm_messages', [
      for (final row in await t.query('box_last_sent_olm_messages'))
        if (ids.any((row['v']! as String).contains)) row['k']! as String,
    ]);
  }

  Future<void> _dropOld() async {
    final limit = _limits.oldest.millisecondsSinceEpoch;
    final now = _limits.now();
    final arrivals = await _trust.arrivals();
    final left = <String>{};
    await _messages.transaction((t) async {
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

      final texts = _SealedTexts();
      bool isOld(String key, Map<String, Object?> event) =>
          !waiting.contains(key) &&
          // Anybody can date a message ahead. Then it counts when it came.
          min(
                event['origin_server_ts'] as int? ?? 0,
                arrivals[key] ?? now.millisecondsSinceEpoch,
              ) <
              limit;

      // Everything that is stored of a chat, also what is in no list any more:
      // after a gap the SDK drops only the list.
      final gone = <String>{};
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
          final isGone = isOld(key, event);
          (isGone ? gone : left).add(key);
          texts.add(event, isGone: isGone);
        }
      }
      await _deleteAll(t, 'box_events', gone);
      for (final MapEntry(key: chat, value: ids) in lists.entries) {
        final stay = [
          for (final id in ids)
            if (!gone.contains('$chat$id')) id,
        ];
        if (stay.length == ids.length) continue;
        await _write(t, 'box_timeline_fragments', chat, stay);
      }

      final chats = {
        for (final key in gone) key.substring(0, key.indexOf('|')),
      };
      for (final row in await t.query('box_rooms')) {
        final chat = row['k']! as String;
        final room = jsonDecode(row['v']! as String) as Map<String, Object?>;
        final newest = room['last_event'];
        var isGone = false;
        if (newest is Map<String, Object?>) {
          isGone = isOld(rowKey(chat, '${newest['event_id']}'), newest);
          texts.add(newest, isGone: isGone);
        }
        if (!isGone && !chats.contains(chat)) continue;
        await _write(t, 'box_rooms', chat, {
          ...room,
          if (isGone) 'last_event': null,
          // It stands before what is gone, so what is loaded there would leave
          // a hole. Without it the history ends here.
          if (chats.contains(chat)) 'prev_batch': null,
        });
      }
      await _dropKeys(t, texts, now, chats);
    });
    await _trust.forgetArrivals(
      arrivals.keys.where((key) => !left.contains(key)),
    );
  }

  /// Shortens every message key to what it still has to open, and deletes those
  /// that nobody writes with any more.
  ///
  /// A key that has opened nothing yet stays whole until then: nobody can tell
  /// where its messages begin.
  Future<void> _dropKeys(
    Transaction t,
    _SealedTexts texts,
    DateTime now,
    Set<String> chats,
  ) async {
    final rows = await t.query('box_inbound_group_session');
    if (rows.isEmpty) return;
    final owner =
        await _owner(t) ??
        (throw const AccountException(AccountFailure.unexpected));
    final rotations = await _rotations(t);
    final known = await _trust.keptKeys();
    final limited = <String, KeptKey>{};
    final changed = <String, Map<String, Object?>?>{};
    for (final row in rows) {
      final id = row['k']! as String;
      final key = jsonDecode(row['v']! as String) as Map<String, Object?>;
      final chat = key['room_id']! as String;
      final note = known[id] ?? (roomId: chat, since: now, first: 0);
      // Noted while the clock was ahead, which a server has put right since.
      final since = note.since.isAfter(now) ? now : note.since;
      final part = _MessageKey(key, owner);
      if (!part.isReadable) {
        changed[id] = null;
        continue;
      }
      // A number that cannot be found belongs to a message that this key does
      // not open.
      final first = [
        for (final text in texts.left[id] ?? const <_Sealed>[])
          ?part.numberOf(text),
      ].fold<int?>(null, (a, b) => a == null ? b : min(a, b));
      final next =
          first ??
          [
            for (final number in part.known.keys) number + 1,
            for (final text in texts.gone[id] ?? const <_Sealed>[])
              if (part.numberOf(text) case final number?) number + 1,
          ].fold<int>(0, max);
      // The same key can come again as it was at the beginning.
      final from = max(next, note.first);
      // Whoever writes takes a new key once this time is over.
      final life = max(
        _limits.days.days * Duration.millisecondsPerDay,
        rotations[chat] ?? _usualRotation,
      );
      final isOver =
          from > _lastNumber ||
          first == null && now.difference(since).inMilliseconds >= life;
      if (isOver || from > part.whole.firstKnownIndex) {
        changed[id] = isOver ? null : part.from(from);
      }
      if (from != note.first || since != note.since || !known.containsKey(id)) {
        limited[id] = (roomId: chat, since: since, first: from);
      }
    }
    // First, so that it is known whatever happens to what follows.
    await _trust.limitKeys(
      limited,
      gone: [
        for (final MapEntry(:key, :value) in changed.entries)
          if (value == null) key,
      ],
    );
    for (final MapEntry(key: id, :value) in changed.entries) {
      value == null
          ? await _deleteAll(t, 'box_inbound_group_session', [id])
          : await _write(t, 'box_inbound_group_session', id, value);
    }
    await _deleteAll(
      t,
      'box_inbound_group_sessions_upload_queue',
      changed.keys,
    );
    await _forgetSent(t, changed.keys);
    // The next own message in a chat gets a new key. Otherwise the SDK writes on
    // with the old one, whose twin does not open what is gone any more.
    await _deleteAll(t, 'box_outbound_group_session', chats);
  }

  /// The account that the messages belong to.
  static Future<String?> _owner(DatabaseExecutor db) async =>
      (await db.query('box_client', where: "k = 'user_id'")).firstOrNull?['v']
          as String?;

  /// Anybody can begin at any number. After this one a key opens nothing.
  static const _lastNumber = 0xFFFFFFFF;
  static const _usualRotation = 7 * Duration.millisecondsPerDay;
  static const _longestRotation = 30 * Duration.millisecondsPerDay;

  /// How long a key is used in each chat that says so. Whoever may set it could
  /// name any time.
  static Future<Map<String, int>> _rotations(Transaction t) async {
    final result = <String, int>{};
    for (final row in await t.query(
      'box_preload_room_states',
      where: "instr(k, '|${EventTypes.Encryption}|') > 0",
    )) {
      final key = row['k']! as String;
      final state = jsonDecode(row['v']! as String);
      if (state case {'content': {'rotation_period_ms': final int time}}) {
        result[key.substring(0, key.indexOf('|'))] = time.clamp(
          0,
          _longestRotation,
        );
      }
    }
    return result;
  }
}

typedef _Sealed = ({String id, String ciphertext});

/// What the server has of the stored messages, by the key that opens it.
final class _SealedTexts {
  final gone = <String, List<_Sealed>>{};
  final left = <String, List<_Sealed>>{};

  void add(Map<String, Object?> event, {required bool isGone}) {
    for (final content in [
      event['content'],
      if (event['original_source'] case {'content': final Object? source})
        source,
    ]) {
      if (content case {
        'session_id': final String key,
        'ciphertext': final String ciphertext,
      }) {
        ((isGone ? gone : left)[key] ??= []).add((
          id: '${event['event_id']}',
          ciphertext: ciphertext,
        ));
      }
    }
  }
}

/// A stored key of messages.
final class _MessageKey {
  _MessageKey(this._row, String userId) : _lock = userId.toPickleKey();

  final Map<String, Object?> _row;
  final Uint8List _lock;

  late final whole = vod.InboundGroupSession.fromPickleEncrypted(
    pickle: _row['pickle']! as String,
    pickleKey: _lock,
  );

  /// The SDK cannot do anything with one that is damaged.
  bool get isReadable {
    try {
      return whole.sessionId.isNotEmpty;
    } on Exception {
      return false;
    }
  }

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
