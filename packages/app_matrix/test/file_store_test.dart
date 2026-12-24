// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/file_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/matchers.dart';
import 'support/storage.dart';

const mega = 1024 * 1024;

FileKey key(String message, {String chat = '!a', bool preview = false}) => (
  chatId: chat,
  messageId: message,
  part: preview ? AttachmentPart.preview : AttachmentPart.full,
);

Uint8List bytes(int size, [int seed = 0]) =>
    Uint8List.fromList(List.generate(size, (i) => (i * 7 + seed) % 251));

/// In pieces that fit nowhere.
Stream<List<int>> inPieces(Uint8List all, [int size = 100003]) async* {
  for (var i = 0; i < all.length; i += size) {
    yield Uint8List.sublistView(
      all,
      i,
      i + size < all.length ? i + size : all.length,
    );
  }
}

void main() {
  late Storage storage;
  late Database db;

  setUpAll(loadLibrary);
  setUp(() async {
    storage = await Storage.temporary();
    db = await storage.open('matrix_files');
  });
  tearDown(() async {
    await db.close();
    storage.delete();
  });

  Future<FileStore> open({int budget = 1000 * mega, String as = 'a'}) async =>
      (await FileStore.open(db, budget: budget))..accountOf = () => as;

  Future<int> count(String table) async =>
      (await db.rawQuery('SELECT count(*) FROM $table')).single.values.single!
          as int;

  Future<void> usedAt(FileStore store, String message, int time) => db.update(
    'files',
    {'used_at': time},
    where: 'message_id = ?',
    whereArgs: [message],
  );

  test('a file comes back whole and in any range', () async {
    final store = await open();
    final all = bytes(2 * mega + 12345);
    await store.add(key('1'), inPieces(all));
    final file = (await store.find(key('1')))!;
    expect(file.size, all.length);
    expect(await store.read(file, 0, all.length), all);
    for (final (start, length) in [
      (0, 1),
      (mega - 5, 10),
      (mega, mega),
      (mega - 1, mega + 2),
      (all.length - 3, 100),
      (all.length, 10),
      (all.length + 10, 10),
      (5, 0),
    ]) {
      final from = start.clamp(0, all.length);
      expect(
        await store.read(file, start, length),
        all.sublist(from, (from + length).clamp(0, all.length)),
        reason: '$length from $start',
      );
    }
  });

  test('an empty file is a file', () async {
    final store = await open();
    final file = await store.add(key('1'), const Stream.empty());
    expect(file.size, 0);
    expect(await store.read(file, 0, 10), isEmpty);
  });

  test('a file that breaks off is not found and leaves nothing', () async {
    final store = await open();
    final source = StreamController<List<int>>();
    final adding = store.add(key('1'), source.stream);
    source.add(bytes(3 * mega));
    while (await count('pieces') < 3) {}
    expect(await store.find(key('1')), isNull);
    source.addError(StateError('invented'));
    await expectLater(adding, throwsStateError);
    unawaited(source.close());
    await store.cleaned;
    expect(await count('pieces'), 0);
    expect(await count('unfinished'), 0);
  });

  test('what a killed program leaves goes with the next start', () async {
    final store = await open();
    final source = StreamController<List<int>>();
    final adding = store.add(key('1'), source.stream);
    source.add(bytes(3 * mega));
    while (await count('pieces') < 3) {}
    final copy = storage.snapshot();
    addTearDown(copy.delete);
    await copy.inspect('matrix_files', (db) async {
      final again = await FileStore.open(db);
      await again.cleaned;
      expect((await db.query('pieces')), isEmpty);
      await again.close();
    });
    source.addError(StateError('invented'));
    await expectLater(adding, throwsStateError);
    unawaited(source.close());
  });

  test('a file deleted while it is written is not stored', () async {
    final store = await open();
    for (final remove in [
      () => store.removeMessage('!a', '1'),
      () => store.removeChat('!a'),
      () => store.clear(),
    ]) {
      final source = StreamController<List<int>>();
      final adding = store.add(key('1'), source.stream);
      final failed = expectLater(adding, failsBecause(RefusalReason.notFound));
      source.add(bytes(2 * mega));
      while (await count('pieces') < 2) {}
      await remove();
      await store.cleaned;
      // The source goes on, as one that has to be fetched first.
      source.add(bytes(5 * mega));
      await source.close();
      await failed;
      await store.cleaned;
      expect(await store.find(key('1')), isNull);
      expect(await count('pieces'), 0);
      expect(await count('unfinished'), 0);
    }
  });

  test(
    'a file deleted in the moment its storing begins is not stored',
    () async {
      final store = await open();
      for (final remove in [
        () => store.removeMessage('!a', '1'),
        () => store.removeChat('!a'),
        () => store.clear(),
      ]) {
        final adding = store.add(key('1'), inPieces(bytes(100)));
        final failed = expectLater(
          adding,
          failsBecause(RefusalReason.notFound),
        );
        await remove();
        await failed;
        expect(await store.find(key('1')), isNull);
      }
    },
  );

  test('more than the largest file is refused while it is read', () async {
    final store = await open();
    var given = 0;
    Stream<List<int>> endless() async* {
      final piece = Uint8List(16 * mega);
      while (true) {
        given += piece.length;
        yield piece;
      }
    }

    await expectLater(
      store.add(key('1'), endless()),
      failsBecause(RefusalReason.tooLong),
    );
    expect(given, lessThan(ChatAttachments.largest + 17 * mega));
    await store.cleaned;
    expect(await count('pieces'), 0);
  });

  test('the oldest files go first, own unsent ones never', () async {
    final store = await open(budget: 3 * mega);
    await store.add(key('unsent'), inPieces(bytes(mega)), isUnsent: true);
    await usedAt(store, 'unsent', 1);
    for (final (i, name) in ['old', 'older', 'oldest'].indexed) {
      await store.add(key(name), inPieces(bytes(mega ~/ 2)));
      await usedAt(store, name, 100 - i);
    }
    await store.add(key('new'), inPieces(bytes(mega)));
    await store.cleaned;
    expect(await store.find(key('oldest')), isNull);
    for (final name in ['unsent', 'older', 'old', 'new']) {
      expect(await store.find(key(name)), isNotNull, reason: name);
    }
    // Looking at one saves it.
    await store.markUsed((await store.find(key('older')))!);
    await store.add(key('newer'), inPieces(bytes(mega ~/ 2)));
    await store.cleaned;
    expect(await store.find(key('old')), isNull);
    expect(await store.find(key('older')), isNotNull);
  });

  test('unsent files alone may be more than the budget', () async {
    final store = await open(budget: mega);
    for (final name in ['1', '2']) {
      await store.add(key(name), inPieces(bytes(mega)), isUnsent: true);
    }
    await store.cleaned;
    expect(await count('files'), 2);
    await store.markSent('!a', '1', r'$1');
    expect(await store.find(key('1')), isNull);
    expect(await store.unsent(), [(chatId: '!a', messageId: '2')]);
    await store.add(key('3'), inPieces(bytes(10)));
    await store.cleaned;
    expect(await store.find(key(r'$1')), isNull);
    expect(await store.find(key('2')), isNotNull);
  });

  test('deleting gives the space back', () async {
    final store = await open();
    await store.add(key('1'), inPieces(bytes(9 * mega)));
    await store.add(key('1', preview: true), inPieces(bytes(10)));
    await store.add(key('2'), inPieces(bytes(10)));
    final file = (await store.find(key('1')))!;
    Future<int> pages() async =>
        (await db.rawQuery('PRAGMA page_count')).single.values.single! as int;
    final before = await pages();
    await store.removeMessage('!a', '1');
    expect(await store.read(file, 0, 10), isNull);
    await store.cleaned;
    expect(await count('pieces'), 1);
    expect(await pages(), lessThan(before ~/ 10));
    expect(await store.find(key('2')), isNotNull);
  });

  test('leaving a chat takes its files and what is known of it', () async {
    final store = await open();
    await store.add(key('1'), inPieces(bytes(10)));
    await store.add(key('1', chat: '!b'), inPieces(bytes(10)));
    await store.addWrittenChat('!a');
    await store.addWrittenChat('!b');
    await store.removeChat('!a');
    expect(await store.find(key('1')), isNull);
    expect(await store.isWrittenChat('!a'), isFalse);
    expect(await store.find(key('1', chat: '!b')), isNotNull);
    expect(await store.isWrittenChat('!b'), isTrue);
  });

  test('one account never sees or changes files of another', () async {
    var account = 'a';
    final store = (await open())..accountOf = () => account;
    await store.add(key('1'), inPieces(bytes(10)), isUnsent: true);
    await store.setSource(key('1'), 'source of a');
    await store.addWrittenChat('!a');
    account = 'b';
    expect(await store.find(key('1')), isNull);
    expect(await store.sourceOf(key('1')), isNull);
    expect(await store.unsent(), isEmpty);
    expect(await store.isWrittenChat('!a'), isFalse);
    await store.add(key('1'), inPieces(bytes(20)));
    await store.markSent('!a', '1', r'$1');
    await store.setSource(key('1'), 'source of b');
    await store.removeMessage('!a', '1');
    await store.removeChat('!a');
    account = 'a';
    expect((await store.find(key('1')))!.size, 10);
    expect(await store.sourceOf(key('1')), 'source of a');
    expect(await store.isWrittenChat('!a'), isTrue);
  });

  test('files of a newer version are not opened', () async {
    await db.execute('PRAGMA user_version = 2');
    await expectLater(
      FileStore.open(db),
      failsWith(AccountFailure.startFailed),
    );
    expect(await db.query('sqlite_master'), isEmpty);
  });

  test('a second start changes nothing', () async {
    final first = await open();
    await first.add(key('1'), inPieces(bytes(2 * mega)));
    await first.close();
    final second = await open();
    await second.cleaned;
    final file = (await second.find(key('1')))!;
    expect(await second.read(file, 0, file.size), bytes(2 * mega));
  });
}
