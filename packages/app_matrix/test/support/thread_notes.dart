// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

/// Where a stored row says that it is in a thread. The same for a message that
/// is open and for one that cannot be read.
const _relation = r'$.content."m.relates_to"';

String _isInThread(String row) =>
    "json_extract($row.v, '$_relation.rel_type') = 'm.thread' "
    "AND json_type($row.v, '$_relation.event_id') = 'text' "
    "AND json_extract($row.v, '$_relation.event_id') GLOB '\$?*'";

/// Lets the database itself note the thread of every message, because a
/// deletion takes the relation away.
///
/// The SDK writes a row again with INSERT OR REPLACE. For that SQLite calls the
/// trigger for a deletion only while `recursive_triggers` is on. It is off, so a
/// note stays until the row really goes.
Future<void> installThreadNotes(Database db) => db.transaction((t) async {
  await t.execute(
    'CREATE TABLE thread_events '
    '(k TEXT PRIMARY KEY NOT NULL, root TEXT NOT NULL) WITHOUT ROWID',
  );
  for (final event in ['INSERT', 'UPDATE']) {
    await t.execute(
      'CREATE TRIGGER thread_${event.toLowerCase()} AFTER $event ON box_events '
      'WHEN ${_isInThread('NEW')} BEGIN '
      'INSERT OR REPLACE INTO thread_events(k, root) '
      "VALUES (NEW.k, json_extract(NEW.v, '$_relation.event_id')); END",
    );
  }
  await t.execute(
    'CREATE TRIGGER thread_delete AFTER DELETE ON box_events BEGIN '
    'DELETE FROM thread_events WHERE k = OLD.k; END',
  );
});

/// Notes what was stored before the triggers were there.
Future<void> noteStoredThreads(Database db) => db.execute(
  'INSERT OR REPLACE INTO thread_events(k, root) '
  "SELECT k, json_extract(v, '$_relation.event_id') FROM box_events "
  'WHERE ${_isInThread('box_events')}',
);
