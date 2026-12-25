// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_matrix/src/delayed_events.dart';
import 'package:flutter_test/flutter_test.dart';

/// When scheduled messages can be due, so that the server drops none.
void main() {
  final nine = DateTime.utc(2027, 3, 1, 9);
  DateTime at(int minutes, [int seconds = 0]) =>
      nine.add(Duration(minutes: minutes, seconds: seconds));

  test('the wish counts where nothing else is due', () {
    expect(freeTimes(nine, []), [nine]);
    expect(freeTimes(nine, [at(-1), at(1), at(1440)]), [nine]);
    expect(freeTimes(nine.toLocal(), []).single.isUtc, isFalse);
  });

  test('those of one minute keep their order', () {
    expect(freeTimes(nine, [nine]), [at(0, 2)]);
    expect(freeTimes(nine, [at(0, 3), at(0, 1)]), [at(0, 5)]);
    expect(freeTimes(nine, [], count: 3), [nine, at(0, 2), at(0, 4)]);
  });

  test('a sixth one gets the next free minute', () {
    final five = [for (var i = 0; i < 5; i++) at(0, i * 2)];
    expect(freeTimes(nine, five), [at(1)]);
    expect(freeTimes(nine, [...five, for (var i = 0; i < 5; i++) at(1)]), [
      at(2),
    ]);
  });

  test('what the server counts a little early belongs to its minute', () {
    final early = List.filled(5, nine.subtract(const Duration(seconds: 1)));
    expect(freeTimes(nine, early), [at(1)]);
    expect(freeTimes(at(-1), early), [at(-1)]);
  });

  test('an album stays together, a larger one goes on later', () {
    expect(freeTimes(nine, [nine], count: 5).first, at(1));
    final times = freeTimes(nine, [at(1)], count: 12);
    expect(times, hasLength(12));
    expect(times.first, nine);
    expect(times[5], at(2));
    expect(times.last, at(3, 2));
    expect([...times]..sort(), times);
  });

  test('never more than five in a minute, whatever is taken', () {
    // Always the same numbers.
    var seed = 7;
    int next(int below) => (seed = seed * 48271 % 2147483647) % below;
    for (var round = 0; round < 200; round++) {
      final taken = <DateTime>[];
      for (var i = 0; i < 20; i++) {
        final wish = at(next(4));
        final times = freeTimes(wish, taken, count: 1 + next(7));
        expect(times.first.isBefore(wish), isFalse);
        taken.addAll(times);
      }
      final minutes = <int, int>{};
      for (final time in taken) {
        final minute = time.difference(nine).inMinutes;
        minutes[minute] = (minutes[minute] ?? 0) + 1;
      }
      expect(minutes.values, everyElement(lessThanOrEqualTo(5)));
    }
  });
}
