// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 9))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/search_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../test/support/fake_server.dart';
import '../test/support/storage.dart';

/// Measures the search with 100,000 invented messages. Not a part of the
/// checks, because times mean nothing while something else is running:
///
///     flutter test --no-pub benchmark/search_test.dart
///
/// Tests run as JIT code, which is slower than the app and compiles while it
/// is measured. Whether a frame is late only a profile build can say.
const _count = 100000;
const _chats = 200;

const _syllables = [
  'ver', 'trag', 'miet', 'haus', 'ge', 'be', 'ein', 'aus', 'schlag', 'stel', //
  'lung', 'rech', 'nung', 'tag', 'zeit', 'ab', 'an', 'lie', 'fer', 'ung',
  'kran', 'ken', 'schein', 'wa', 'gen', 'bahn', 'hof', 'stra', 'ße', 'mül',
  'ler', 'grü', 'ßen', 'kön', 'nen', 'mor', 'a', 'bend', 'wo', 'chen', 'en',
  'früh', 'stück', 'kaf', 'fee', 'kü', 'che', 'tür', 'schlüs', 'sel', 'fahr',
];

/// Invented words. A few are in most texts, most are rare.
final class _Texts {
  _Texts() {
    final set = <String>{};
    while (set.length < 60000) {
      final length = 1 + _random.nextInt(set.length < 1500 ? 2 : 4);
      set.add(
        [
          for (var i = 0; i < length; i++)
            _syllables[_random.nextInt(_syllables.length)],
        ].join(),
      );
    }
    words = [...set];
  }

  final _random = Random(1);
  late final List<String> words;

  String next() => [
    for (
      var i = 1 + (_random.nextDouble() * _random.nextDouble() * 40).floor();
      i > 0;
      i--
    )
      words[pow(words.length, _random.nextDouble()).floor() - 1],
  ].join(' ');
}

double _ms(Stopwatch watch) => watch.elapsedMicroseconds / 1000;

double _part(List<double> sorted, double part) =>
    sorted[(sorted.length * part).floor()];

/// Prints [times] and returns what 99 % stay below.
double _report(String name, List<double> times) {
  final sorted = [...times]..sort();
  String ms(double time) => time.toStringAsFixed(1);
  // The result of the benchmark.
  // ignore: avoid_print
  print(
    '$name: median ${ms(_part(sorted, .5))}, 99 % ${ms(_part(sorted, .99))}, '
    'worst ${ms(sorted.last)} ms (${sorted.length})',
  );
  return _part(sorted, .99);
}

void main() {
  final texts = _Texts();
  final random = Random(2);

  test('very long messages', () async {
    await loadLibrary();
    final storage = await Storage.temporary();
    final server = FakeServer();
    final account = await storage.openAccount(httpClient: server);
    addTearDown(() async {
      await account.close();
      storage.delete();
    });
    await account.signInTo(server);
    // Just below what a server takes.
    final long = 'some long words ' * 3500;
    await account.receiveChat(server, [
      for (var i = 0; i < 100; i++) text('$long needle $i'),
    ]);
    await storage.isIndexed(account);
    for (final (name, search) in [
      ('find', () => account.search.find(SearchQuery('needle'))),
      ('findIn', () => account.search.findIn(roomId, SearchQuery('needle'))),
    ]) {
      final whole = <double>[];
      final late = <double>[];
      for (var i = 0; i < 5; i++) {
        var isRunning = true;
        final holding = () async {
          final watch = Stopwatch()..start();
          while (isRunning) {
            watch.reset();
            await Future<void>.delayed(const Duration(milliseconds: 2));
            late.add(max(0, _ms(watch) - 2));
          }
        }();
        final watch = Stopwatch()..start();
        final Object found = await search();
        whole.add(_ms(watch));
        isRunning = false;
        await holding;
        expect(switch (found) {
          SearchPage(:final hits) => hits.length,
          (messageIds: final List<String> ids, hasMore: _) => ids.length,
          _ => 0,
        }, greaterThan(29));
      }
      _report('$name in very long messages', whole);
      _report('  the isolate was held', late);
    }
  });

  /// The first chat has 10,000 messages in one piece.
  String chatOf(int i) => i % 10 == 0
      ? '!chat0:example.test'
      : '!chat${1 + (pow(Random(i).nextDouble(), 3) * (_chats - 1)).floor()}'
            ':example.test';
  String idOf(int i) => '\$event$i-abcdefghijklmnopqrstuvwxyz0123456789';
  final now = DateTime.now().millisecondsSinceEpoch;
  final cipher = 'abcdefghij' * 70;
  Map<String, Object?> row(int i) => {
    'k': rowKey(chatOf(i), idOf(i)),
    'v': jsonEncode({
      'type': 'm.room.message',
      'content': {
        'msgtype': 'm.text',
        'body': texts.next(),
        'm.mentions': <String, Object?>{},
      },
      'event_id': idOf(i),
      'room_id': chatOf(i),
      'sender': '@user${i % 7}:example.test',
      'origin_server_ts': now - (_count - i) * 130000,
      'status': 1,
      'unsigned': <String, Object?>{},
      'original_source': {
        'type': 'm.room.encrypted',
        'content': {
          'algorithm': 'm.megolm.v1.aes-sha2',
          'ciphertext': cipher,
          'session_id': 'session${i ~/ 100}',
          'sender_key': 'abcdefghijklmnopqrstuvwxyzabcdefghijklmnopq',
        },
        'event_id': idOf(i),
        'room_id': chatOf(i),
        'sender': '@user${i % 7}:example.test',
        'origin_server_ts': now - (_count - i) * 130000,
      },
    }),
  };

  test('search', () async {
    await loadLibrary();
    final storage = await Storage.temporary();
    final server = FakeServer();
    MatrixAccount? account;
    addTearDown(() async {
      await account?.close();
      storage.delete();
    });

    account = await storage.openAccount(httpClient: server);
    await account.signInTo(server);
    server.push({
      'rooms': {
        'join': {
          for (var i = 0; i < _chats; i++)
            '!chat$i:example.test': {
              'state': {
                'events': [
                  event('m.room.create', {}, stateKey: ''),
                  for (var j = 0; j < 7; j++)
                    member('@user$j:example.test', name: 'Person $j'),
                ],
              },
              'timeline': {
                'events': <Object?>[],
                'limited': true,
                'prev_batch': 'before',
              },
            },
        },
      },
    });
    await until(
      account.chatUpdates,
      () => account!.chats,
      (chats) => chats.length == _chats,
    );
    await account.close();

    Future<List<double>> store(Database db, int from) async {
      final times = <double>[];
      for (var i = 0; i < 200; i++) {
        final batch = db.batch();
        for (var j = 0; j < 10; j++) {
          batch.insert(
            'box_events',
            row(from + i * 10 + j),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        final watch = Stopwatch()..start();
        await batch.commit(noResult: true);
        times.add(_ms(watch));
      }
      return times;
    }

    await storage.inspect('matrix', (db) async {
      await SearchNotes.remove(db);
      for (var i = 0; i < _count; i += 1000) {
        final batch = db.batch();
        for (var j = i; j < i + 1000; j++) {
          batch.insert('box_events', row(j));
        }
        await batch.commit(noResult: true);
      }
      await db.insert('box_timeline_fragments', {
        'k': rowKey('!chat0:example.test', ''),
        'v': jsonEncode([for (var i = _count - 10; i >= 0; i -= 10) idOf(i)]),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      final without = await store(db, _count - 2000);
      await SearchNotes(db).install();
      final with_ = await store(db, _count - 2000);
      _report('storing 10 events without notes', without);
      _report('storing 10 events with notes', with_);
      await SearchNotes.remove(db);
    });

    account = await storage.openAccount(httpClient: server);
    final late = <double>[];
    var isBuilding = true;
    // A timer that comes late says how long the isolate was held.
    final listening = () async {
      final watch = Stopwatch()..start();
      while (isBuilding) {
        watch.reset();
        await Future<void>.delayed(const Duration(milliseconds: 2));
        late.add(max(0, _ms(watch) - 2));
      }
    }();
    var hits = 0;
    Future<double> search(int commonness) async {
      final word = texts.words[random.nextInt(commonness)];
      final watch = Stopwatch()..start();
      final query = SearchQuery(word.substring(0, min(word.length, 6)));
      hits += (await account!.search.find(query)).hits.length;
      return _ms(watch);
    }

    final watch = Stopwatch()..start();
    final during = <double>[];
    while (account.search.status.readiness == SearchReadiness.preparing) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      during.add(await search(3000));
    }
    expect(account.search.status.readiness, SearchReadiness.ready);
    // ignore: avoid_print
    print('building: ${(_ms(watch) / 1000).toStringAsFixed(1)} s');
    isBuilding = false;
    await listening;
    _report('the isolate was held while building', late);
    final whileBuilding = _report('search while building', during);
    final afterwards = _report('search afterwards', [
      for (var i = 0; i < 300; i++) await search(i < 150 ? 50 : 40000),
    ]);
    expect(hits, greaterThan(1000), reason: 'something was measured');
    _report('all hits in one chat', [
      for (var i = 0; i < 20; i++)
        await () async {
          final watch = Stopwatch()..start();
          final found = await account!.search.findIn(
            '!chat0:example.test',
            SearchQuery(texts.words[i]),
          );
          expect(found.messageIds, isNotEmpty);
          return _ms(watch);
        }(),
    ]);

    final jumps = <double>[];
    for (final far in [1000, 1000, 1000, 9990]) {
      final timeline = await account.openTimeline('!chat0:example.test');
      late.clear();
      isBuilding = true;
      final holding = () async {
        final watch = Stopwatch()..start();
        while (isBuilding) {
          watch.reset();
          await Future<void>.delayed(const Duration(milliseconds: 2));
          late.add(max(0, _ms(watch) - 2));
        }
      }();
      final watch = Stopwatch()..start();
      expect(await timeline.loadUntil(idOf(_count - 10 * far)), isTrue);
      jumps.add(_ms(watch));
      isBuilding = false;
      await holding;
      _report('jump over $far messages', [jumps.last]);
      _report('  the isolate was held', late);
      await timeline.close();
    }
    for (final file in storage.directory.listSync().whereType<File>()) {
      // ignore: avoid_print
      print(
        '${file.uri.pathSegments.last}: '
        '${(file.lengthSync() / 1e6).toStringAsFixed(0)} MB',
      );
    }
    expect(whileBuilding, lessThan(100));
    expect(afterwards, lessThan(100));
    expect(jumps[1], lessThan(500));
    expect(jumps.last, lessThan(3000));
  });
}
