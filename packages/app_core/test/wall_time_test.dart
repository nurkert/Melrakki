// SPDX-License-Identifier: AGPL-3.0-or-later
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// A zone whose clocks change once, at [change] in UTC.
LocalZone changing(DateTime change, Duration before, Duration after) =>
    LocalZone((time) => time.isBefore(change) ? before : after);

void main() {
  group('CalendarDay', () {
    test('counts over months, years and leap days', () {
      expect(CalendarDay(2027, 2, 28).addDays(1), CalendarDay(2027, 3, 1));
      expect(CalendarDay(2028, 2, 28).addDays(1), CalendarDay(2028, 2, 29));
      expect(CalendarDay(2026, 12, 31).addDays(1), CalendarDay(2027, 1, 1));
      expect(CalendarDay(2027, 1).addDays(-1), CalendarDay(2026, 12, 31));
      expect(CalendarDay(2027, 3, 29).daysSince(CalendarDay(2027, 3, 27)), 2);
    });

    test('keeps the day in another month, or takes its last one', () {
      expect(CalendarDay(2027, 1, 31).addMonths(1), CalendarDay(2027, 2, 28));
      expect(CalendarDay(2027, 3, 31).addMonths(-1), CalendarDay(2027, 2, 28));
      expect(CalendarDay(2026, 12, 25).addMonths(1), CalendarDay(2027, 1, 25));
      expect(CalendarDay(2027, 1, 25).addMonths(-1), CalendarDay(2026, 12, 25));
    });

    test('knows its place in the week and compares', () {
      final christmas = CalendarDay(2026, 12, 25);
      expect(christmas.weekday, DateTime.friday);
      expect(christmas.monthStart, CalendarDay(2026, 12));
      expect(christmas < christmas.addDays(1), isTrue);
      expect(christmas > christmas.addDays(1), isFalse);
      expect({christmas, CalendarDay(2026, 12, 25)}, hasLength(1));
      expect('$christmas', '2026-12-25');
      expect(christmas.asUtc.isUtc, isTrue);
    });
  });

  group('A typed time', () {
    String? read(String text, {bool? isAfternoon}) =>
        switch (readClock(text, isAfternoon: isAfternoon)) {
          (:final hour, :final minute) => '$hour:${'$minute'.padLeft(2, '0')}',
          null => null,
        };

    test('is understood in the ways people write it', () {
      const all = {
        '9': '9:00',
        '09': '9:00',
        '9:30': '9:30',
        '21.15': '21:15',
        '9,30': '9:30',
        '9 30': '9:30',
        '9h30': '9:30',
        '930': '9:30',
        '0930': '9:30',
        '2115': '21:15',
        '0': '0:00',
        '00:00': '0:00',
        '23:59': '23:59',
        ' 9 : 30 ': '9:30',
        '9 h': '9:00',
        '9:30 h': '9:30',
        '9.30\u00a0Uhr\n': '9:30',
        '9 Uhr': '9:00',
        '21 Uhr 15': '21:15',
        '21.15 Uhr': '21:15',
        '9 pm': '21:00',
        '9PM': '21:00',
        '9:30\u202fPM': '21:30',
        '9:30 a.m.': '9:30',
        '930p': '21:30',
        '12 am': '0:00',
        '12 pm': '12:00',
        '\u200e9:30\u200f': '9:30',
      };
      for (final MapEntry(:key, :value) in all.entries) {
        expect(read(key), value, reason: key);
      }
    });

    test('is refused where it is none or not finished', () {
      for (final text in [
        '',
        ' ',
        '9:',
        '9:3',
        ':30',
        '24',
        '24:00',
        '9:60',
        '2460',
        '99',
        '-9',
        '9-30',
        '9:30:15',
        '12345',
        'nine',
        'am',
        '0 am',
        '13 pm',
        '21:15 am',
        '9 pm pm',
        '٩',
      ]) {
        expect(read(text), isNull, reason: text);
      }
    });

    test('takes the half of the day from outside where it says none', () {
      expect(read('9', isAfternoon: true), '21:00');
      expect(read('9:30', isAfternoon: false), '9:30');
      expect(read('12', isAfternoon: false), '0:00');
      expect(read('12:30', isAfternoon: true), '12:30');
      // It says it itself.
      expect(read('9 am', isAfternoon: true), '9:00');
      expect(read('21:15', isAfternoon: false), '21:15');
      expect(read('0:10', isAfternoon: true), '0:10');
    });
  });

  group('A change of the clock', () {
    const hour = Duration(hours: 1);

    test('of half an hour is found too', () {
      // Lord Howe Island, 4 April 2027, 2:00 becomes 1:30.
      final zone = changing(
        DateTime.utc(2027, 4, 3, 15),
        hour * 11,
        const Duration(hours: 10, minutes: 30),
      );
      final day = CalendarDay(2027, 4, 4);
      final twice = zone.find(day, (hour: 1, minute: 45));
      expect(twice.kind, WallCase.twice);
      expect(twice.time.toUtc(), DateTime.utc(2027, 4, 3, 14, 45));
      expect(zone.find(day, (hour: 1, minute: 29)).kind, WallCase.once);
      expect(zone.find(day, (hour: 2, minute: 0)).kind, WallCase.once);
    });

    test('at midnight moves only the hour that is missing', () {
      // As in Santiago: 0:00 becomes 1:00.
      final zone = changing(DateTime.utc(2027, 9, 5, 4), -hour * 4, -hour * 3);
      final day = CalendarDay(2027, 9, 5);
      final gone = zone.find(day, (hour: 0, minute: 10));
      expect(gone.kind, WallCase.skipped);
      expect(zone.read(gone.time), (day, (hour: 1, minute: 10)));
      expect(zone.find(day, (hour: 1, minute: 0)).kind, WallCase.once);
    });

    test('is right in zones far from UTC', () {
      for (final offset in [-hour * 12, hour * 14]) {
        final zone = LocalZone((_) => offset);
        final day = CalendarDay(2027, 1, 1);
        for (final clock in [(hour: 0, minute: 0), (hour: 23, minute: 59)]) {
          final (:time, :kind) = zone.find(day, clock);
          expect(kind, WallCase.once);
          expect(zone.read(time), (day, clock));
        }
      }
    });

    Future<List<String>> inZone(String name, List<String> times) async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['run', 'test/support/read_zone.dart', ...times],
        environment: {'TZ': name},
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return const LineSplitter().convert('${result.stdout}');
    }

    // The zones of the system, not invented ones. Windows takes no TZ.
    test('is right in Berlin in 2027', testOn: '!windows', () async {
      expect(
        await inZone('Europe/Berlin', [
          '2027-03-28T01:59',
          '2027-03-28T02:00',
          '2027-03-28T02:30',
          '2027-03-28T03:00',
          '2027-10-31T01:59',
          '2027-10-31T02:30',
          '2027-10-31T03:00',
        ]),
        [
          '2027-03-28T01:59 once 2027-03-28T00:59 2027-03-28 1:59',
          '2027-03-28T02:00 skipped 2027-03-28T01:00 2027-03-28 3:00',
          '2027-03-28T02:30 skipped 2027-03-28T01:30 2027-03-28 3:30',
          '2027-03-28T03:00 once 2027-03-28T01:00 2027-03-28 3:00',
          '2027-10-31T01:59 once 2027-10-30T23:59 2027-10-31 1:59',
          '2027-10-31T02:30 twice 2027-10-31T00:30 2027-10-31 2:30',
          '2027-10-31T03:00 once 2027-10-31T02:00 2027-10-31 3:00',
        ],
      );
    });

    test('is right in New York in 2027', testOn: '!windows', () async {
      expect(
        await inZone('America/New_York', [
          '2027-03-14T02:30',
          '2027-11-07T01:30',
          '2027-11-07T02:00',
        ]),
        [
          '2027-03-14T02:30 skipped 2027-03-14T07:30 2027-03-14 3:30',
          '2027-11-07T01:30 twice 2027-11-07T05:30 2027-11-07 1:30',
          '2027-11-07T02:00 once 2027-11-07T07:00 2027-11-07 2:00',
        ],
      );
    });

    test(
      'is right on the other half of the earth and beside whole hours',
      testOn: '!windows',
      () async {
        Future<void> check(String zone, Map<String, String> all) async =>
            expect(await inZone(zone, [...all.keys]), [
              for (final MapEntry(:key, :value) in all.entries) '$key $value',
            ], reason: zone);
        // Half an hour comes twice in April and is missing in October.
        await check('Australia/Lord_Howe', {
          '2027-04-04T01:45': 'twice 2027-04-03T14:45 2027-04-04 1:45',
          '2027-10-03T02:15': 'skipped 2027-10-02T15:45 2027-10-03 2:45',
          '2027-10-03T02:30': 'once 2027-10-02T15:30 2027-10-03 2:30',
        });
        await check('Pacific/Chatham', {
          '2027-04-04T03:00': 'twice 2027-04-03T13:15 2027-04-04 3:00',
          '2027-09-26T03:00': 'skipped 2027-09-25T14:15 2027-09-26 4:00',
        });
        await check('Asia/Kathmandu', {
          '2026-12-31T23:59': 'once 2026-12-31T18:14 2026-12-31 23:59',
          '2028-02-29T00:00': 'once 2028-02-28T18:15 2028-02-29 0:00',
        });
        // The last hour of a Saturday is missing, so it lies on Sunday.
        await check('America/Nuuk', {
          '2027-03-27T23:30': 'skipped 2027-03-28T01:30 2027-03-28 0:30',
          '2027-10-30T23:30': 'twice 2027-10-31T00:30 2027-10-30 23:30',
        });
        // A whole day was left out.
        await check('Pacific/Apia', {
          '2011-12-29T23:59': 'once 2011-12-30T09:59 2011-12-29 23:59',
          '2011-12-30T12:00': 'skipped 2011-12-30T22:00 2011-12-31 12:00',
          '2011-12-31T00:00': 'once 2011-12-30T10:00 2011-12-31 0:00',
        });
        await check('Asia/Kolkata', {
          '2027-01-01T00:00': 'once 2026-12-31T18:30 2027-01-01 0:00',
        });
      },
    );
  });
}
