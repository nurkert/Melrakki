// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// What the queue of [StoredAction]s does. The names are in the database.
enum ActionKind { delete, takeBackReaction, pin, unpin, read, markUnread }

/// Something to tell the server that the SDK would forget while offline.
final class StoredAction {
  const StoredAction({
    required this.id,
    required this.chatId,
    required this.kind,
    this.target = '',
    this.value,
    this.hasFailed = false,
  });

  /// Goes to the server with it, which so does nothing twice.
  final String id;
  final String chatId;
  final ActionKind kind;

  /// The event it is about.
  final String target;

  /// The reason with [ActionKind.delete], [public] with [ActionKind.read].
  final String? value;
  final bool hasFailed;

  static const public = 'public';

  StoredAction withFailure({required bool hasFailed}) => StoredAction(
    id: id,
    chatId: chatId,
    kind: kind,
    target: target,
    value: value,
    hasFailed: hasFailed,
  );
}

/// Our own unfinished work of an account: drafts, what the server has not been
/// told yet, the chats the user has asked to join, and those that others have
/// ended.
final class WorkStore {
  WorkStore._(this._db, this._drafts, this.actions, this.asked, this.endings);

  static const _version = 1;

  final Database _db;
  final Map<(String, String), Draft> _drafts;

  /// As they were when the store was opened, oldest first.
  final List<StoredAction> actions;

  /// The names of the chats the user has asked to join, by their IDs. The SDK
  /// drops what the server says about them, which it does only once.
  final Map<String, String?> asked;

  /// What the user has not dismissed yet, by the IDs of the chats.
  final Map<String, ChatEnding> endings;

  final _nextDrafts = <(String, String), (String, Draft?)>{};
  Future<void>? _writing;

  static Future<WorkStore> open(Database db) async {
    final version =
        (await db.rawQuery('PRAGMA user_version')).single.values.single! as int;
    if (version > _version) {
      throw const AccountException(AccountFailure.startFailed);
    }
    if (version == 0) {
      await db.transaction((t) async {
        // Ready for the encrypted sync: see "Stored data" in the plan.
        await t.execute(
          'CREATE TABLE drafts ('
          'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
          'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
          'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
          'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
          'text TEXT NOT NULL, reply_to TEXT, edit_of TEXT, '
          'UNIQUE (account_id, chat_id))',
        );
        await t.execute(
          'CREATE TABLE actions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
          'id TEXT NOT NULL UNIQUE, chat_id TEXT NOT NULL, '
          'kind TEXT NOT NULL, target TEXT NOT NULL, value TEXT, '
          'has_failed INTEGER NOT NULL)',
        );
        await t.execute(
          'CREATE TABLE asked_chats (chat_id TEXT PRIMARY KEY, name TEXT)',
        );
        await t.execute(
          'CREATE TABLE ended_chats (chat_id TEXT PRIMARY KEY, '
          'kind TEXT NOT NULL, name TEXT, by_id TEXT NOT NULL, '
          'by_name TEXT NOT NULL, reason TEXT, time INTEGER NOT NULL)',
        );
        await t.execute('PRAGMA user_version = $_version');
      });
    }
    return WorkStore._(
      db,
      {
        for (final row in await db.query('drafts', where: 'is_deleted = 0'))
          (row['account_id']! as String, row['chat_id']! as String): Draft(
            row['text']! as String,
            replyTo: row['reply_to'] as String?,
            editOf: row['edit_of'] as String?,
          ),
      },
      [
        for (final row in await db.query('actions', orderBy: 'position'))
          StoredAction(
            id: row['id']! as String,
            chatId: row['chat_id']! as String,
            kind: ActionKind.values.byName(row['kind']! as String),
            target: row['target']! as String,
            value: row['value'] as String?,
            hasFailed: row['has_failed'] == 1,
          ),
      ],
      {
        for (final row in await db.query('asked_chats'))
          row['chat_id']! as String: row['name'] as String?,
      },
      {
        for (final row in await db.query('ended_chats', orderBy: 'time'))
          row['chat_id']! as String: ChatEnding(
            chatId: row['chat_id']! as String,
            kind: EndingKind.values.byName(row['kind']! as String),
            name: row['name'] as String?,
            by: Person(row['by_id']! as String, row['by_name']! as String),
            reason: row['reason'] as String?,
            time: DateTime.fromMillisecondsSinceEpoch(row['time']! as int),
          ),
      },
    );
  }

  Draft? draftOf(String accountId, String chatId) =>
      _drafts[(accountId, chatId)];

  /// While one is written, only the newest of the next ones waits.
  Future<void> saveDraft(
    String accountId,
    String deviceId,
    String chatId,
    Draft? draft,
  ) {
    final key = (accountId, chatId);
    final next = draft == null || draft.isEmpty ? null : draft;
    next == null ? _drafts.remove(key) : _drafts[key] = next;
    _nextDrafts[key] = (deviceId, next);
    // The one that is running may have passed this chat already.
    final before = _writing;
    return _writing = () async {
      await before?.onError((_, _) {});
      await _writeDrafts();
    }();
  }

  Future<void> _writeDrafts() async {
    if (_nextDrafts.isEmpty) return;
    final next = {..._nextDrafts};
    _nextDrafts.clear();
    try {
      await _db.transaction((t) async {
        for (final MapEntry(key: (account, chat), value: (device, draft))
            in next.entries) {
          await t.rawInsert(
            'INSERT INTO drafts (account_id, chat_id, version, changed_at, '
            'device_id, is_deleted, text, reply_to, edit_of) '
            'VALUES (?, ?, 1, ?, ?, ?, ?, ?, ?) '
            'ON CONFLICT (account_id, chat_id) DO UPDATE SET '
            'version = version + 1, changed_at = excluded.changed_at, '
            'device_id = excluded.device_id, '
            'is_deleted = excluded.is_deleted, text = excluded.text, '
            'reply_to = excluded.reply_to, edit_of = excluded.edit_of',
            [
              account,
              chat,
              DateTime.now().millisecondsSinceEpoch,
              device,
              if (draft == null) 1 else 0,
              draft?.text ?? '',
              draft?.replyTo,
              draft?.editOf,
            ],
          );
        }
      });
    } catch (_) {
      // Tried again with the next one, unless that is newer.
      next.forEach((key, value) => _nextDrafts.putIfAbsent(key, () => value));
      rethrow;
    }
  }

  /// Completes when all drafts are written.
  Future<void> finish() async => await _writing;

  /// Stores [added] and removes the actions it makes needless, together.
  Future<void> replace(Iterable<String> removed, [StoredAction? added]) =>
      _db.transaction((t) async {
        for (final id in removed) {
          await t.delete('actions', where: 'id = ?', whereArgs: [id]);
        }
        if (added == null) return;
        await t.insert('actions', {
          'id': added.id,
          'chat_id': added.chatId,
          'kind': added.kind.name,
          'target': added.target,
          'value': added.value,
          'has_failed': added.hasFailed ? 1 : 0,
        });
      });

  Future<void> setFailed(String id, {required bool hasFailed}) => _db.update(
    'actions',
    {'has_failed': hasFailed ? 1 : 0},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> addAsked(String chatId, String? name) async {
    asked[chatId] = name;
    await _db.insert('asked_chats', {
      'chat_id': chatId,
      'name': name,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeAsked(String chatId) async {
    if (!asked.containsKey(chatId)) return;
    asked.remove(chatId);
    await _db.delete('asked_chats', where: 'chat_id = ?', whereArgs: [chatId]);
  }

  Future<void> addEnding(ChatEnding ending) async {
    endings[ending.chatId] = ending;
    await _db.insert('ended_chats', {
      'chat_id': ending.chatId,
      'kind': ending.kind.name,
      'name': ending.name,
      'by_id': ending.by.id,
      'by_name': ending.by.name,
      'reason': ending.reason,
      'time': ending.time.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeEnding(String chatId) async {
    if (endings.remove(chatId) == null) return;
    await _db.delete('ended_chats', where: 'chat_id = ?', whereArgs: [chatId]);
  }

  /// Nothing of a chat that the user has left stays, except for an ending.
  Future<void> removeChat(String chatId) async {
    await finish().onError((_, _) {});
    _drafts.removeWhere((key, _) => key.$2 == chatId);
    _nextDrafts.removeWhere((key, _) => key.$2 == chatId);
    actions.removeWhere((action) => action.chatId == chatId);
    asked.remove(chatId);
    await _db.transaction((t) async {
      for (final table in ['drafts', 'actions', 'asked_chats']) {
        await t.delete(table, where: 'chat_id = ?', whereArgs: [chatId]);
      }
    });
  }

  Future<void> clearActions() async {
    actions.clear();
    await _db.delete('actions');
  }

  Future<void> clear() async {
    await finish().onError((_, _) {});
    _drafts.clear();
    _nextDrafts.clear();
    await clearActions();
    await _db.delete('drafts');
    asked.clear();
    await _db.delete('asked_chats');
    endings.clear();
    await _db.delete('ended_chats');
    // Otherwise the old pages stay in the journal for a while.
    await _db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  }
}
