// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// What somebody changed about the shortcuts, in the vault. It belongs to the
/// hands of the person and not to an account, so signing out keeps it.
///
/// One row for each changed action and system, with what a later comparison of
/// several devices needs.
final class ShortcutStore {
  ShortcutStore._(this._database, this._system);

  static Future<ShortcutStore> open(Database database, KeySystem system) async {
    await database.execute(
      'CREATE TABLE IF NOT EXISTS shortcuts ('
      'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
      "account_id TEXT NOT NULL DEFAULT '', "
      'system TEXT NOT NULL, '
      'action TEXT NOT NULL, '
      'combo TEXT, '
      'version INTEGER NOT NULL, '
      'changed_at INTEGER NOT NULL, '
      "device_id TEXT NOT NULL DEFAULT '', "
      'is_deleted INTEGER NOT NULL, '
      'UNIQUE (account_id, system, action))',
    );
    return ShortcutStore._(database, system);
  }

  final Database _database;
  final KeySystem _system;

  Future<Keymap> read() async {
    final rows = await _database.query(
      'shortcuts',
      columns: ['action', 'combo'],
      where: "account_id = '' AND system = ? AND is_deleted = 0",
      whereArgs: [_system.name],
    );
    return Keymap.fromJson({
      for (final row in rows) row['action']! as String: row['combo'],
    }, isApple: _system.isApple);
  }

  /// Writes what differs between [before] and [after]. Rows of a newer version
  /// of the app, with actions that are unknown here, stay as they are.
  Future<void> write(Keymap before, Keymap after) async {
    final (old, now) = (before.toJson(), after.toJson());
    final time = DateTime.now().millisecondsSinceEpoch;
    await _database.transaction((transaction) async {
      for (final name in {...old.keys, ...now.keys}) {
        final isBack = !now.containsKey(name);
        if (!isBack && old.containsKey(name) && old[name] == now[name]) {
          continue;
        }
        await transaction.rawInsert(
          'INSERT INTO shortcuts '
          '(system, action, combo, version, changed_at, is_deleted) '
          'VALUES (?, ?, ?, 1, ?, ?) '
          'ON CONFLICT (account_id, system, action) DO UPDATE SET '
          'combo = excluded.combo, version = version + 1, '
          'changed_at = excluded.changed_at, is_deleted = excluded.is_deleted',
          [_system.name, name, now[name], time, if (isBack) 1 else 0],
        );
      }
    });
  }
}
