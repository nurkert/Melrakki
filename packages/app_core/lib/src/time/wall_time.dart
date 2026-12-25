// SPDX-License-Identifier: AGPL-3.0-or-later

/// A day in the calendar, without a time and without a zone.
final class CalendarDay implements Comparable<CalendarDay> {
  /// Days and months beyond the end count on, as in [DateTime].
  CalendarDay(int year, int month, [int day = 1])
    : _start = DateTime.utc(year, month, day);

  /// The day that [time] names, whatever its zone is.
  CalendarDay.of(DateTime time) : this(time.year, time.month, time.day);

  /// In UTC every day has 24 hours, so counting days is safe.
  final DateTime _start;

  int get year => _start.year;
  int get month => _start.month;
  int get day => _start.day;

  /// From 1, a Monday, to 7.
  int get weekday => _start.weekday;

  /// For writing it with a date format, which must not move it to another zone.
  DateTime get asUtc => _start;

  CalendarDay get monthStart => CalendarDay(year, month);

  CalendarDay addDays(int count) => CalendarDay(year, month, day + count);

  /// The same day in another month, or its last one if that is shorter.
  CalendarDay addMonths(int count) {
    final last = CalendarDay(year, month + count + 1, 0);
    return CalendarDay(last.year, last.month, day < last.day ? day : last.day);
  }

  /// How many days it is after [other].
  int daysSince(CalendarDay other) => _start.difference(other._start).inDays;

  bool operator <(CalendarDay other) => compareTo(other) < 0;
  bool operator >(CalendarDay other) => compareTo(other) > 0;

  @override
  int compareTo(CalendarDay other) => _start.compareTo(other._start);

  @override
  bool operator ==(Object other) =>
      other is CalendarDay && _start == other._start;

  @override
  int get hashCode => _start.hashCode;

  @override
  String toString() => _start.toIso8601String().substring(0, 10);
}

/// What a clock on the wall shows, from 0:00 to 23:59.
typedef ClockTime = ({int hour, int minute});

final _half = RegExp(r'\s*([ap])\.?\s*(?:m\.?)?$');
final _apart = RegExp(r'^(\d{1,2})(?:\s*[:.,h]\s*|\s+)(\d{2})\s*h?$');
final _together = RegExp(r'^(\d{1,2}?)(\d{2})?\s*h?$');

/// Reads a time as people type it: "9", "9:30", "21.15", "0930", "9 Uhr 30",
/// "9 h", "9 pm". Null if it is none, or not finished.
///
/// [isAfternoon] says what an hour up to 12 means where that is open. Null
/// takes it as it stands, on a clock with 24 hours.
ClockTime? readClock(String text, {bool? isAfternoon}) {
  // Marks for the direction, which come along when a time is copied.
  var rest = text
      .replaceAll(RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '')
      .toLowerCase()
      .replaceAll('uhr', ' ')
      .trim();
  var half = isAfternoon;
  final named = _half.firstMatch(rest);
  if (named != null) {
    half = named[1] == 'p';
    rest = rest.substring(0, named.start);
  }
  final parts = _apart.firstMatch(rest) ?? _together.firstMatch(rest);
  if (parts == null) return null;
  var hour = int.parse(parts[1]!);
  final minute = int.parse(parts[2] ?? '0');
  if (hour > 23 || minute > 59) return null;
  if (named != null && (hour < 1 || hour > 12)) return null;
  if (half != null && hour >= 1 && hour <= 12) {
    hour = hour % 12 + (half ? 12 : 0);
  }
  return (hour: hour, minute: minute);
}

/// How often a clock on the wall shows a time on one day.
enum WallCase {
  once,

  /// Never, because the clocks go forward.
  skipped,

  /// Two times, because the clocks go back.
  twice,
}

/// The zone in which people here read their clocks.
///
/// It finds the change of the clock itself instead of trusting `DateTime`,
/// which leaves open what it does with a time that is missing or there twice.
final class LocalZone {
  const LocalZone(this.offsetAt);

  /// The one of this device.
  static const system = LocalZone(_systemOffset);

  static Duration _systemOffset(DateTime time) => time.toLocal().timeZoneOffset;

  /// How far the clocks are ahead of UTC at a moment.
  final Duration Function(DateTime time) offsetAt;

  /// What the clocks show at [time].
  (CalendarDay, ClockTime) read(DateTime time) {
    final shown = time.toUtc().add(offsetAt(time));
    return (CalendarDay.of(shown), (hour: shown.hour, minute: shown.minute));
  }

  /// When the clocks show [clock] on [day]. Of two moments it is the earlier
  /// one. A time that is missing becomes the one after the change: 2:30 then
  /// is 3:30.
  ({DateTime time, WallCase kind}) find(CalendarDay day, ClockTime clock) {
    final shown = day._start.add(
      Duration(hours: clock.hour, minutes: clock.minute),
    );
    // No zone is more than 14 hours away from UTC.
    const around = Duration(days: 1);
    final before = offsetAt(shown.subtract(around));
    final after = offsetAt(shown.add(around));
    final fits = [
      for (final offset in {before, after})
        if (offsetAt(shown.subtract(offset)) == offset) shown.subtract(offset),
    ]..sort();
    return switch (fits) {
      [final time] => (time: time.toLocal(), kind: WallCase.once),
      [final first, ...] => (time: first.toLocal(), kind: WallCase.twice),
      [] => (time: shown.subtract(before).toLocal(), kind: WallCase.skipped),
    };
  }
}
