// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../database/encrypted_database.dart';

/// A [SearchIndex] in an encrypted file of its own. Whoever opens it gives
/// each account another file, or empties it between two.
///
/// Texts are stored only as folded words. The table for them is part of SQLite
/// (FTS5).
final class EncryptedSearchIndex implements SearchIndex {
  EncryptedSearchIndex._(this._replace);

  /// Of the tables and of [SearchText]. Another one means a new index.
  @visibleForTesting
  static const rules = 1;

  /// Positions in one second. Messages of the same moment take others.
  static const _perSecond = 256;

  /// As much as a statement for the database takes at once.
  static const _step = 20;

  static final _random = Random();

  final Future<Database> Function() _replace;
  late Database _db;
  late String _id;

  /// Of chats and people.
  final _places = <String, int>{};

  /// [open] and [replace] are those of the vault, for one file. A file that is
  /// damaged or from another version is replaced.
  static Future<EncryptedSearchIndex> open(
    Future<Database> Function() open,
    Future<Database> Function() replace,
  ) => _guarded(() async {
    final index = EncryptedSearchIndex._(replace);
    try {
      index._db = await open();
      if (await index._readId()) return index;
    } on DatabaseNotOpened catch (e) {
      if (e.failure != DatabaseFailure.rejected) rethrow;
    } on DatabaseException catch (e) {
      if (!_isDamage(e)) rethrow;
    }
    await index._startAnew();
    return index;
  });

  @override
  String get id => _id;

  /// False if there is no index of this version.
  Future<bool> _readId() async {
    final tables = await _db.query(
      'sqlite_master',
      where: "name IN ('meta', 'places', 'items', 'texts')",
    );
    if (tables.length != 4) return false;
    final meta = {
      for (final row in await _db.query('meta')) row['name']: row['value'],
    };
    if (meta['rules'] != '$rules') return false;
    final id = meta['id'];
    if (id is! String) return false;
    _id = id;
    return true;
  }

  Future<void> _startAnew() async {
    _places.clear();
    _db = await _replace();
    await _db.transaction((t) async {
      final batch = t.batch()
        ..execute(
          'CREATE TABLE meta (name TEXT PRIMARY KEY NOT NULL, '
          'value TEXT NOT NULL) WITHOUT ROWID',
        )
        ..execute(
          'CREATE TABLE places (id INTEGER PRIMARY KEY, '
          'place TEXT NOT NULL UNIQUE)',
        )
        ..execute(
          'CREATE TABLE items (id INTEGER PRIMARY KEY, '
          'place INTEGER NOT NULL, item TEXT NOT NULL, UNIQUE (place, item))',
        )
        ..execute(
          'CREATE VIRTUAL TABLE texts '
          "USING fts5(words, parts, scope, tokenize = 'ascii')",
        )
        // Otherwise a deleted word stays until its part of the table is
        // written again.
        ..execute("INSERT INTO texts(texts, rank) VALUES ('secure-delete', 1)")
        ..execute("INSERT INTO meta VALUES ('rules', '$rules')")
        ..execute("INSERT INTO meta VALUES ('id', lower(hex(randomblob(16))))");
      await batch.commit(noResult: true);
    });
    if (!await _readId()) {
      throw const SearchIndexException(SearchIndexFailure.failed);
    }
  }

  @override
  Future<void> apply(List<SearchDocument> put, List<SearchItem> removed) =>
      _guarded(() async {
        final texts = <({String words, String parts})>[];
        final pauses = WorkPauses();
        for (final SearchDocument(:text) in put) {
          if (text.length > SearchText.long) {
            texts.add(await _indexAside(text));
            pauses.restart();
          } else {
            texts.add(SearchText.index(text));
            await pauses.pause();
          }
        }
        // Forgotten again if the transaction fails.
        final newPlaces = <String, int>{};
        await _db.transaction((t) async {
          await _findPlaces(t, newPlaces, {
            for (final document in put) ...[document.place, document.senderId],
            for (final item in removed) item.place,
          }, canAdd: put.isNotEmpty);
          int? placeOf(String place) => _places[place] ?? newPlaces[place];

          final old = await _rowsOf(t, [
            for (final d in put) (place: placeOf(d.place)!, item: d.item),
            for (final item in removed)
              if (placeOf(item.place) case final place?)
                (place: place, item: item.item),
          ]);
          final batch = t.batch();
          final deleted = <int>{};
          void delete(int id) {
            deleted.add(id);
            batch
              ..rawDelete('DELETE FROM texts WHERE rowid = ?', [id])
              ..rawDelete('DELETE FROM items WHERE id = ?', [id]);
          }

          for (final item in removed) {
            final row = old.remove((
              place: placeOf(item.place),
              item: item.item,
            ));
            if (row != null) delete(row.id);
          }
          final wanted = <int>[];
          final changed = <(SearchDocument, int, String)>[];
          for (final (i, document) in put.indexed) {
            final place = placeOf(document.place)!;
            final scope = 'c$place s${placeOf(document.senderId)}';
            final position = _positionAt(document.time);
            final row = old[(place: place, item: document.item)];
            if (row != null) {
              // The time of an own message changes when the server has accepted
              // it. Then it moves, however little that is: it would stand on
              // the wrong side of one that has its time from the server.
              if (row.words == texts[i].words &&
                  row.scope == scope &&
                  await _isInPlace(t, row.id, position)) {
                continue;
              }
              delete(row.id);
            }
            changed.add((document, i, scope));
            wanted.add(position);
          }
          final free = await _freePositions(t, wanted, deleted);
          for (final (j, (document, i, scope)) in changed.indexed) {
            batch
              ..rawInsert('INSERT INTO items VALUES (?, ?, ?)', [
                free[j],
                placeOf(document.place),
                document.item,
              ])
              ..rawInsert(
                'INSERT INTO texts(rowid, words, parts, scope) '
                'VALUES (?, ?, ?, ?)',
                [free[j], texts[i].words, texts[i].parts, scope],
              );
          }
          await batch.commit(noResult: true);
        });
        _places.addAll(newPlaces);
      });

  /// On its own, because the closure takes everything around it along.
  static Future<({String words, String parts})> _indexAside(String text) =>
      Isolate.run(() => SearchText.index(text));

  /// The numbers of [names] that are not known yet, new ones with [canAdd].
  Future<void> _findPlaces(
    Transaction t,
    Map<String, int> into,
    Set<String> names, {
    required bool canAdd,
  }) async {
    final unknown = [
      for (final name in names)
        if (!_places.containsKey(name)) name,
    ];
    if (unknown.isEmpty) return;
    if (canAdd) {
      final batch = t.batch();
      for (final name in unknown) {
        batch.rawInsert('INSERT OR IGNORE INTO places(place) VALUES (?)', [
          name,
        ]);
      }
      await batch.commit(noResult: true);
    }
    for (final row in await t.query(
      'places',
      where: 'place IN (${_marks(unknown.length)})',
      whereArgs: unknown,
    )) {
      into[row['place']! as String] = row['id']! as int;
    }
  }

  static Future<
    Map<({int? place, String item}), ({int id, String words, String scope})>
  >
  _rowsOf(Transaction t, List<({int place, String item})> items) async {
    if (items.isEmpty) return {};
    final rows = await t.rawQuery(
      'SELECT items.id, place, item, words, scope FROM items '
      'CROSS JOIN texts ON texts.rowid = items.id WHERE (place, item) IN '
      '(VALUES ${List.filled(items.length, '(?, ?)').join(', ')})',
      [
        for (final (:place, :item) in items) ...[place, item],
      ],
    );
    return {
      for (final row in rows)
        (place: row['place']! as int, item: row['item']! as String): (
          id: row['id']! as int,
          words: row['words']! as String,
          scope: row['scope']! as String,
        ),
    };
  }

  /// A sender can write any time. One in the future would stay on top for ever.
  static int _positionAt(DateTime time) {
    final latest = DateTime.now().add(const Duration(days: 1));
    final used = time.isAfter(latest) ? latest : time;
    final milliseconds = used.millisecondsSinceEpoch;
    return milliseconds <= 0 ? 0 : milliseconds * _perSecond ~/ 1000;
  }

  /// As far before its time a message is put next to others of that moment.
  static const _near = 32;

  /// Whether [id] is where a message belongs whose time gives [position]: there,
  /// or before it because all between them is taken.
  static Future<bool> _isInPlace(Transaction t, int id, int position) async {
    if (id >= position) return id == position;
    final from = max(id, position - _near);
    final rows = await t.rawQuery(
      'SELECT count(*) AS n FROM items WHERE id > ? AND id <= ?',
      [from, position],
    );
    return rows.single['n'] == position - from;
  }

  /// A place that nobody has for each of [wanted], as near before it as
  /// possible. Those of [deleted] are still in the table, but free.
  static Future<List<int>> _freePositions(
    Transaction t,
    List<int> wanted,
    Set<int> deleted,
  ) async {
    const near = _near;
    final taken = <int>{};
    Future<void> look(Iterable<int> ends) async {
      final all = ends.toList();
      if (all.isEmpty) return;
      final rows = await t.rawQuery(
        'SELECT id FROM items WHERE '
        '${List.filled(all.length, 'id BETWEEN ? AND ?').join(' OR ')}',
        [
          for (final end in all) ...[end - near + 1, end],
        ],
      );
      taken.addAll([
        for (final row in rows)
          if (row['id']! as int case final id when !deleted.contains(id)) id,
      ]);
    }

    await look(wanted);
    final result = <int>[];
    for (final position in wanted) {
      var end = position;
      var reach = near;
      while (true) {
        var free = end;
        while (free > end - near && taken.contains(free)) {
          free--;
        }
        if (free > end - near) {
          taken.add(free);
          result.add(free);
          break;
        }
        // Any number can claim the same moment. So it looks at a random place
        // before it, and twice as far back each time: soon most are free there.
        if (reach < 1 << 31) reach *= 2;
        end = position - _random.nextInt(reach);
        await look([end]);
      }
    }
    return result;
  }

  @override
  Future<bool> removeSome(String place) => _guarded(
    () => _db.transaction((t) async {
      final found = await t.query(
        'places',
        where: 'place = ?',
        whereArgs: [place],
      );
      if (found.isEmpty) return false;
      final number = found.single['id'];
      final rows = await t.query(
        'items',
        columns: ['id'],
        where: 'place = ?',
        whereArgs: [number],
        limit: _step,
      );
      final batch = t.batch();
      for (final row in rows) {
        batch
          ..rawDelete('DELETE FROM texts WHERE rowid = ?', [row['id']])
          ..rawDelete('DELETE FROM items WHERE id = ?', [row['id']]);
      }
      await batch.commit(noResult: true);
      return rows.length == _step;
    }),
  );

  @override
  Future<void> tidy(
    List<SearchItem> removed,
    bool Function(String place) knows,
  ) => _guarded(() async {
    final gone = <String>[];
    await _db.transaction((t) async {
      // All at once, because somebody waits for it.
      final rows = await t.rawQuery(
        'SELECT items.id FROM json_each(?) AS gone '
        "CROSS JOIN places ON places.place = gone.value ->> '\$[0]' "
        'CROSS JOIN items ON items.place = places.id '
        "AND items.item = gone.value ->> '\$[1]' ORDER BY items.id",
        [
          jsonEncode([
            for (final (:place, :item) in removed) [place, item],
          ]),
        ],
      );
      final ids = jsonEncode([for (final row in rows) row['id']]);
      for (final (table, id) in [('texts', 'rowid'), ('items', 'id')]) {
        await t.rawDelete(
          'DELETE FROM $table WHERE $id IN (SELECT value FROM json_each(?))',
          [ids],
        );
      }
      for (final row in await t.query('places')) {
        final name = row['place']! as String;
        if (knows(name)) continue;
        final id = row['id']! as int;
        // Another place can get its number, and must not get what is left.
        final used = await t.rawQuery(
          'SELECT 1 FROM items WHERE place = ?1 UNION ALL '
          'SELECT 1 FROM texts WHERE texts MATCH ?2 LIMIT 1',
          [id, 'scope : "s$id"'],
        );
        if (used.isNotEmpty) continue;
        await t.delete('places', where: 'id = ?', whereArgs: [id]);
        gone.add(name);
      }
    });
    gone.forEach(_places.remove);
    // SQLite leaves copies in a page when rows move to the next one. Whoever
    // was interrupted before this comes with the same [removed] again.
    if (removed.isNotEmpty || gone.isNotEmpty) await _db.execute('VACUUM');
    final journal = await _db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    if (journal.firstOrNull?['busy'] != 0) {
      throw const SearchIndexException(SearchIndexFailure.failed);
    }
  });

  @override
  Future<List<SearchMatch>> find(
    SearchQuery query, {
    String? place,
    String? senderId,
    Set<String> withoutSenders = const {},
    int? before,
    required int limit,
  }) => _guarded(() async {
    if (query.isEmpty || limit <= 0) return const [];
    final scope = <String>[];
    for (final (letter, name) in [('c', place), ('s', senderId)]) {
      if (name == null) continue;
      final rows = await _db.query(
        'places',
        columns: ['id'],
        where: 'place = ?',
        whereArgs: [name],
      );
      if (rows.isEmpty) return const [];
      scope.add(' AND scope : "$letter${rows.single['id']}"');
    }
    final without = withoutSenders.isEmpty
        ? const <Map<String, Object?>>[]
        : await _db.query(
            'places',
            columns: ['id'],
            where: 'place IN (SELECT value FROM json_each(?))',
            whereArgs: [
              jsonEncode([...withoutSenders]),
            ],
          );
    // One list of words, however many they are.
    final ignored = without.isEmpty
        ? ''
        : ' NOT scope : (${[for (final row in without) '"s${row['id']}"'].join(' OR ')})';
    final rows = await _db.rawQuery(
      'SELECT items.id, places.place, items.item FROM texts '
      'CROSS JOIN items ON items.id = texts.rowid '
      'CROSS JOIN places ON places.id = items.place '
      'WHERE texts MATCH ? ${before == null ? '' : 'AND texts.rowid < ? '}'
      'ORDER BY texts.rowid DESC LIMIT ?',
      ['((${query.expression})${scope.join()})$ignored', ?before, limit],
    );
    return [
      for (final row in rows)
        (
          position: row['id']! as int,
          place: row['place']! as String,
          item: row['item']! as String,
        ),
    ];
  });

  static String _marks(int count) => List.filled(count, '?').join(', ');

  @override
  Future<void> clear() => _guarded(_startAnew);

  @override
  Future<void> close() => _guarded(() => _db.close());

  static bool _isDamage(DatabaseException e) =>
      // The lower part of the code: a damaged table has its own upper one. 26
      // stands for a file that is no database.
      const {11, 26}.contains((e.getResultCode() ?? 0) & 0xFF);

  /// The driver prints failing statements with their values, and its exceptions
  /// carry them.
  static Future<T> _guarded<T>(Future<T> Function() action) =>
      EncryptedDatabase.quietly(() async {
        try {
          return await action();
        } on SearchIndexException {
          rethrow;
        } on DatabaseException catch (e) {
          throw SearchIndexException(
            _isDamage(e)
                ? SearchIndexFailure.damaged
                : e.isDatabaseClosedError()
                ? SearchIndexFailure.closed
                : SearchIndexFailure.failed,
          );
        } on StateError {
          // The vault is locked.
          throw const SearchIndexException(SearchIndexFailure.closed);
        } catch (_) {
          throw const SearchIndexException(SearchIndexFailure.failed);
        }
      });
}
