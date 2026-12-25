// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/shared_store.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/matchers.dart';
import 'support/storage.dart';

const anna = '@anna:example.test';
const ben = '@ben:example.test';
const chat = '!a:example.test';
const place = (accountId: anna, kind: SharedKind.drafts, key: chat);

/// The drafts of a device as records that it may share.
void main() {
  late Storage storage;
  late Database db;
  late WorkStore store;
  var now = DateTime(2026, 3, 3, 12);

  Future<void> open() async {
    db = await storage.open('work');
    store = await WorkStore.open(db, now: () => now);
    store.shared.device = 'PHONE';
  }

  Future<void> restart() async {
    await store.close();
    await db.close();
    await open();
  }

  setUp(() async {
    storage = await Storage.temporary();
    await open();
  });
  tearDown(() async {
    await store.close().onError((_, _) {});
    await db.close();
    storage.delete();
  });

  Future<List<Map<String, Object?>>> rows() =>
      db.query('shared', orderBy: 'account_id, key');

  test('typing writes at most once in 400 ms', () async {
    // The first one makes the row, so that its version counts the writes.
    final time = Stopwatch()..start();
    var changes = 0;
    while (time.elapsedMilliseconds < 2000) {
      store.saveDraft(anna, chat, Draft('letter ${changes++}')).ignore();
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final last = Draft('letter $changes');
    await store.saveDraft(anna, chat, last);
    final writes = (await rows()).single['version']! as int;
    expect(changes, greaterThan(50));
    // One more, because the time also began with a letter.
    expect(writes, inInclusiveRange(2, time.elapsedMilliseconds ~/ 400 + 1));
    await restart();
    expect(store.draftOf(anna, chat), last);
  });

  test('a draft without content is deleted, and its row stays', () async {
    await store.saveDraft(anna, chat, const Draft(''));
    expect(await rows(), isEmpty, reason: 'there was never one');
    await store.saveDraft(anna, chat, const Draft('secret', threadId: 'root'));
    final before = (await rows()).single;
    now = now.add(const Duration(seconds: 1));
    await store.saveDraft(anna, chat, const Draft('', threadId: 'root'));
    final after = (await rows()).single;
    expect(after['id'], before['id']);
    expect(after['is_deleted'], 1);
    expect(after['value'], isNull);
    expect(after['version'], 2);
    expect(after['changed_at'], now.millisecondsSinceEpoch);
    await restart();
    expect(store.draftOf(anna, chat), isNull);
    expect(store.shared[place]!.record.isDeleted, isTrue);
    await store.saveDraft(anna, chat, const Draft('again'));
    expect((await rows()).single['id'], before['id']);
  });

  test('nothing crosses between two accounts', () async {
    await store.saveDraft(anna, chat, const Draft('of Anna'));
    await store.saveDraft(ben, chat, const Draft('of Ben'));
    await store.saveDraft(ben, 'other', const Draft('also of Ben'));
    await restart();
    expect(store.draftsOf(anna), {chat: const Draft('of Anna')});
    expect(store.draftOf(ben, chat), const Draft('of Ben'));
    expect(store.draftOf(anna, 'other'), isNull);
    expect(await rows(), hasLength(3));
  });

  test(
    'keeps all that merging needs, and what a newer app has added',
    () async {
      final row = const LocalRecord(
        SharedRecord(
          chat,
          Stamp(2000, 'MAC'),
          {
            'text': 'words',
            'editOf': 'x',
            'behind': {'text': 'half', 'style': 'large'},
            'mood': 7,
          },
          seen: {'PHONE': 1000},
          unknown: {'later': true},
        ),
        shared: Stamp(1500, 'MAC'),
        others: [
          SharedRecord(chat, Stamp(1200, 'PHONE'), {'text': 'other'}),
        ],
        known: {'TABLET': 900},
      );
      await store.shared.put(place, row);
      await restart();
      LocalRecord read() => store.shared[place]!;
      expect(read().record.toJson(), row.record.toJson());
      expect(read().shared, row.shared);
      expect(read().others.single.toJson(), row.others.single.toJson());
      expect(read().known, row.known);
      // Typing here changes only what this version knows.
      final next = store.draftOf(anna, chat)!.withText('more words');
      await store.saveDraft(anna, chat, next);
      await restart();
      expect(store.draftOf(anna, chat), next);
      expect(read().record.value!['mood'], 7);
      expect(read().record.value!['behind'], containsPair('style', 'large'));
      expect(read().record.unknown, {'later': true});
      expect(read().record.stamp.device, 'PHONE');
      expect(read().record.seen, {'MAC': 2000, 'TABLET': 900});
      expect(read().others, hasLength(1));
    },
  );

  test('a write that fails is made up for by the next one', () async {
    await db.execute('ALTER TABLE shared RENAME TO away');
    await expectLater(
      store.saveDraft(anna, chat, const Draft('first')),
      throwsA(anything),
    );
    expect(store.draftOf(anna, chat), const Draft('first'));
    await db.execute('ALTER TABLE away RENAME TO shared');
    await store.saveDraft(anna, 'other', const Draft('second'));
    expect(await rows(), hasLength(2));
    // Also one that changes nothing.
    await db.execute('ALTER TABLE shared RENAME TO away');
    const third = Draft('third');
    await expectLater(store.saveDraft(anna, chat, third), throwsA(anything));
    await db.execute('ALTER TABLE away RENAME TO shared');
    await store.saveDraft(anna, chat, third);
    await restart();
    expect(store.draftOf(anna, chat), third);
  });

  test('leaving a chat deletes every version and tells about it', () async {
    await store.shared.put(
      place,
      const LocalRecord(
        SharedRecord(chat, Stamp(2000, 'MAC'), {'text': 'a marker'}),
        others: [
          SharedRecord(chat, Stamp(1000, 'TV'), {'text': 'a marker too'}),
        ],
      ),
    );
    final told = <SharedPlace>[];
    final watch = store.shared.changes.listen(told.add);
    await store.removeChat(chat);
    await store.removeChat(chat);
    await pumpEventQueue();
    await watch.cancel();
    expect(told, [place]);
    expect('${await rows()}', isNot(contains('a marker')));
    final row = store.shared[place]!;
    expect(row.others, isEmpty);
    // No other device offers them because of this one.
    expect(row.record.seen, {'MAC': 2000, 'TV': 1000});
  });

  test('nothing is taken after closing', () async {
    await store.close();
    expect(
      () => store.saveDraft(anna, chat, const Draft('late')),
      failsWith(AccountFailure.wrongState),
    );
  });

  test('what must not wait is written without the pause', () async {
    await store.saveDraft(anna, chat, const Draft('sent'));
    final time = Stopwatch()..start();
    await store.saveDraft(anna, chat, null, isUrgent: true);
    expect(time.elapsedMilliseconds, lessThan(300));
    expect((await rows()).single['is_deleted'], 1);
    // Also what was changed before it and still waits.
    store.saveDraft(anna, chat, const Draft('again')).ignore();
    await store.saveDraft(anna, chat, const Draft('again'), isUrgent: true);
    expect('${await rows()}', contains('again'));
  });

  test(
    'what comes while closing is written, and nobody waits for ever',
    () async {
      store.saveDraft(anna, chat, const Draft('first')).ignore();
      final written = <Future<void>>[];
      // The first write has taken its records already.
      final writing = store.shared.flush(
        within: (_) async {
          written.add(store.saveDraft(anna, chat, const Draft('second')));
        },
      );
      final closing = store.close();
      await writing;
      // Between the first write of the closing and its end.
      written.add(store.saveDraft(anna, 'other', const Draft('third')));
      await closing;
      await Future.wait(written).timeout(const Duration(seconds: 5));
      await db.close();
      await open();
      expect(store.draftsOf(anna), {
        chat: const Draft('second'),
        'other': const Draft('third'),
      });
    },
  );

  test('whoever waits hears of it if closing fails', () async {
    await db.execute('ALTER TABLE shared RENAME TO away');
    store.saveDraft(anna, chat, const Draft('first')).ignore();
    final writing = store.shared.flush();
    final closing = expectLater(
      store.close(),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(writing, throwsA(isA<DatabaseException>()));
    // While the closing tries again.
    final late = store.saveDraft(anna, chat, const Draft('second'));
    await expectLater(
      late.timeout(const Duration(seconds: 5)),
      failsWith(AccountFailure.wrongState),
    );
    await closing;
  });

  group('a row that cannot be read', () {
    const other = '!b:example.test';
    setUp(() async {
      await store.saveDraft(anna, chat, const Draft('damaged'));
      await store.saveDraft(anna, other, const Draft('whole'));
    });

    Future<void> damage(String column, Object? value) => db.update(
      'shared',
      {column: value},
      where: 'key = ?',
      whereArgs: [chat],
    );
    Future<Map<String, Object?>> damaged() async =>
        (await db.query('shared', where: 'key = ?', whereArgs: [chat])).single;

    for (final (column, value) in [
      ('value', '{broken'),
      ('value', '[]'),
      ('value', null),
      ('value', 7),
      ('changed_at', 'yesterday'),
      ('is_deleted', 'no'),
      ('kind', 'later'),
    ]) {
      test('keeps nothing else away: $column $value', () async {
        await damage(column, value);
        final before = await damaged();
        await restart();
        expect(store.draftsOf(anna), {other: const Draft('whole')});
        // An empty field changes nothing.
        await store.saveDraft(anna, chat, null);
        await store.saveDraft(anna, other, const Draft('changed'));
        await restart();
        expect(await damaged(), before);
        expect(store.draftsOf(anna), {other: const Draft('changed')});
      });
    }

    for (final (column, value) in [
      ('seen', '{broken'),
      ('seen', '{"MAC":"late"}'),
      ('unknown', '[]'),
      ('others', '[{}]'),
      ('others', '{}'),
      ('known', '7'),
      ('known', '{"MAC":null}'),
      ('shared_at', 'yesterday'),
      ('shared_by', 7),
    ]) {
      test('still shows its text: $column $value', () async {
        await damage(column, value);
        await restart();
        expect(store.draftOf(anna, chat), const Draft('damaged'));
        await store.saveDraft(anna, chat, const Draft('changed'));
        await restart();
        expect(store.draftOf(anna, chat), const Draft('changed'));
      });
    }

    test('gives way to a new text, and goes with the chat', () async {
      await damage('value', '{"text":"a marker');
      await restart();
      await store.saveDraft(anna, chat, const Draft('new'));
      await restart();
      expect(store.draftOf(anna, chat), const Draft('new'));
      await damage('value', '{"text":"a marker');
      await restart();
      await store.removeChat(chat);
      expect('${await rows()}', isNot(contains('a marker')));
      await restart();
      expect(store.shared[place]!.record.isDeleted, isTrue);
    });

    test('loses only the other versions that are damaged', () async {
      const one = SharedRecord(chat, Stamp(5, 'MAC'), {'text': 'x'});
      await damage(
        'others',
        jsonEncode([7, one.toJson(), <String, Object?>{}]),
      );
      await restart();
      expect(store.shared[place]!.others.single.toJson(), one.toJson());
    });
  });

  group('drafts of an earlier version', () {
    const former = Draft('new', editOf: 'x', behind: Draft('half'));

    test('are taken over once', () async {
      await store.moveDrafts(anna, {chat: former, 'empty': const Draft('')});
      expect(store.draftsOf(anna), {chat: former});
      await store.saveDraft(anna, chat, const Draft('newer'));
      await store.saveDraft(anna, 'other', const Draft('kept'));
      // Stopped before the other file was cleared: also in the same run.
      for (var i = 0; i < 2; i++) {
        await store.moveDrafts(anna, {chat: former, 'gone': former});
        expect(store.draftsOf(anna), {
          chat: const Draft('newer'),
          'other': const Draft('kept'),
        });
        await restart();
      }
    });

    test('take the place of one that is here, which is not lost', () async {
      await store.saveDraft(anna, chat, const Draft('from the table'));
      await store.saveDraft(anna, 'same', former);
      await store.saveDraft(anna, 'gone', former);
      await store.saveDraft(anna, 'gone', null);
      await store.moveDrafts(anna, {
        chat: former,
        'same': former,
        'gone': former,
      });
      await restart();
      expect(store.draftsOf(anna), {
        chat: former,
        'same': former,
        'gone': former,
      });
      Iterable<Object?> others(String key) => store.shared
          .of(anna, SharedKind.drafts)[key]!
          .others
          .map((o) => o.value!['text']);
      expect(others(chat), ['from the table']);
      expect(others('same'), isEmpty);
      expect(others('gone'), isEmpty);
    });

    test('are tried again after a failure', () async {
      await db.execute('ALTER TABLE moved RENAME TO away');
      await expectLater(
        store.moveDrafts(anna, {chat: former}),
        throwsA(anything),
      );
      expect(await rows(), isEmpty, reason: 'both or nothing');
      await db.execute('ALTER TABLE away RENAME TO moved');
      await store.moveDrafts(anna, {chat: former});
      await restart();
      expect(store.draftsOf(anna), {chat: former});
      expect((await rows()).single['version'], 1);
      expect(await db.query('moved'), hasLength(1));
    });
  });
}
