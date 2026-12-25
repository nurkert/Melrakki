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

  for (final _Shape(:name, :isUsual, :make) in [
    _Shape('a tenth in threads', (n) => _chat(n, share: 10, threads: 400)),
    _Shape('half in threads', (n) => _chat(n, share: 2, threads: 400)),
    _Shape(
      'one thread with half of all',
      (n) => _chat(n, share: 2, threads: 1),
    ),
    // Nobody has these, but anybody can send them.
    _Shape(
      'thousands of open threads',
      (n) => _chat(n, share: 2, threads: 1600, recent: n, pause: 0.004),
      isUsual: false,
    ),
    _Shape(
      'one thread with wrong clocks by turns',
      (n) => _chat(n, share: 2, threads: 1, wrong: 2000),
      isUsual: false,
    ),
  ]) {
    group('$count messages, $name:', () {
      final last = make(count + _rounds);
      final messages = last.sublist(0, count);
      Lanes open() => Lanes(
        source: const ThreadSource(chatId),
        maxColumns: 4,
        openedAt: messages.last.time,
      );

      test('lanes are open', () {
        final now = open().next(chat(messages, hasOlder: true), all);
        // ignore: avoid_print
        print('${now.open.length} tabs, columns ${now.columns}');
        expect(now.open, hasLength(greaterThan(1)));
      });

      test('all at once', () {
        final states = [
          for (var i = 0; i < _rounds; i++) chat([...messages], hasOlder: true),
        ];
        final times = [
          for (final state in states)
            _time(() {
              final now = open().next(state, all);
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
          final lanes = open()..next(chat(messages, hasOlder: true), filter);
          final states = [
            for (var i = 1; i <= _rounds; i++)
              chat(last.sublist(0, count + i), hasOlder: true),
          ];
          final times = [
            for (final state in states) _time(() => lanes.next(state, filter)),
          ];
          _report('one more, $kind', times);
          // With the main lane hidden the list is made anew each time, and a
          // clean-up of the memory falls into some rounds.
          if (isUsual) {
            expect(filter.isAll ? _most(times) : _middle(times), lessThan(1));
          }
        });
      }

      test('a page of a hundred and what 20 rows draw', () {
        final lanes = open()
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
        if (isUsual) expect(_most(rows), lessThan(1));
      });
    });
  }
}

const _rounds = 200;

final class _Shape {
  const _Shape(this.name, this.make, {this.isUsual = true});

  final String name;
  final List<Message> Function(int count) make;

  /// Whether it has to keep all limits, not only the one for all at once.
  final bool isUsual;
}

/// Every [share]th message answers in one of the last [recent] threads. They
/// come [pause] hours apart. The clock of every other one is [wrong] by hours.
List<Message> _chat(
  int count, {
  required int share,
  required int threads,
  int recent = 5,
  double pause = 0.25,
  double wrong = 0,
}) {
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
        final last = min(roots.length, recent);
        return at(
          i * pause + (i.isOdd ? wrong : 0),
          'm$i',
          thread: isAnswer
              ? threads == 1
                    ? roots.first
                    : roots[roots.length - 1 - random.nextInt(last)]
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

double _middle(List<double> times) => ([...times]..sort())[times.length ~/ 2];

void _report(String name, List<double> times) {
  final sorted = [...times]..sort();
  // The result of the benchmark.
  // ignore: avoid_print
  print(
    '$name: first ${times.first} ms, median ${_middle(times)}, '
    '99 % ${_most(times)}, most ${sorted.last}',
  );
}
