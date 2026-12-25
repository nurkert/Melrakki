// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 9))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_matrix/src/thread_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../test/support/storage.dart';

/// Measures the pass over 100,000 invented messages that were stored before
/// their threads were noted. Not a part of the checks, because times mean
/// nothing while something else is running:
///
///     flutter test --no-pub benchmark/thread_notes_test.dart
///
/// How long a step takes depends on what else the computer does, also outside
/// of our checks: compare with an older version in the same run.
///
/// Tests run as JIT code. Whether a frame is late only a profile build can say.
const _count = 100000;
const _batch = 1000;

/// As the SDK stores an opened message: with what it was opened from.
String _row(Random random, int i, {required bool isHuge}) {
  String filler(int length) => String.fromCharCodes([
    for (var j = 0; j < length; j++) 97 + random.nextInt(26),
  ]);
  final relation = i.isEven
      ? {
          'rel_type': 'm.thread',
          'event_id': '\$root${random.nextInt(500)}',
          'is_falling_back': true,
          'm.in_reply_to': {'event_id': '\$event${i - 1}'},
        }
      : null;
  final common = {
    'event_id': '\$event$i',
    'room_id': '!room${i % 200}:example.test',
    'sender': '@bob:example.test',
    'origin_server_ts': 1798000000000 + i,
    'unsigned': <String, Object?>{},
  };
  return jsonEncode({
    ...common,
    'type': 'm.room.message',
    'content': {
      'msgtype': 'm.text',
      'body': filler(isHuge ? 40000 : 20 + random.nextInt(200)),
      'm.relates_to': ?relation,
    },
    'original_source': {
      ...common,
      'type': 'm.room.encrypted',
      'content': {
        'algorithm': 'm.megolm.v1.aes-sha2',
        'session_id': filler(43),
        'sender_key': filler(43),
        'device_id': 'INVENTED',
        'ciphertext': filler(isHuge ? 55000 : 300 + random.nextInt(300)),
        'm.relates_to': ?relation,
      },
    },
    'status': 2,
  });
}

String _report(String name, List<int> micros) {
  final sorted = [...micros]..sort();
  String ms(int time) => (time / 1000).toStringAsFixed(1);
  final result =
      '$name: median ${ms(sorted[sorted.length ~/ 2])}, '
      '99 % ${ms(sorted[(sorted.length * .99).floor()])}, '
      'worst ${ms(sorted.last)} ms (${sorted.length})';
  // The result of the benchmark.
  // ignore: avoid_print
  print(result);
  return result;
}

void main() {
  setUpAll(loadLibrary);

  // Huge is nearly as long as a server allows. The pass goes from the newest to
  // the oldest, so in the last case its steps have grown when they meet them.
  final cases = <String, bool Function(int)>{
    'none huge': (_) => false,
    'every 500th huge': (i) => i % 500 == 0,
    '1,000 huge in a row': (i) => i >= 80000 && i < 81000,
  };
  for (final MapEntry(key: name, value: isHuge) in cases.entries) {
    test('the pass over old messages, $name', () async {
      final storage = await Storage.temporary();
      addTearDown(storage.delete);
      final db = await storage.open('matrix');
      addTearDown(db.close);
      await db.execute(
        'CREATE TABLE box_events (k TEXT PRIMARY KEY NOT NULL, v TEXT)',
      );
      final random = Random(1);
      for (var i = 0; i < _count; i += _batch) {
        final batch = db.batch();
        for (var j = i; j < i + _batch; j++) {
          batch.insert('box_events', {
            'k': '!room${j % 200}:example.test|\$event$j',
            'v': _row(random, j, isHuge: isHuge(j)),
          });
        }
        await batch.commit(noResult: true);
      }
      final notes = ThreadNotes(() => db);
      final installing = Stopwatch()..start();
      await notes.install();
      _report('install', [installing.elapsedMicroseconds]);

      // Whether the interface could go on, and how long a message would wait.
      final gaps = <int>[];
      final waits = <int>[];
      final steps = <int>[];
      var isDone = false;
      final watch = Stopwatch()..start();
      var last = 0;
      final ticks = Timer.periodic(const Duration(milliseconds: 1), (_) {
        final now = watch.elapsedMicroseconds;
        gaps.add(now - last);
        last = now;
      });
      Future<void> read() async {
        while (!isDone) {
          final start = watch.elapsedMicroseconds;
          await db.query(
            'box_events',
            where: 'k = ?',
            whereArgs: ['!room7:example.test|\$event7'],
          );
          waits.add(watch.elapsedMicroseconds - start);
          await Future<void>.delayed(const Duration(milliseconds: 3));
        }
      }

      last = watch.elapsedMicroseconds;
      final reading = read();
      await notes.noteAllOlder(
        // Only a test may ask.
        // ignore: invalid_use_of_visible_for_testing_member
        onStep: (time) => steps.add(time.inMicroseconds),
      );
      final whole = watch.elapsed;
      isDone = true;
      ticks.cancel();
      await reading;
      _report('all of it', [whole.inMicroseconds]);
      _report('between two ticks of the interface', gaps);
      _report('one step in the database', steps);
      _report('a message that is read meanwhile', waits);
      expect(
        (await db.rawQuery('SELECT count(*) AS n FROM thread_events'))
            .single['n'],
        _count ~/ 2,
      );

      // What a write costs with and without the triggers.
      for (final isNoted in [true, false]) {
        if (!isNoted) await ThreadNotes.remove(db);
        final times = <int>[];
        for (var i = 0; i < 200; i++) {
          final batch = db.batch();
          for (var j = 0; j < 20; j++) {
            batch.insert('box_events', {
              'k': '!new:example.test|\$new$isNoted$i-$j',
              'v': _row(random, j, isHuge: false),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          final start = watch.elapsedMicroseconds;
          await batch.commit(noResult: true);
          times.add(watch.elapsedMicroseconds - start);
        }
        _report('20 messages ${isNoted ? 'with' : 'without'} notes', times);
      }
      expect(gaps.reduce(max), lessThan(16000));
      expect(steps.reduce(max), lessThan(16000));
    });
  }
}
