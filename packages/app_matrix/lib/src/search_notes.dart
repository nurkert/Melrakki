// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

/// Joins a chat and an event as the SDK does for the names of its rows.
String rowKey(String chatId, String eventId) => '$chatId|$eventId';

/// The chat and the event of a row. Null for one that the server does not
/// have.
({String chatId, String eventId})? partsOfKey(String key) {
  final end = key.indexOf(r'|$');
  return end < 0
      ? null
      : (chatId: key.substring(0, end), eventId: key.substring(end + 1));
}

typedef StoredEdit = ({String target, String edit, String sender, int time});

/// One step of the way through all messages, from the newest row to the first.
typedef BacklogStep = ({int position, Map<String, String> rows});

/// What the search has to look at, in the database of the messages.
///
/// The database itself notes every change of a message, in the same transaction
/// and whoever makes it. So nothing is lost between a message and the index,
/// also if the program is killed. The tables hold IDs, but no text.
///
/// The place in the backlog is the number of a row. The rows keep it also after
/// `VACUUM`: SQLite does not promise that, but a test does.
final class SearchNotes {
  SearchNotes(this._db);

  static const _tables = [
    'search_changes',
    'search_edits',
    'search_locked',
    'search_state',
  ];
  static const _triggers = [
    'search_insert',
    'search_update',
    'search_delete',
    'search_key',
  ];

  /// How much of a message the index takes in. Raised when messages can be found
  /// by something that was left out before:
  /// 1: polls, stickers and what somebody calls a place.
  static const _reading = 1;

  final Database _db;

  Future<void> install() => _db.transaction((t) async {
    for (final sql in [
      'CREATE TABLE IF NOT EXISTS search_changes '
          '(seq INTEGER PRIMARY KEY AUTOINCREMENT, k TEXT NOT NULL)',
      'CREATE TABLE IF NOT EXISTS search_edits (target TEXT NOT NULL, '
          'edit TEXT PRIMARY KEY NOT NULL, sender TEXT NOT NULL, '
          'time INTEGER NOT NULL) WITHOUT ROWID',
      'CREATE INDEX IF NOT EXISTS search_edits_of '
          'ON search_edits(target, sender, time)',
      // Messages without a key, with its ID.
      'CREATE TABLE IF NOT EXISTS search_locked '
          '(k TEXT PRIMARY KEY NOT NULL, session TEXT NOT NULL) WITHOUT ROWID',
      'CREATE INDEX IF NOT EXISTS search_locked_by ON search_locked(session)',
      'CREATE TABLE IF NOT EXISTS search_state '
          '(name TEXT PRIMARY KEY NOT NULL, value) WITHOUT ROWID',
      for (final (name, event, row) in [
        ('search_insert', 'INSERT', 'NEW'),
        ('search_update', 'UPDATE', 'NEW'),
        ('search_delete', 'DELETE', 'OLD'),
      ])
        'CREATE TRIGGER IF NOT EXISTS $name AFTER $event ON box_events BEGIN '
            'INSERT INTO search_changes(k) VALUES ($row.k); END',
      // The SDK also writes a key again whenever it has opened a message with
      // it. Before, because afterwards the old row is gone.
      'CREATE TRIGGER IF NOT EXISTS search_key '
          'BEFORE INSERT ON box_inbound_group_session '
          'WHEN EXISTS (SELECT 1 FROM search_locked WHERE session = NEW.k) '
          r"AND (SELECT json_extract(v, '$.pickle') "
          'FROM box_inbound_group_session WHERE k = NEW.k) '
          r"IS NOT json_extract(NEW.v, '$.pickle') BEGIN "
          'INSERT INTO search_changes(k) '
          'SELECT k FROM search_locked WHERE session = NEW.k; END',
    ]) {
      await t.execute(sql);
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

  Future<Object?> _state(String name) async => (await _db.query(
    'search_state',
    columns: ['value'],
    where: 'name = ?',
    whereArgs: [name],
  )).firstOrNull?['value'];

  /// The index these notes belong to.
  Future<String?> indexId() async => await _state('index') as String?;

  /// Whether they are there and belong to the index [id].
  Future<bool> isFor(String id) async =>
      (await _db.query(
        'sqlite_master',
        where: "name = 'search_state'",
      )).isNotEmpty &&
      await indexId() == id;

  static const _isGone = 'NOT IN (SELECT k FROM box_events)';

  /// The rows that the index may still know and that are gone, and the messages
  /// whose newer version is.
  Future<List<String>> gone() async => [
    for (final row in await _db.rawQuery(
      'SELECT k FROM search_changes WHERE k $_isGone '
      'UNION SELECT target FROM search_edits WHERE edit $_isGone',
    ))
      row['k']! as String,
  ];

  /// Takes back what [gone] has told, once the index has done it.
  Future<void> forgetGone() async {
    final batch = _db.batch()
      ..delete('search_locked', where: 'k $_isGone')
      ..delete('search_edits', where: 'target $_isGone')
      // An edit of a message that is still here is looked at again.
      ..delete(
        'search_changes',
        where: 'k $_isGone AND k NOT IN (SELECT edit FROM search_edits)',
      );
    await batch.commit(noResult: true);
  }

  /// Forgets everything and begins with all messages for the index [id].
  Future<void> startOver(String id) => _db.transaction((t) async {
    for (final table in _tables) {
      await t.delete(table);
    }
    await t.insert('search_state', {'name': 'index', 'value': id});
    await _beginAgain(t);
  });

  /// Lets everything be read once more if an older version of the app filled
  /// the index. What can be found already stays there meanwhile.
  Future<void> readAgain() => _db.transaction((t) async {
    final rows = await t.query(
      'search_state',
      columns: ['value'],
      where: "name = 'reading'",
    );
    if (rows.firstOrNull?['value'] case final int known
        when known >= _reading) {
      return;
    }
    await _beginAgain(t);
  });

  static Future<void> _beginAgain(Transaction t) async {
    await t.execute(
      'INSERT OR REPLACE INTO search_state '
      "SELECT 'backlog', coalesce(max(rowid), 0) + 1 FROM box_events",
    );
    await t.insert('search_state', {
      'name': 'reading',
      'value': _reading,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// How many rows of the backlog are left.
  Future<int> countBacklog() async {
    final position = await _state('backlog') as int? ?? 0;
    // Its last value, once it is done.
    if (position <= 0) return 0;
    final rows = await _db.rawQuery(
      'SELECT count(*) AS n FROM box_events WHERE rowid < ?',
      [position],
    );
    return rows.single['n']! as int;
  }

  /// Notes messages again that could be another one by now without a change of
  /// their row, see [finish].
  Future<void> repeatHidden() => _db.execute(
    'INSERT INTO search_changes(k) '
    "SELECT k FROM search_locked WHERE session = ''",
  );

  Future<void> repeat(Iterable<String> keys) async {
    final batch = _db.batch();
    for (final key in keys) {
      batch.insert('search_changes', {'k': key});
    }
    await batch.commit(noResult: true);
  }

  /// The oldest changes: the names of at most [limit] rows, and the number of
  /// the last one.
  Future<({Set<String> keys, int last})> changes(int limit) async {
    final rows = await _db.query(
      'search_changes',
      orderBy: 'seq',
      limit: 2 * limit,
    );
    final keys = <String>{};
    var last = 0;
    for (final row in rows) {
      final key = row['k']! as String;
      if (keys.length == limit && !keys.contains(key)) break;
      keys.add(key);
      last = row['seq']! as int;
    }
    return (keys: keys, last: last);
  }

  Future<BacklogStep> backlog(int limit) async {
    final position = await _state('backlog') as int? ?? 0;
    final rows = position <= 0
        ? const <Map<String, Object?>>[]
        : await _db.rawQuery(
            'SELECT rowid AS n, k, v FROM box_events WHERE rowid < ? '
            'ORDER BY rowid DESC LIMIT ?',
            [position, limit],
          );
    return (
      position: rows.isEmpty ? 0 : rows.last['n']! as int,
      rows: {for (final row in rows) row['k']! as String: row['v']! as String},
    );
  }

  /// The stored rows of [keys]. Those that are gone are missing.
  Future<Map<String, String>> rows(Iterable<String> keys) async {
    if (keys.isEmpty) return const {};
    final rows = await _db.query(
      'box_events',
      columns: ['k', 'v'],
      where: 'k IN (${_marks(keys.length)})',
      whereArgs: [...keys],
    );
    return {for (final row in rows) row['k']! as String: row['v']! as String};
  }

  Future<void> addEdits(List<StoredEdit> edits) async {
    if (edits.isEmpty) return;
    final batch = _db.batch();
    for (final (:target, :edit, :sender, :time) in edits) {
      batch.insert('search_edits', {
        'target': target,
        'edit': edit,
        'sender': sender,
        'time': time,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// The messages that those of [keys] which were edits belong to, by the edit.
  Future<Map<String, String>> targetsOf(Iterable<String> keys) async {
    if (keys.isEmpty) return const {};
    final rows = await _db.query(
      'search_edits',
      columns: ['target', 'edit'],
      where: 'edit IN (${_marks(keys.length)})',
      whereArgs: [...keys],
    );
    return {
      for (final row in rows) row['edit']! as String: row['target']! as String,
    };
  }

  /// How many edits of a message are read at once. Any number can be written.
  static const editsAtOnce = 50;

  /// The newest edits of each message by its own sender, given with it. By the
  /// message, the newest first.
  Future<Map<String, List<String>>> editsOf(Map<String, String> senders) async {
    if (senders.isEmpty) return const {};
    final rows = await _db.rawQuery(
      'WITH wanted(target, sender) AS '
      '(VALUES ${List.filled(senders.length, '(?, ?)').join(', ')}) '
      'SELECT target, edit FROM wanted '
      'CROSS JOIN search_edits USING (target, sender) '
      'WHERE edit IN (SELECT edit FROM search_edits AS newest '
      'WHERE newest.target = wanted.target '
      'AND newest.sender = wanted.sender ORDER BY time DESC, edit DESC '
      'LIMIT $editsAtOnce) ORDER BY time DESC, edit DESC',
      [
        for (final MapEntry(:key, :value) in senders.entries) ...[key, value],
      ],
    );
    final result = <String, List<String>>{};
    for (final row in rows) {
      (result[row['target']! as String] ??= []).add(row['edit']! as String);
    }
    return result;
  }

  /// The next ones of [target] by [sender] before the edit [last].
  Future<List<String>> editsBefore(
    String target,
    String sender,
    String last,
  ) async => [
    for (final row in await _db.rawQuery(
      'SELECT edit FROM search_edits WHERE target = ?1 AND sender = ?2 '
      'AND (time, edit) < '
      '(SELECT time, edit FROM search_edits WHERE edit = ?3) '
      'ORDER BY time DESC, edit DESC LIMIT $editsAtOnce',
      [target, sender, last],
    ))
      row['edit']! as String,
  ];

  /// Rows without a key, with the ID of its session.
  Future<void> addLocked(Map<String, String> sessions) async {
    if (sessions.isEmpty) return;
    final batch = _db.batch();
    sessions.forEach(
      (key, session) => batch.insert('search_locked', {
        'k': key,
        'session': session,
      }, conflictAlgorithm: ConflictAlgorithm.replace),
    );
    await batch.commit(noResult: true);
  }

  /// Takes back what the index knows by now. Everything that is lost with the
  /// notes goes here, so that it can be done again until then.
  Future<void> finish({
    int? lastChange,
    int? backlog,
    Iterable<String> goneEdits = const [],
    Iterable<String> readable = const [],

    /// Messages with a newer version that is not trusted, or not yet.
    Iterable<String> hidden = const [],
  }) async {
    final batch = _db.batch();
    if (lastChange != null) {
      batch.delete(
        'search_changes',
        where: 'seq <= ?',
        whereArgs: [lastChange],
      );
    }
    if (backlog != null) {
      batch.insert('search_state', {
        'name': 'backlog',
        'value': backlog,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final (table, column, keys) in [
      ('search_edits', 'edit', goneEdits),
      ('search_locked', 'k', readable),
    ]) {
      if (keys.isEmpty) continue;
      batch.delete(
        table,
        where: '$column IN (${_marks(keys.length)})',
        whereArgs: [...keys],
      );
    }
    for (final key in hidden) {
      batch.insert('search_locked', {
        'k': key,
        'session': '',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// Events of the server in [chatId], through the index of a table. Their IDs
  /// begin with a dollar sign, which a percent sign follows.
  static List<String> _inChat(String chatId) => ['$chatId|\$', '$chatId|%'];

  Future<int> countIn(String chatId) => _count('box_events', chatId);

  /// Messages without a key in [chatId].
  Future<int> countLocked(String chatId) =>
      _count('search_locked', chatId, " AND session <> ''");

  Future<int> _count(String table, String chatId, [String more = '']) async {
    final rows = await _db.rawQuery(
      'SELECT count(*) AS n FROM $table WHERE k >= ? AND k < ?$more',
      _inChat(chatId),
    );
    return rows.single['n']! as int;
  }

  Future<bool> hasEventsIn(String chatId) async => (await _db.rawQuery(
    'SELECT 1 FROM box_events WHERE k >= ? AND k < ? LIMIT 1',
    _inChat(chatId),
  )).isNotEmpty;

  /// Forgets the changes up to [last] of a chat that is gone.
  Future<void> forgetChat(String chatId, int last) async {
    final chat = _inChat(chatId);
    final batch = _db.batch()
      ..delete(
        'search_changes',
        where: 'seq <= ? AND k >= ? AND k < ?',
        whereArgs: [last, ...chat],
      )
      ..delete(
        'search_edits',
        where: 'target >= ? AND target < ?',
        whereArgs: chat,
      )
      ..delete('search_locked', where: 'k >= ? AND k < ?', whereArgs: chat);
    await batch.commit(noResult: true);
  }

  /// The number of the newest change.
  Future<int> lastChange() async {
    final rows = await _db.rawQuery(
      'SELECT coalesce(max(seq), 0) AS n FROM search_changes',
    );
    return rows.single['n']! as int;
  }

  static String _marks(int count) => List.filled(count, '?').join(', ');
}
