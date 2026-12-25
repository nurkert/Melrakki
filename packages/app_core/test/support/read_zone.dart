// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Started by wall_time_test.dart with TZ set, because a program cannot change
// the zone it runs in. Prints what the real zone does with each time given.
import 'package:app_core/app_core.dart';

void main(List<String> times) {
  for (final text in times) {
    final wish = DateTime.parse('${text}Z');
    final (:time, :kind) = LocalZone.system.find(CalendarDay.of(wish), (
      hour: wish.hour,
      minute: wish.minute,
    ));
    final (day, clock) = LocalZone.system.read(time);
    // The test runs through a script, which has no other way to answer.
    // ignore: avoid_print
    print(
      '$text ${kind.name} ${time.toUtc().toIso8601String().substring(0, 16)} '
      '$day ${clock.hour}:${'${clock.minute}'.padLeft(2, '0')}',
    );
  }
}
