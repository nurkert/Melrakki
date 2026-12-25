// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:test/test.dart';

import '../test/support/messages.dart';

/// Not part of the checks, because times mean nothing while something else is
/// running. Compiled ahead of time, as the released app is; with `dart test`
/// the first rounds are slower than the limits. In this package:
///
///     dart compile exe benchmark/lanes_test.dart -o <file> && <file>
void main() {
  const count = 10000;
  const all = LaneFilter.all();

  for (final (name, share, threads) in [
    ('a tenth in threads', 10, 400),
    ('half in threads', 2, 400),
    ('one thread with half of all', 2, 1),
  ]) {
    group('$count messages, $name:', () {
      final messages = _chat(count, share: share, threads: threads);
      final last = _chat(count + _rounds, share: share, threads: threads);

      test('all at once', () {
        final states = [
          for (var i = 0; i < _rounds; i++) chat([...messages], hasOlder: true),
        ];
        final times = [
          for (final state in states)
            _time(() {
              final now = _lanes().next(state, all);
              expect(now.graphOf(now.shown.first.id), isNotNull);
            }),
        ];
        _report('all', times);
        expect(times.reduce(max), lessThan(50));
      });

      for (final (kind, filter) in [
        ('shown', all),
        ('main lane hidden', all.toggle(mainLane, [mainLane, threadOf('x')])),
      ]) {
        test('one more, $kind', () {
          final lanes = _lanes()..next(chat(messages, hasOlder: true), filter);
          final states = [
            for (var i = 1; i <= _rounds; i++)
              chat(last.sublist(0, count + i), hasOlder: true),
          ];
          final times = [
            for (final state in states) _time(() => lanes.next(state, filter)),
          ];
          _report('one more, $kind', times);
          expect(_most(times), lessThan(1));
        });
      }

      test('a page of a hundred and what 20 rows draw', () {
        final lanes = _lanes()
          ..next(chat(messages.sublist(count ~/ 2), hasOlder: true), all);
        final states = [
          for (var from = count ~/ 2; from >= 0; from -= 100)
            chat(messages.sublist(from), hasOlder: true),
        ];
        final random = Random(1);
        final pages = <double>[], rows = <double>[];
        for (final state in states) {
          late LanesState now;
          pages.add(_time(() => now = lanes.next(state, all)));
          final at = random.nextInt(now.shown.length - 20);
          rows.add(
            _time(() {
              for (var i = 0; i < 20; i++) {
                now.graphOf(now.shown[at + i].id);
              }
            }),
          );
        }
        _report('page', pages);
        _report('20 rows', rows);
        expect(_most(rows), lessThan(1));
      });
    });
  }
}

const _rounds = 200;

Lanes _lanes() => Lanes(
  source: const ThreadSource(chatId),
  maxColumns: 4,
  openedAt: start.add(const Duration(days: 200)),
);

/// Every [share]th message answers in one of the last [threads] threads.
List<Message> _chat(int count, {required int share, required int threads}) {
  final random = Random(1);
  final roots = <String>[];
  return [
    for (var i = 0; i < count; i++)
      () {
        final isAnswer = roots.isNotEmpty && random.nextInt(share) == 0;
        if (!isAnswer && random.nextInt(max(1, 4000 ~/ threads)) == 0 ||
            roots.isEmpty) {
          roots.add('m$i');
        }
        final recent = min(roots.length, 5);
        return at(
          i / 4,
          'm$i',
          thread: isAnswer
              ? threads == 1
                    ? roots.first
                    : roots[roots.length - 1 - random.nextInt(recent)]
              : null,
        );
      }(),
  ];
}

double _time(void Function() run) {
  final watch = Stopwatch()..start();
  run();
  return watch.elapsedMicroseconds / 1000;
}

/// What 99 % stay below.
double _most(List<double> times) =>
    ([...times]..sort())[(times.length * 0.99).ceil() - 1];

void _report(String name, List<double> times) {
  final sorted = [...times]..sort();
  // The result of the benchmark.
  // ignore: avoid_print
  print(
    '$name: first ${times.first} ms, median ${sorted[sorted.length ~/ 2]}, '
    '99 % ${_most(times)}, most ${sorted.last}',
  );
}
