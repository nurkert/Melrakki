// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing.dart' show testKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const bob = '@bob:example.test';
const eve = '@eve:example.test';

/// The file of one index, as the vault gives it.
final class IndexFile {
  IndexFile(this.path, this.key);

  final String path;
  final SecureKey key;
  Database? db;
  int replaced = 0;

  Future<Database> open() async => db = await EncryptedDatabase.open(path, key);

  Future<Database> replace() async {
    replaced++;
    await db?.close();
    for (final end in ['', '-wal', '-shm']) {
      final file = File('$path$end');
      if (file.existsSync()) file.deleteSync();
    }
    return open();
  }

  Future<EncryptedSearchIndex> index() =>
      EncryptedSearchIndex.open(open, replace);

  /// Everything in all tables, also in those that FTS5 keeps for itself.
  Future<String> content() async {
    final text = StringBuffer();
    for (final table in await db!.query(
      'sqlite_master',
      where: "type = 'table'",
    )) {
      for (final row in await db!.query('"${table['name']}"')) {
        for (final value in row.values) {
          text.writeln(value is Uint8List ? latin1.decode(value) : value);
        }
      }
    }
    return '$text';
  }
}

void main() {
  late Directory directory;
  late SecureKey key;
  late IndexFile file;
  late EncryptedSearchIndex index;

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('index-');
    key = await testKey();
    file = IndexFile('${directory.path}/search', key);
    index = await file.index();
  });
  tearDown(() async {
    await file.db?.close();
    directory.deleteSync(recursive: true);
  });

  final start = DateTime.utc(2026, 3);
  SearchDocument document(
    String item,
    String text, {
    String place = 'a',
    String sender = bob,
    DateTime? time,
  }) => SearchDocument(
    place: place,
    item: item,
    senderId: sender,
    time: time ?? start.add(Duration(minutes: int.parse(item))),
    text: text,
  );

  Future<List<String>> find(
    String text, {
    String? place,
    String? sender,
    int? before,
    int limit = 100,
  }) async => [
    for (final match in await index.find(
      SearchQuery(text),
      place: place,
      senderId: sender,
      before: before,
      limit: limit,
    ))
      match.item,
  ];

  Matcher failsWith(SearchIndexFailure failure) => throwsA(
    isA<SearchIndexException>().having((e) => e.failure, 'failure', failure),
  );

  test('finds words, their beginnings and the insides of long ones', () async {
    await index.apply([
      document('1', 'Der Mietvertrag für die Lange Straße'),
      document('2', 'Müller sagt ok 👍🏽'),
      document('3', '東京タワーへ行く'),
    ], []);
    expect(await find('vertrag'), ['1']);
    expect(await find('strasse miet'), ['1']);
    expect(await find('"lange strasse"'), ['1']);
    expect(await find('"strasse lange"'), isEmpty);
    expect(await find('mueller'), ['2']);
    expect(await find('ok'), ['2']);
    expect(await find('👍'), ['2']);
    expect(await find('東京'), ['3']);
    expect(await find('京東'), isEmpty);
    expect(await find(''), isEmpty);
    expect(await find('ok', limit: 0), isEmpty);
  });

  test('newest first, page by page', () async {
    await index.apply([
      for (final i in [5, 1, 9, 3, 7]) document('$i', 'word $i'),
    ], []);
    expect(await find('word'), ['9', '7', '5', '3', '1']);
    final page = await index.find(SearchQuery('word'), limit: 2);
    expect([for (final match in page) match.item], ['9', '7']);
    expect(await find('word', before: page.last.position, limit: 2), [
      '5',
      '3',
    ]);
  });

  test('stay in order when the server names another time', () async {
    DateTime at(int milliseconds) =>
        start.add(Duration(milliseconds: milliseconds));
    // The clock of the server is 400 ms ahead of the one here. The first message
    // comes with its time, the others were written here a moment ago.
    await index.apply([document('1', 'word', time: at(400))], []);
    await index.apply([document('2', 'word', time: at(50))], []);
    await index.apply([document('3', 'word', time: at(90))], []);
    for (final last in ['2', '3']) {
      final sent = document(last, 'word', time: at(last == '2' ? 450 : 490));
      await index.apply([sent], []);
      expect((await find('word')).first, last);
    }
    expect(await find('word'), ['3', '2', '1']);
  });

  test('nothing moves that is written again as it was', () async {
    final documents = [
      for (var i = 0; i < 80; i++) document('$i', 'word', time: start),
    ];
    await index.apply(documents, []);
    Future<List<SearchMatch>> all() =>
        index.find(SearchQuery('word'), limit: 100);
    final before = await all();
    for (final document in documents.reversed) {
      await index.apply([document], []);
    }
    expect(await all(), before);
  });

  test('any number at the same moment, at any time', () async {
    final now = DateTime.now();
    await index.apply([
      document('1', 'word', time: now.add(const Duration(days: 9000))),
      document('2', 'word', time: DateTime.utc(1950)),
      document('3', 'word', time: now),
      document('4', 'word', time: now.add(const Duration(hours: 1))),
    ], []);
    expect(await find('word'), ['1', '4', '3', '2']);
    for (var i = 0; i < 5000; i += 100) {
      await index.apply([
        for (var j = i; j < i + 100; j++) document('$j', 'same', time: start),
      ], []);
    }
    final all = await find('same', limit: 6000);
    expect(all, hasLength(5000));
    expect(all.toSet(), hasLength(5000));
    // Also when the year is 1970 for all of them.
    await index.apply([
      for (var j = 0; j < 100; j++)
        document('$j', 'zero', place: 'z', time: DateTime.utc(1960)),
    ], []);
    expect(await find('zero'), hasLength(100));
  });

  test('in one chat, and from one person', () async {
    await index.apply([
      document('1', 'word one', place: 'a'),
      document('2', 'word two', place: 'b'),
      document('3', 'word three', place: 'b', sender: eve),
      // Nobody becomes another place by writing its number.
      document('4', 'c1 c2 s3 word', place: 'b'),
    ], []);
    expect(await find('word', place: 'a'), ['1']);
    expect(await find('word', place: 'b'), ['4', '3', '2']);
    expect(await find('word', place: 'b', sender: eve), ['3']);
    expect(await find('word', sender: bob), ['4', '2', '1']);
    expect(await find('word', place: 'unknown'), isEmpty);
    expect(await find('word', sender: 'unknown'), isEmpty);
    expect(await find('c1'), ['4']);
    expect(await find('two c1', place: 'a'), isEmpty);
  });

  test('without some people, however many', () async {
    await index.apply([
      document('1', 'word one or two', sender: bob),
      document('2', 'word two', sender: eve),
      document('3', 'word three', sender: 'other', place: 'b'),
      for (var i = 4; i < 1504; i++) document('$i', 'x', sender: 'person $i'),
    ], []);
    Future<List<String>> without(
      Set<String> people, {
      String text = 'word',
      String? place,
    }) async => [
      for (final match in await index.find(
        SearchQuery(text),
        place: place,
        withoutSenders: people,
        limit: 5,
      ))
        match.item,
    ];
    expect(await without({eve}), ['3', '1']);
    expect(await without({eve, 'other'}), ['1']);
    expect(await without({eve}, place: 'a'), ['1']);
    expect(await without({eve}, text: 'mueller'), isEmpty);
    expect(await without({'unknown " OR'}), ['3', '2', '1']);
    expect(await without({eve, for (var i = 4; i < 1504; i++) 'person $i'}), [
      '3',
      '1',
    ]);
  });

  test('replaces and removes, all or nothing', () async {
    await index.apply([document('1', 'before'), document('2', 'stays')], []);
    final [match] = await index.find(SearchQuery('before'), limit: 1);
    await index.apply(
      [document('1', 'after')],
      [
        (place: 'a', item: '2'),
        (place: 'a', item: 'unknown'),
        (place: 'unknown', item: '1'),
      ],
    );
    expect(await find('before'), isEmpty);
    expect(await find('stays'), isEmpty);
    expect((await index.find(SearchQuery('after'), limit: 1)), [match]);
    await index.apply([document('1', 'after', time: DateTime.utc(2027))], []);
    expect(
      (await index.find(SearchQuery('after'), limit: 1)).single.position,
      greaterThan(match.position),
    );
    await index.apply([], [(place: 'a', item: '1')]);
    expect(await find('after'), isEmpty);
    await index.apply([], []);
  });

  test('removes a chat in steps', () async {
    await index.apply([
      for (var i = 0; i < 50; i++) document('$i', 'word'),
      document('99', 'word', place: 'b'),
    ], []);
    var steps = 0;
    while (await index.removeSome('a')) {
      steps++;
    }
    expect(steps, 2);
    expect(await find('word'), ['99']);
    expect(await index.removeSome('unknown'), isFalse);
  });

  test('a deleted or replaced word is in no table', () async {
    await index.apply([
      for (var i = 0; i < 300; i++) document('$i', 'filler$i text'),
      document('1000', 'xq7marker and yq8marker'),
      document('1001', 'zq9marker'),
    ], []);
    final before = await file.content();
    // Words that begin alike are stored shortened.
    for (final word in ['q7marker', 'q8marker', 'q9marker']) {
      expect(before, contains(word));
    }
    await index.apply(
      [document('1000', 'something else')],
      [(place: 'a', item: '1001')],
    );
    final after = await file.content();
    for (final word in ['q7marker', 'q8marker', 'q9marker']) {
      expect(after, isNot(contains(word)));
    }
  });

  test(
    'many go at once, with every word and name that is not needed',
    () async {
      await index.apply([
        for (var i = 0; i < 300; i++) document('$i', 'marmot $i'),
        document('300', 'badger'),
        document('5', 'marmot of the other', place: 'b', sender: eve),
      ], []);
      final before = await file.content();
      expect(before, contains('marmot'));
      expect(before, contains(eve));

      await index.tidy([
        for (var i = 0; i < 300; i++) (place: 'a', item: '$i'),
        (place: 'a', item: 'unknown'),
        (place: 'unknown', item: '300'),
      ], (_) => false);
      // The same item in another chat stays, with the names that belong to it.
      expect(await find('marmot'), ['5']);
      expect(await find('badger'), ['300']);
      expect(await file.content(), allOf(contains(bob), contains(eve)));

      await index.tidy([(place: 'b', item: '5')], (name) => name == bob);
      final after = await file.content();
      expect(after, isNot(contains('marmot')));
      expect(after, isNot(contains(eve)));
      expect(after, allOf(contains('badger'), contains(bob)));
      expect(await find('badger', place: 'a', sender: bob), ['300']);
    },
  );

  test('odd texts and queries break nothing', () async {
    final texts = [
      '" OR words : "x',
      'NEAR(a b) * ^ {parts} : -secret',
      "'); DROP TABLE words; --",
      'a\u0000b \uD83D \uDE00\u202E',
      '\uE000\uE001',
      'x' * 65000,
      '${'x' * 63} ' * 1000,
      'a${'\u0301' * 60000}',
      '   ',
    ];
    await index.apply([
      for (final (i, text) in texts.indexed) document('$i', text),
    ], []);
    for (final text in texts) {
      final found = await index.find(SearchQuery(text), limit: 100);
      for (final match in found) {
        expect(SearchQuery(text).matches(texts[int.parse(match.item)]), isTrue);
      }
    }
    expect(await find('drop table'), ['2']);
    expect(await find("' OR 1=1"), isEmpty);
    expect(await find('*'), isEmpty);
  });

  test('what it finds is what the check in Dart accepts', () async {
    const words = [
      'Müller', 'Mueller', 'Straße', 'Mietvertrag', 'ein', 'Verein', '東京', //
      'タワー', '👍', '🇩🇪', 'ok', 'Abenteuer', 'Übung', 'uebung', 'Ångström',
    ];
    final texts = [
      for (var i = 0; i < 200; i++)
        [
          for (var j = 0; j < 1 + i % 4; j++)
            words[(i * 7 + j * (3 + i ~/ 15)) % words.length],
        ].join(i.isEven ? ' ' : ', '),
    ];
    await index.apply([
      for (final (i, text) in texts.indexed) document('$i', text),
    ], []);
    for (final query in [
      ...words,
      for (final word in words) '"$word"',
      for (final word in words) word.substring(0, word.length ~/ 2 * 2),
      'miet müll',
      '"ein verein"',
      '東',
    ]) {
      expect(await find(query, limit: 1000), [
        for (var i = texts.length - 1; i >= 0; i--)
          if (SearchQuery(query).matches(texts[i])) '$i',
      ], reason: query);
    }
  });

  test('two accounts do not see each other', () async {
    final other = IndexFile('${directory.path}/other', key);
    final second = await other.index();
    await index.apply([document('1', 'mine')], []);
    await second.apply([document('1', 'yours')], []);
    expect(await find('yours'), isEmpty);
    expect(await second.find(SearchQuery('mine'), limit: 9), isEmpty);
    expect(second.id, isNot(index.id));
    await second.close();
  });

  test('stays over a restart, unless its rules are others', () async {
    await index.apply([document('1', 'word')], []);
    final id = index.id;
    await index.close();
    index = await file.index();
    expect((index.id, file.replaced), (id, 1));
    expect(await find('word'), ['1']);
    // Known chats are read again.
    await index.apply([document('2', 'word')], []);
    expect(await find('word', place: 'a'), ['2', '1']);

    for (final rules in ['0', '99']) {
      final before = index.id;
      await file.db!.update('meta', {'value': rules}, where: "name = 'rules'");
      await index.close();
      index = await file.index();
      expect(index.id, isNot(before));
      expect(await find('word'), isEmpty);
    }
    final before = index.id;
    await file.db!.execute('DROP TABLE items');
    await index.close();
    index = await file.index();
    expect(index.id, isNot(before));
  });

  test('clearing leaves nothing of it', () async {
    await index.apply([document('1', 'xq7marker')], []);
    final id = index.id;
    await index.clear();
    expect(index.id, isNot(id));
    expect(await file.content(), isNot(contains('q7marker')));
    await index.apply([document('1', 'again')], []);
    expect(await find('again'), ['1']);
  });

  test('a damaged file is replaced, a damaged table is told', () async {
    await index.close();
    File(file.path).writeAsBytesSync(Uint8List(8192)..fillRange(0, 8192, 7));
    index = await file.index();
    expect(file.replaced, 2);

    await index.apply([
      for (var i = 0; i < 500; i++) document('$i', 'word$i some text'),
    ], []);
    await file.db!.execute(
      "UPDATE texts_data SET block = x'0000001A07' WHERE id > 10",
    );
    await expectLater(find('word1'), failsWith(SearchIndexFailure.damaged));
    await index.clear();
    expect(await find('word1'), isEmpty);
    await index.apply([document('1', 'word')], []);
    expect(await find('word'), ['1']);
  });

  test('pages that are damaged later are told as well', () async {
    await index.apply([
      for (var i = 0; i < 2000; i++) document('$i', 'word$i some text'),
    ], []);
    await index.close();
    final bytes = File(file.path).readAsBytesSync();
    bytes.fillRange(3 * 4096, bytes.length, 0);
    File(file.path).writeAsBytesSync(bytes);
    try {
      index = await file.index();
      await find('word1 some');
    } on SearchIndexException catch (e) {
      expect(e.failure, SearchIndexFailure.damaged);
      await index.clear();
    }
    await index.apply([document('1', 'again')], []);
    expect(await find('again'), ['1']);
  });

  test('says when it is closed or cannot be replaced', () async {
    await index.close();
    await expectLater(find('word'), failsWith(SearchIndexFailure.closed));
    await expectLater(
      index.apply([document('1', 'word')], []),
      failsWith(SearchIndexFailure.closed),
    );
    await expectLater(
      EncryptedSearchIndex.open(
        () => throw StateError('the vault is locked'),
        file.replace,
      ),
      failsWith(SearchIndexFailure.closed),
    );
    await expectLater(
      EncryptedSearchIndex.open(
        () => throw const DatabaseNotOpened(DatabaseFailure.notEncrypted),
        file.replace,
      ),
      failsWith(SearchIndexFailure.failed),
    );
    await expectLater(
      EncryptedSearchIndex.open(
        () => throw const DatabaseNotOpened(DatabaseFailure.rejected),
        () => throw const FileSystemException('refused'),
      ),
      failsWith(SearchIndexFailure.failed),
    );
  });

  test('a failure prints and names no words', () async {
    final printed = <String>[];
    Object? error;
    await runZoned(
      () async {
        await file.db!.execute('DROP TABLE items');
        try {
          await index.apply([document('1', 'secret words')], []);
        } catch (e) {
          error = e;
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(printed, isEmpty);
    expect('$error', 'SearchIndexException(failed)');
  });
}
