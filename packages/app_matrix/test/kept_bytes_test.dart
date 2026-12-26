// SPDX-License-Identifier: AGPL-3.0-or-later
//
// SQLite overwrites a row that is deleted, but not the copies that stay in a
// page when its other rows move. With enough rows that happens every time.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/schema_steps.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:app_vault/testing.dart' show EncryptedSearchIndex;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/storage.dart';

const _gone = 'marmot';
const _left = 'badger';
const _rows = 3000;

void main() {
  late Directory folder;
  late Database db;

  setUpAll(loadLibrary);

  /// Without encryption, but else as the app opens it.
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('bytes-');
    db = await databaseFactoryFfi.openDatabase(
      '${folder.path}/plain.db',
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await db.rawQuery('PRAGMA journal_mode = WAL');
    await db.execute('PRAGMA secure_delete = ON');
    await db.execute('PRAGMA temp_store = MEMORY');
  });
  tearDown(() async {
    await db.close();
    folder.deleteSync(recursive: true);
  });

  bool has(String word) => folder.listSync().whereType<File>().any(
    (file) => latin1.decode(file.readAsBytesSync()).contains(word),
  );

  /// Two of three rows have to go. Random, but the same each time.
  Iterable<(int, String, int)> words() sync* {
    final random = Random(1);
    for (var i = 0; i < _rows; i++) {
      yield (i, random.nextInt(3) > 0 ? _gone : _left, random.nextInt(900));
    }
  }

  group('messages', () {
    setUp(() async {
      await db.execute('CREATE TABLE rows (k TEXT PRIMARY KEY, v TEXT)');
      final batch = db.batch();
      final random = Random(2);
      for (final (i, word, size) in words()) {
        batch.insert('rows', {
          'k': '${random.nextInt(1 << 32)} $i',
          'v': '$word $i ${'x' * size}',
        });
      }
      await batch.commit(noResult: true);
      await emptyJournal(db);
    });

    Future<void> delete() async {
      final batch = db.batch();
      for (final row in await db.query('rows')) {
        if ('${row['v']}'.startsWith(_gone)) {
          batch.delete('rows', where: 'k = ?', whereArgs: [row['k']]);
        }
      }
      await batch.commit(noResult: true);
    }

    test('that are only deleted leave copies', () async {
      await delete();
      await emptyJournal(db);
      expect(has(_gone), isTrue, reason: 'then the other tests prove nothing');
    });

    test('that are deleted for good do not', () async {
      await deleteForGood(db, delete);
      expect(has(_gone), isFalse);
      expect(has(_left), isTrue);
    });

    test('that were deleted before an interruption do not either', () async {
      await expectLater(
        deleteForGood(db, () async {
          await delete();
          throw StateError('interrupted');
        }),
        throwsStateError,
      );
      expect(has(_gone), isTrue);
      await deleteForGood(db, () async {});
      expect(has(_gone), isFalse);
    });

    test('are not written anew if nothing was deleted', () async {
      await delete();
      await emptyJournal(db);
      await deleteForGood(db, () async {});
      expect(has(_gone), isTrue);
    });
  });

  test('notes about messages leave no copies', () async {
    final trust = await TrustStore.open(db);
    final time = DateTime(2030);
    final random = Random(3);
    await db.transaction((t) async {
      final batch = t.batch();
      for (final (i, word, size) in words()) {
        batch.insert('kept_events', {
          'room_id': '!$word:example.test',
          'event_id': '\$${random.nextInt(1 << 32)}$i${'x' * (size ~/ 10)}',
          'arrived': time.millisecondsSinceEpoch,
        });
      }
      await batch.commit(noResult: true);
    });
    expect(has(_gone), isTrue);
    await trust.keepOnly(chosen: {'!$_left:example.test'}, known: (_) => true);
    expect(has(_gone), isFalse);
    expect(has(_left), isTrue);
  });

  for (final way in ['the next unlock', 'dismissing another one']) {
    test('what was told of ended chats is gone after $way', () async {
      final store = await WorkStore.open(db);
      final now = DateTime(2030);
      final random = Random(4);
      final all = [
        for (final (i, word, size) in words().take(600))
          ChatEnding(
            chatId: '!${random.nextInt(1 << 32)}$i:example.test',
            kind: EndingKind.removed,
            name: '$word choir',
            by: const Person('@bob:example.test', 'Bob'),
            reason: 'x' * size,
            time: now,
          ),
      ];
      for (final ending in all) {
        await store.addEnding(ending);
      }
      final last = all.lastWhere((ending) => ending.name!.contains(_gone));
      for (final ending in all) {
        // As on a device of the user.
        if (ending.name!.contains(_gone) && ending != last) {
          await store.removeEnding(ending.chatId);
        }
      }
      if (way == 'the next unlock') await store.removeEnding(last.chatId);
      await emptyJournal(db);
      expect(has(_gone), isTrue, reason: 'only deleted, copies stay');
      way == 'the next unlock'
          ? await store.dropOld(DateTime(2029), now: now)
          : await store.dismissForGood(last.chatId);
      expect(has(_gone), isFalse);
      expect(has(_left), isTrue);
      await store.close();
    });
  }

  test('words of the search leave no copies', () async {
    final index = await EncryptedSearchIndex.open(
      () async => db,
      () async => db,
    );
    final time = DateTime(2030);
    final all = [
      for (final (i, word, _) in words())
        SearchDocument(
          place: '!$word:example.test',
          item: '\$$word$i',
          senderId: '@bob:example.test',
          time: time,
          text: '$word number $i',
        ),
    ];
    for (var i = 0; i < _rows; i += 100) {
      await index.apply(all.sublist(i, i + 100), const []);
    }
    expect(has(_gone), isTrue);
    await index.tidy([
      for (final document in all)
        if (document.place.contains(_gone))
          (place: document.place, item: document.item),
    ], (place) => !place.contains(_gone));
    expect(has(_gone), isFalse);
    expect(has(_left), isTrue);
  });
}
