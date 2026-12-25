// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'search_notes.dart';
import 'untrusted.dart';

/// Where a stored row says that it is in a thread. The same for a message that
/// is open and for one that cannot be read.
const _relation = r'$.content."m.relates_to"';

/// Where an opened message keeps what stood outside its encryption.
const _outside = r'$.original_source.content';

/// Never raises: that would refuse the row and stop the account from syncing.
/// SQLite reads no JSON of more than 1,000 levels, and anybody can send that.
/// CASE, because the order within AND is not promised. Most rows are in no
/// thread, which is told without reading their JSON.
///
/// The last line is for what an earlier version stored: an opened message whose
/// relation stood only inside, which does not count, see [threadOf].
String _isInThread(String row) =>
    "CASE WHEN instr($row.v, 'm.thread') = 0 THEN 0 "
    'WHEN json_valid($row.v) THEN '
    "json_extract($row.v, '$_relation.rel_type') = 'm.thread' "
    "AND json_type($row.v, '$_relation.event_id') = 'text' "
    "AND json_extract($row.v, '$_relation.event_id') GLOB '\$?*' "
    "AND (json_type($row.v, '$_outside') IS NULL "
    "OR json_type($row.v, '$_outside.\"m.relates_to\"') IS NOT NULL) "
    'ELSE 0 END';

/// The thread of every stored message, in the database of the messages: a
/// deletion takes the relation out of the message itself.
///
/// The database notes it, in the same transaction and whoever writes the row.
/// The SDK writes a row again with INSERT OR REPLACE. For that SQLite calls the
/// trigger for a deletion only while `recursive_triggers` is on. It is off, so a
/// note stays until the row really goes. Nobody may switch it on. The rows keep
/// their numbers for [noteOlder] also after `VACUUM`: SQLite does not promise
/// that, but a test does.
///
/// The tables hold IDs, but no text.
final class ThreadNotes {
  ThreadNotes(this._open);

  static const _tables = ['thread_events', 'thread_state'];
  static const _triggers = ['thread_insert', 'thread_update', 'thread_delete'];

  /// All databases share one helper isolate. Messages must not wait for this.
  static final _pause = Duration(
    milliseconds: Platform.isIOS || Platform.isAndroid ? 20 : 4,
  );
  static const _wantedStep = Duration(milliseconds: 4);

  /// Few enough that a step stays short when many long messages follow short
  /// ones.
  static const _mostRows = 100;

  /// The database, as long as the session may use it.
  final Database Function() _open;

  /// Those of deleted messages that were looked up, by their row.
  final _ofDeleted = <String, String>{};

  /// Those of the messages that were stored last.
  final _justStored = <String, String>{};
  static const _mostJustStored = 1000;

  /// Before the first message is stored. What is there already is noted by
  /// [noteAllOlder].
  Future<void> install() => _open().transaction((t) async {
    await t.execute(
      'CREATE TABLE IF NOT EXISTS thread_events '
      '(k TEXT PRIMARY KEY NOT NULL, root TEXT NOT NULL) WITHOUT ROWID',
    );
    await t.execute(
      'CREATE INDEX IF NOT EXISTS thread_events_in ON thread_events(root)',
    );
    await t.execute(
      'CREATE TABLE IF NOT EXISTS thread_state (position INTEGER NOT NULL)',
    );
    for (final event in ['INSERT', 'UPDATE']) {
      await t.execute(
        'CREATE TRIGGER IF NOT EXISTS thread_${event.toLowerCase()} '
        'AFTER $event ON box_events WHEN ${_isInThread('NEW')} BEGIN '
        'INSERT OR REPLACE INTO thread_events(k, root) '
        "VALUES (NEW.k, json_extract(NEW.v, '$_relation.event_id')); END",
      );
    }
    await t.execute(
      'CREATE TRIGGER IF NOT EXISTS thread_delete '
      'AFTER DELETE ON box_events BEGIN '
      'DELETE FROM thread_events WHERE k = OLD.k; END',
    );
    if ((await t.query('thread_state')).isEmpty) {
      await t.execute(
        'INSERT INTO thread_state(position) '
        'SELECT coalesce(max(rowid), 0) + 1 FROM box_events',
      );
    }
  });

  static Future<void> remove(DatabaseExecutor db) async {
    for (final name in _triggers) {
      await db.execute('DROP TRIGGER IF EXISTS $name');
    }
    for (final name in _tables) {
      await db.execute('DROP TABLE IF EXISTS $name');
    }
  }

  /// Notes the newest [limit] of the rows that were there before the triggers
  /// and were not looked at yet. False once there are none.
  @visibleForTesting
  Future<bool> noteOlder(int limit) => _open().transaction((t) async {
    final before = (await t.query('thread_state')).single['position']! as int;
    if (before <= 0) return false;
    final first =
        (await t.rawQuery(
              'SELECT min(n) AS first FROM (SELECT rowid AS n FROM box_events '
              'WHERE rowid < ? ORDER BY rowid DESC LIMIT ?)',
              [before, limit],
            )).single['first']
            as int?;
    if (first != null) {
      await t.rawInsert(
        'INSERT OR IGNORE INTO thread_events(k, root) '
        "SELECT k, json_extract(v, '$_relation.event_id') FROM box_events "
        'WHERE rowid >= ? AND rowid < ? AND ${_isInThread('box_events')}',
        [first, before],
      );
    }
    await t.update('thread_state', {'position': first ?? 0});
    return first != null;
  });

  /// Does [noteOlder] for all rows, in steps that hold up nothing else. If the
  /// program ends in between, the next start goes on from there.
  ///
  /// [onStep] is told how long the database was held each time.
  Future<void> noteAllOlder({
    @visibleForTesting void Function(Duration time)? onStep,
  }) async {
    var limit = 20;
    final watch = Stopwatch();
    try {
      do {
        await Future<void>.delayed(_pause);
        watch
          ..reset()
          ..start();
        if (!await noteOlder(limit)) return;
        watch.stop();
        onStep?.call(watch.elapsed);
        // Rows differ a thousandfold in size, so it grows with care.
        limit = watch.elapsed > _wantedStep
            ? max(1, limit ~/ 2)
            : min(_mostRows, limit + 20);
      } while (true);
    } catch (_) {
      // The session has ended, or the disk is full. The place is noted.
    }
  }

  /// Notes that the message [key] is in the thread [root], for what the
  /// triggers cannot see.
  Future<void> add(String key, String root) => _open().insert('thread_events', {
    'k': key,
    'root': root,
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The message [key] in the thread [root] is about to be stored. The database
  /// notes it once the SDK has finished its writes, but a deletion can come
  /// within the same ones, and find only what the SDK has emptied already.
  void remember(String key, String root) {
    _justStored.remove(key);
    _justStored[key] = root;
    if (_justStored.length > _mostJustStored) {
      _justStored.remove(_justStored.keys.first);
    }
  }

  /// The thread of [key] if it was among the last ones.
  String? justStored(String key) => _justStored[key];

  /// Looks up the threads of the deleted messages [keys] for [ofDeleted].
  Future<void> recall(Iterable<String> keys) async {
    final open = [
      for (final key in keys)
        if (!_ofDeleted.containsKey(key)) key,
    ];
    // SQLite takes only so many values at once.
    for (var i = 0; i < open.length; i += 500) {
      final some = open.sublist(i, min(i + 500, open.length));
      final rows = await _open().query(
        'thread_events',
        where: 'k IN (${List.filled(some.length, '?').join(', ')})',
        whereArgs: some,
      );
      for (final row in rows) {
        _ofDeleted[row['k']! as String] = row['root']! as String;
      }
    }
  }

  /// The first message of the thread that the deleted message [eventId] was in.
  /// Null if it was in none, or nobody here has ever seen it whole.
  String? ofDeleted(String chatId, String eventId) {
    final root = _ofDeleted[rowKey(chatId, eventId)];
    return root == eventId || !isEventId(root) ? null : root;
  }

  /// The threads of all stored messages of a chat that are in one, by their
  /// IDs.
  Future<Map<String, String>> allIn(String chatId) async {
    final rows = await _open().query(
      'thread_events',
      where: 'k >= ? AND k < ?',
      // As in [messagesIn].
      whereArgs: ['$chatId|\$', '$chatId|%'],
    );
    return {
      for (final row in rows)
        if (partsOfKey(row['k']! as String) case final parts?)
          parts.eventId: row['root']! as String,
    };
  }

  /// The IDs of all stored messages in the thread [root], in no order.
  Future<Set<String>> messagesIn(String chatId, String root) async {
    final rows = await _open().query(
      'thread_events',
      columns: ['k'],
      where: 'root = ? AND k >= ? AND k < ?',
      // As in the notes of the search: a percent sign follows a dollar sign.
      whereArgs: [root, '$chatId|\$', '$chatId|%'],
    );
    return {for (final row in rows) ?partsOfKey(row['k']! as String)?.eventId};
  }
}
