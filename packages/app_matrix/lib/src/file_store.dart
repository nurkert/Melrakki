// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'schema_steps.dart' show deleteForGood;

/// One part of the attachment of a message.
typedef FileKey = ({String chatId, String messageId, AttachmentPart part});

typedef StoredFile = ({int id, int size});

/// A file of which not all pieces are here yet.
final class _Writing {
  _Writing(this.key);

  final FileKey key;
  int? id;

  /// It was deleted meanwhile: nothing more is written, and it is not stored.
  var isCancelled = false;

  void check({required bool isTaken}) {
    if (isCancelled || !isTaken) {
      throw const AccountException.refused(RefusalReason.notFound);
    }
  }
}

/// The attachments of the accounts of a vault, in a database file of their own:
/// writing a large one does not hold up messages.
///
/// They lie in pieces, so that a part of a large file can be read. Each piece
/// is written and deleted by itself, because the database can neither lock nor
/// answer inside a statement. What an interruption leaves is marked and goes
/// with the next start.
final class FileStore {
  FileStore._(this._db, this._budget);

  static const _version = 1;
  static const pieceSize = 1024 * 1024;

  /// Deleted at once: 4 MB take about 30 ms.
  static const _piecesAtOnce = 4;
  static const standardBudget = 2 * 1000 * 1000 * 1000;

  /// On a device that is not to keep much.
  static const smallBudget = 200 * 1000 * 1000;

  final Database _db;
  final int _budget;

  /// Nothing of another account is found, changed or deleted.
  String Function() accountOf = () => '';

  String get accountId => accountOf();

  /// Whether files of a chat may be stored. On a workplace device something can
  /// still be on its way when its chat goes.
  bool Function(String chatId) takes = (_) => true;

  final _writing = <_Writing>{};
  Future<void> _cleaning = Future.value();
  var _isClosed = false;

  static Future<FileStore> open(
    Database db, {
    int budget = standardBudget,
  }) async {
    final version =
        (await db.rawQuery('PRAGMA user_version')).single.values.single! as int;
    if (version > _version) {
      throw const AccountException(AccountFailure.startFailed);
    }
    if (version == 0) {
      // Has to stand before the first table. Gives space back to the system.
      await db.rawQuery('PRAGMA auto_vacuum = INCREMENTAL');
      await db.execute('VACUUM');
      await db.transaction((t) async {
        await t.execute(
          'CREATE TABLE files (id INTEGER PRIMARY KEY, '
          'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
          'message_id TEXT NOT NULL, part TEXT NOT NULL, '
          'size INTEGER NOT NULL, used_at INTEGER NOT NULL, '
          // Own and not sent yet: nobody else has it.
          'is_unsent INTEGER NOT NULL, '
          // Where the server has an own one, with its key.
          'source TEXT, '
          'UNIQUE (account_id, chat_id, message_id, part))',
        );
        await t.execute(
          'CREATE TABLE pieces (file_id INTEGER NOT NULL, '
          'position INTEGER NOT NULL, data BLOB NOT NULL, '
          'UNIQUE (file_id, position))',
        );
        // Files of which not all pieces are here, or only pieces are left. It
        // also gives out the numbers, none of them twice.
        await t.execute(
          'CREATE TABLE unfinished (id INTEGER PRIMARY KEY AUTOINCREMENT)',
        );
        await t.execute(
          'CREATE TABLE written_chats (account_id TEXT NOT NULL, '
          'chat_id TEXT NOT NULL, PRIMARY KEY (account_id, chat_id))',
        );
        await t.execute('PRAGMA user_version = $_version');
      });
    }
    final store = FileStore._(db, budget);
    store._clean();
    return store;
  }

  static const _where =
      'account_id = ? AND chat_id = ? AND message_id = ? AND part = ?';

  List<Object?> _args(FileKey key) => [
    accountId,
    key.chatId,
    key.messageId,
    key.part.name,
  ];

  Future<StoredFile?> find(FileKey key) async {
    final rows = await _db.query(
      'files',
      columns: ['id', 'size'],
      where: _where,
      whereArgs: _args(key),
    );
    if (rows.isEmpty) return null;
    return (id: rows.single['id']! as int, size: rows.single['size']! as int);
  }

  /// Stores a file, which is found only once all of it is here. Fails with
  /// [RefusalReason.tooLong] if it has more than [ChatAttachments.largest]
  /// bytes.
  Future<StoredFile> add(
    FileKey key,
    Stream<List<int>> bytes, {
    bool isUnsent = false,
  }) async {
    // Before anything is waited for, so that no deletion misses it.
    final writing = _Writing(key);
    void check() => writing.check(isTaken: takes(key.chatId));
    _writing.add(writing);
    try {
      check();
      final id = writing.id = await _db.rawInsert(
        'INSERT INTO unfinished DEFAULT VALUES',
      );
      var size = 0;
      var position = 0;
      final waiting = BytesBuilder(copy: false);
      // A copy: the whole file would go to the isolate of the database with a
      // view of it.
      Future<void> write(Uint8List data) {
        check();
        return _db.insert('pieces', {
          'file_id': id,
          'position': position++,
          'data': Uint8List.fromList(data),
        });
      }

      await for (final chunk in bytes) {
        size += chunk.length;
        if (size > ChatAttachments.largest) {
          throw const AccountException.refused(RefusalReason.tooLong);
        }
        waiting.add(chunk);
        if (waiting.length < pieceSize) continue;
        final data = waiting.takeBytes();
        var start = 0;
        for (; data.length - start >= pieceSize; start += pieceSize) {
          await write(Uint8List.sublistView(data, start, start + pieceSize));
        }
        waiting.add(Uint8List.sublistView(data, start));
      }
      if (waiting.isNotEmpty) await write(waiting.takeBytes());
      await _db.transaction((t) async {
        check();
        await _forget(t, _where, _args(key));
        await t.insert('files', {
          'id': id,
          'account_id': accountId,
          'chat_id': key.chatId,
          'message_id': key.messageId,
          'part': key.part.name,
          'size': size,
          'used_at': DateTime.now().millisecondsSinceEpoch,
          'is_unsent': isUnsent ? 1 : 0,
        });
        await t.delete('unfinished', where: 'id = ?', whereArgs: [id]);
      });
      return (id: id, size: size);
    } finally {
      _writing.remove(writing);
      _clean();
    }
  }

  /// Fewer bytes at the end of the file. Null if it was deleted.
  Future<Uint8List?> read(StoredFile file, int start, int length) async {
    final from = min(max(0, start), file.size);
    final end = min(from + (length < 0 ? 0 : length), file.size);
    final result = Uint8List(end - from);
    for (var at = from; at < end;) {
      final offset = at % pieceSize;
      final rows = await _db.rawQuery(
        'SELECT substr(data, ?, ?) AS data FROM pieces '
        'WHERE file_id = ? AND position = ? '
        'AND file_id IN (SELECT id FROM files)',
        [offset + 1, end - at, file.id, at ~/ pieceSize],
      );
      if (rows.isEmpty) return null;
      final piece = rows.single['data']! as Uint8List;
      if (piece.isEmpty) return null;
      result.setAll(at - from, piece);
      at += piece.length;
    }
    return result;
  }

  /// The whole file, one piece after the other. Fails if it is deleted
  /// meanwhile.
  Stream<Uint8List> readPieces(StoredFile file) async* {
    for (var start = 0; start < file.size; start += pieceSize) {
      yield await read(file, start, pieceSize) ??
          (throw const AccountException.refused(RefusalReason.notFound));
    }
  }

  /// It goes later than others now. An hour more or less does not matter, and
  /// saves a write for each picture that is shown again.
  Future<void> markUsed(StoredFile file) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return _db.update(
      'files',
      {'used_at': now},
      where: 'id = ? AND used_at < ?',
      whereArgs: [file.id, now - 3600 * 1000],
    );
  }

  Future<String?> sourceOf(FileKey key) async {
    final rows = await _db.query(
      'files',
      columns: ['source'],
      where: _where,
      whereArgs: _args(key),
    );
    return rows.firstOrNull?['source'] as String?;
  }

  Future<void> setSource(FileKey key, String source) => _db.update(
    'files',
    {'source': source},
    where: _where,
    whereArgs: _args(key),
  );

  /// The server has the message [before] and calls it [after] now.
  Future<void> markSent(String chatId, String before, String after) =>
      _db.transaction((t) async {
        const inMessage = 'account_id = ? AND chat_id = ? AND message_id = ?';
        final own = await t.query(
          'files',
          columns: ['id'],
          where: '$inMessage AND is_unsent = 1',
          whereArgs: [accountId, chatId, before],
        );
        if (own.isEmpty) return;
        await _forget(t, inMessage, [accountId, chatId, after]);
        await t.update(
          'files',
          {'message_id': after, 'is_unsent': 0},
          where: inMessage,
          whereArgs: [accountId, chatId, before],
        );
      });

  /// Messages with own files that wait to be sent.
  Future<List<({String chatId, String messageId})>> unsent() async => [
    for (final row in await _db.query(
      'files',
      distinct: true,
      columns: ['chat_id', 'message_id'],
      where: 'account_id = ? AND is_unsent = 1',
      whereArgs: [accountId],
    ))
      (
        chatId: row['chat_id']! as String,
        messageId: row['message_id']! as String,
      ),
  ];

  Future<bool> hasLinkPictures(String chatId) async => (await _db.query(
    'files',
    columns: ['id'],
    where: 'account_id = ? AND chat_id = ? AND part = ?',
    whereArgs: [accountId, chatId, AttachmentPart.linkPicture.name],
    limit: 1,
  )).isNotEmpty;

  /// Without a [part] all of them.
  Future<void> removeMessage(
    String chatId,
    String messageId, {
    AttachmentPart? part,
  }) async {
    _cancel(
      (key) =>
          key.chatId == chatId &&
          key.messageId == messageId &&
          (part == null || key.part == part),
    );
    await _remove(
      'account_id = ? AND chat_id = ? AND message_id = ?'
      '${part == null ? '' : ' AND part = ?'}',
      [accountId, chatId, messageId, ?part?.name],
    );
  }

  Future<void> removeChat(String chatId) async {
    _cancel((key) => key.chatId == chatId);
    await _remove('account_id = ? AND chat_id = ?', [accountId, chatId]);
    await _db.delete(
      'written_chats',
      where: 'account_id = ? AND chat_id = ?',
      whereArgs: [accountId, chatId],
    );
  }

  /// For a workplace device: nothing stays of chats that are not [chosen], and
  /// with [isStored] no file whose message is not stored, unless it waits to be
  /// sent. Of all accounts. Completes when the bytes are gone.
  Future<void> keepOnly(
    Set<String> chosen, {
    bool Function(String chatId, String messageId)? isStored,
  }) => deleteForGood(_db, () async {
    _cancel((key) => !chosen.contains(key.chatId));
    final gone = [
      for (final row in await _db.query(
        'files',
        columns: ['id', 'chat_id', 'message_id', 'is_unsent'],
      ))
        if (!chosen.contains(row['chat_id']) ||
            isStored != null &&
                row['is_unsent'] == 0 &&
                !isStored(
                  row['chat_id']! as String,
                  row['message_id']! as String,
                ))
          row['id']! as int,
    ];
    await _db.transaction((t) async {
      await _forget(t, 'id IN (${gone.join(',')})', const []);
      for (final row in await t.query('written_chats')) {
        if (chosen.contains(row['chat_id'])) continue;
        await t.delete(
          'written_chats',
          where: 'chat_id = ?',
          whereArgs: [row['chat_id']],
        );
      }
    });
    _clean();
    await _cleaning;
    // The cleaning goes on in silence when something fails.
    if (_writing.isEmpty &&
        await _count('SELECT count(*) FROM unfinished') > 0) {
      throw const AccountException(AccountFailure.unexpected);
    }
  });

  /// Notes that the user has written in a chat.
  Future<void> addWrittenChat(String chatId) async {
    if (!takes(chatId)) return;
    await _db.insert('written_chats', {
      'account_id': accountId,
      'chat_id': chatId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<bool> isWrittenChat(String chatId) async => (await _db.query(
    'written_chats',
    where: 'account_id = ? AND chat_id = ?',
    whereArgs: [accountId, chatId],
  )).isNotEmpty;

  void _cancel(bool Function(FileKey key) matches) {
    for (final writing in _writing) {
      if (matches(writing.key)) writing.isCancelled = true;
    }
  }

  Future<void> _remove(String where, List<Object?> args) async {
    final count = await _db.transaction((t) => _forget(t, where, args));
    if (count > 0) _clean();
  }

  /// From here on they are not found. Their pieces go in [_clean].
  static Future<int> _forget(
    Transaction t,
    String where,
    List<Object?> args,
  ) async {
    await t.rawInsert(
      'INSERT INTO unfinished SELECT id FROM files WHERE $where',
      args,
    );
    return t.delete('files', where: where, whereArgs: args);
  }

  /// Nothing of any account stays. What it is about is gone at once, the bytes
  /// follow in the background and, if that is interrupted, after the next start.
  Future<void> clear() async {
    _cancel((_) => true);
    await _db.transaction((t) async {
      await _forget(t, '1 = 1', const []);
      await t.delete('written_chats');
    });
    _clean();
  }

  void _clean() =>
      _cleaning = _cleaning.then((_) => _cleanUp()).onError((_, _) {});

  /// Deletes what was forgotten or broke off. If there is still too much, what
  /// was not used for the longest time follows.
  Future<void> _cleanUp() async {
    var hasDeleted = false;
    while (!_isClosed) {
      final rows = await _db.query('unfinished', columns: ['id']);
      final id = rows
          .map((row) => row['id']! as int)
          .where((id) => !_writing.any((w) => w.id == id && !w.isCancelled))
          .firstOrNull;
      if (id != null) {
        await _deletePieces(id);
        hasDeleted = true;
      } else if (!await _evict()) {
        break;
      }
    }
    if (!hasDeleted) return;
    for (var left = -1; !_isClosed;) {
      final before = left;
      left = await _count('PRAGMA freelist_count');
      if (left == 0 || left == before) break;
      await _db.rawQuery('PRAGMA incremental_vacuum(1024)');
    }
    // Otherwise the old pages stay in the journal for a while.
    if (!_isClosed) await _db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  Future<int> _count(String query) async =>
      (await _db.rawQuery(query)).single.values.single as int? ?? 0;

  Future<void> _deletePieces(int id) async {
    // From the end, so that what is left is always the beginning.
    while (!_isClosed) {
      final last = await _count(
        'SELECT max(position) FROM pieces WHERE file_id = $id',
      );
      final count = await _db.delete(
        'pieces',
        where: 'file_id = ? AND position > ?',
        whereArgs: [id, last - _piecesAtOnce],
      );
      if (count > 0) continue;
      await _db.delete('unfinished', where: 'id = ?', whereArgs: [id]);
      return;
    }
  }

  /// False if there is not too much, or nothing that may go.
  Future<bool> _evict() async {
    final tooMuch = await _count('SELECT sum(size) FROM files') - _budget;
    if (tooMuch <= 0) return false;
    final oldest = await _db.query(
      'files',
      columns: ['id', 'size'],
      where: 'is_unsent = 0',
      orderBy: 'used_at',
      limit: 100,
    );
    final ids = <int>[];
    var size = 0;
    for (final row in oldest) {
      if (size >= tooMuch) break;
      ids.add(row['id']! as int);
      size += row['size']! as int;
    }
    if (ids.isEmpty) return false;
    await _db.transaction((t) => _forget(t, 'id IN (${ids.join(',')})', []));
    return true;
  }

  /// Completes when nothing more is to be deleted.
  @visibleForTesting
  Future<void> get cleaned => _cleaning;

  /// Ends after the step that is running. The database is closed by its owner.
  Future<void> close() {
    _isClosed = true;
    return _cleaning;
  }
}
