// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:sqflite_common/sqlite_api.dart';

/// Small things this device remembers for one account, such as the open chat and
/// a recording that is not sent yet. They lie in the vault and are read once,
/// when it opens. Drafts are with the account.
final class LocalStore {
  LocalStore._(this._database, this._values);

  static Future<LocalStore> open(Database database) async {
    await database.execute(
      'CREATE TABLE IF NOT EXISTS local '
      '(name TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL) WITHOUT ROWID',
    );
    return LocalStore._(database, {
      for (final row in await database.query('local'))
        row['name']! as String: row['value']! as String,
    });
  }

  /// While somebody does much, not every change is written at once.
  static const _pause = Duration(milliseconds: 400);

  final Database _database;
  final Map<String, String> _values;
  final _changed = <String>{};
  Timer? _timer;
  bool _isClosed = false;
  Future<void> _writing = Future.value();

  String? operator [](String name) => _values[name];

  /// Every name that is used, those with a colon followed by the ID of a chat.
  /// A new one also needs a line in `kept_tables.dart` of `app_matrix`, which
  /// says when it goes from a workplace device.
  static const names = {
    'account',
    'open_chat',
    'held_unread',
    'recent_chats',
    'recent_commands',
    'recent_emoji',
    'voice:',
    'voice_speed',
    'voices_heard',
    'voices_since',
    'deleting:',
    'notices_before:',
    'notice_level',
    'notice_asked',
    'notice_ids',
    'issues:',
    'identity_later',
    'link_previews',
    'link_previews_encrypted',
    'thread:',
    'poll:',
    'pollChange:',
    // Of earlier versions, see `former_drafts.dart`.
    'draft:',
    'draftFor:',
    'draftBehind:',
    'draftBehindFor:',
  };

  static bool _isListed(String name) =>
      names.contains(name.substring(0, name.indexOf(':') + 1)) ||
      names.contains(name);

  /// What may be kept of a value, on a workplace device. Something can still be
  /// written about a chat after it is gone: then it is left as it is.
  String? Function(String name, String value)? limit;

  /// Null or an empty text removes the value.
  void operator []=(String name, String? value) {
    assert(_isListed(name), 'LocalStore.names does not have "$name"');
    if (value != null && value.isNotEmpty) {
      value = limit == null ? value : limit!(name, value);
      if (value == null) return;
    }
    final next = value == null || value.isEmpty ? null : value;
    if (_isClosed || _values[name] == next) return;
    next == null ? _values.remove(name) : _values[name] = next;
    _changed.add(name);
    _timer ??= Timer(_pause, () => unawaited(flush()));
  }

  /// Writes what has changed. Fails silently: the texts are still here, and
  /// the next change tries again.
  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _writing = _writing.then((_) => _write());
  }

  /// The same, but fails if something could not be written. After it, what was
  /// removed is not in the files any more either.
  Future<void> settle() async {
    await flush();
    if (_changed.isNotEmpty) throw StateError('not written');
    final result = await _database.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    if (result.firstOrNull?.values.firstOrNull == 1) {
      throw StateError('the journal is in use');
    }
  }

  /// The same, and writes the file anew: SQLite can leave copies of a row in a
  /// page when others move.
  Future<void> settleForGood() async {
    await flush();
    await _database.execute('VACUUM');
    await settle();
  }

  Future<void> _write() async {
    final names = [..._changed];
    if (names.isEmpty) return;
    _changed.clear();
    try {
      await _database.transaction((transaction) async {
        for (final name in names) {
          await transaction.delete(
            'local',
            where: 'name = ?',
            whereArgs: [name],
          );
          if (_values[name] case final value?) {
            await transaction.insert('local', {'name': name, 'value': value});
          }
        }
      });
    } on Object {
      _changed.addAll(names);
    }
  }

  static const _owner = 'account';

  /// Removes everything unless it belongs to [userId], which is null while
  /// nobody is signed in. What was meant for the chats of one account is never
  /// shown to the next.
  void belongTo(String? userId) {
    if (userId != null && _values[_owner] == userId) return;
    [..._values.keys].forEach(_remove);
    this[_owner] = userId;
  }

  void _remove(String name) => this[name] = null;

  /// The values whose name begins with [prefix].
  List<String> all(String prefix) => [
    for (final MapEntry(:key, :value) in _values.entries)
      if (key.startsWith(prefix)) value,
  ];

  /// The names that begin with [prefix].
  List<String> namesWith(String prefix) => [
    for (final name in _values.keys)
      if (name.startsWith(prefix)) name,
  ];

  /// Writes the rest and forgets every text.
  Future<void> close() async {
    _isClosed = true;
    await flush();
    _values.clear();
    _changed.clear();
  }
}
