// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  group('an address of a place', () {
    const right = {
      'geo:12.3456,-98.7654': ('12.34560, -98.76540', null),
      'GEO:12.3456,-98.7654': ('12.34560, -98.76540', null),
      'geo:12,-98': ('12.00000, -98.00000', null),
      'geo:90,180': ('90.00000, 180.00000', null),
      'geo:-90,-180': ('-90.00000, -180.00000', null),
      'geo:-0,-0.000001': ('0.00000, 0.00000', null),
      'geo:12.3,-98.7,250': ('12.30000, -98.70000', null),
      'geo:12.3,-98.7;u=35': ('12.30000, -98.70000', 35.0),
      // Digits that nobody meant would claim more than the sender does.
      'geo:12.3,-98.7;crs=WGS84;u=1000': ('12.30, -98.70', 1000.0),
      'geo:12.34,-98.76;u=2500': ('12.34, -98.76', 2500.0),
      'geo:12.345,-98.76;u=1000': ('12.34500, -98.76000', 1000.0),
      'geo:12.34,-98.76;u=999': ('12.34000, -98.76000', 999.0),
      'geo:12.34,-98.76;U=20;CRS=wgs84': ('12.34000, -98.76000', 20.0),
      'geo:12.34,-98.76;u=0.5': ('12.34000, -98.76000', 0.5),
      'geo:12.34,-98.76;u=40000000': ('12.34, -98.76', 40000000.0),
      'geo:12.34,-98.76;u=40000001': ('12.34000, -98.76000', null),
      'geo:012.34,-098.76': ('12.34000, -98.76000', null),
      'geo:12.34,-98.76,-11034': ('12.34000, -98.76000', null),
      'geo:0,0': ('0.00000, 0.00000', null),
      'geo:0.004,-0.004;u=1000': ('0.00400, -0.00400', 1000.0),
      'geo:12.3,-98.7;u=0;u=9': ('12.30000, -98.70000', 0.0),
      // What is said about the point can be odd without making it another one.
      'geo:12.3,-98.7;u=-5': ('12.30000, -98.70000', null),
      'geo:12.3,-98.7;u=1e300': ('12.30000, -98.70000', null),
      'geo:12.3,-98.7;u=99999999999': ('12.30000, -98.70000', null),
      'geo:12.3,-98.7;u': ('12.30000, -98.70000', null),
      'geo:12.3,-98.7;': ('12.30000, -98.70000', null),
      'geo:12.3,-98.7;z=17;name=a=b': ('12.30000, -98.70000', null),
    };
    for (final MapEntry(key: text, value: (coordinates, accuracy))
        in right.entries) {
      test('$text is a point', () {
        final point = GeoPoint.tryParse(text)!;
        expect(point.coordinates, coordinates);
        expect(point.accuracy, accuracy);
      });
    }

    final wrong = [
      '',
      'geo:',
      'geo',
      'geo:,',
      'geo:12.3',
      'geo:12.3,',
      'geo:12.3,-98.7,1,2',
      'geo:12,3,-98,7',
      'geo:90.00001,0',
      'geo:0,180.00001',
      'geo:-91,0',
      'geo:NaN,0',
      'geo:Infinity,0',
      'geo:1e1,0',
      'geo:0x10,0',
      'geo:+12.3,-98.7',
      'geo:.5,.5',
      'geo:5.,5.',
      'geo:12.3, -98.7',
      ' geo:12.3,-98.7',
      'geo:12.3,-98.7\n',
      'geo:１２,３',
      'geo:12.3,-98.7?q=somewhere+else',
      'geo:12.3,-98.7;crs=moon-2011',
      'geo:12.3,-98.7;u=5;crs=',
      'geo:12.3,-98.7;name=${'x' * 200}',
      'https://example.test/12.3,-98.7',
      '12.3,-98.7',
      'geo:12.3;-98.7',
      'geo:12.3|-98.7',
      'geo://12.3,-98.7',
      'geo:12.3,-98.7,',
      'geo:12.3,--98.7',
      'geo:12.3,\u221298.7',
      'geo:12.3,-98.7,high',
      'geo:12.3%2C-98.7',
      'geo:12.3,-98.7#a',
      'geo:0,0?q=12.3,-98.7',
      'geo:12.3\u0000,-98.7',
      'geo:\u202E12.3,-98.7',
      'geo:${'9' * 60},0',
      'geography',
    ];
    test('there are more than 60 of them', () {
      expect(right.length + wrong.length, greaterThanOrEqualTo(60));
    });
    for (final text in wrong) {
      test('"${text.length > 60 ? text.substring(0, 60) : text}" is none', () {
        expect(GeoPoint.tryParse(text), isNull);
      });
    }

    test('does not show itself in a log', () {
      final point = GeoPoint.tryParse('geo:12.3,-98.7')!;
      expect('$point', isNot(contains('12')));
      expect('${NewPlace(point)}', isNot(contains('12')));
      expect('${PlaceContent(point: point)}', isNot(contains('12')));
    });
  });

  test('hostile addresses cost no time', () {
    final clock = Stopwatch()..start();
    for (final piece in ['9', '.', ',', ';', ';u=', '=', '-', '1,', '1.1;']) {
      for (final length in [190, 5000000]) {
        final text = 'geo:1,1;'.padRight(length, piece);
        for (var i = 0; i < 200; i++) {
          GeoPoint.tryParse(text);
        }
      }
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)));
  });

  group('what leaves', () {
    test('is no more exact than what is shown', () {
      for (final (point, uri) in const [
        (GeoPoint(12.345678901, -98.765432109), 'geo:12.34568,-98.76543'),
        (GeoPoint(12.3, -98.7, accuracy: 34.2), 'geo:12.30000,-98.70000;u=35'),
        (GeoPoint(12.3, -98.7, accuracy: 0), 'geo:12.30000,-98.70000;u=0'),
        (GeoPoint(-0.000001, 0.000001), 'geo:0.00000,0.00000'),
      ]) {
        expect(point.uri, uri);
        expect(GeoPoint.tryParse(uri)!.coordinates, point.coordinates);
      }
    });

    test('of an area is the same for all points of its field', () {
      final random = Random(21);
      final seen = <String>{};
      for (var i = 0; i < 500; i++) {
        final north = (random.nextInt(17999) - 8999) / 100;
        final east = (random.nextInt(35999) - 17999) / 100;
        GeoPoint near() => GeoPoint(
          north + (random.nextDouble() - 0.5) * 0.0098,
          east + (random.nextDouble() - 0.5) * 0.0098,
          accuracy: random.nextBool() ? null : random.nextDouble() * 200,
        );
        final areas = [for (var i = 0; i < 4; i++) near().area];
        expect(areas.toSet(), hasLength(1), reason: '$north $east');
        expect(areas.map((a) => a.uri).toSet(), hasLength(1));
        expect(areas.map((a) => a.coordinates).toSet(), hasLength(1));
        expect(
          areas.first.uri,
          matches(RegExp(r'^geo:-?\d+\.\d\d,-?\d+\.\d\d;u=1000$')),
        );
        seen.add(areas.first.uri);
      }
      // Different fields stay different.
      expect(seen.length, greaterThan(490));
    });

    // More than a degree has anywhere on the earth.
    const degree = 111700;

    test('of an area lies within what it says', () {
      final random = Random(21);
      double within(double half) => (random.nextDouble() * 2 - 1) * half;
      final points = [
        for (var i = 0; i < 2000; i++) (within(90), within(180)),
        // The corners of fields, where they are widest and at both ends.
        for (final north in [0.00499999, -0.00499999, 89.99500001, -89.996])
          for (final east in [0.00499999, 0.00500001, 179.99500001, -179.996])
            (north, east),
      ];
      for (final (north, east) in points) {
        for (final accuracy in [null, 0.0, 200.0, 201.0, 999.0, 4200.5]) {
          final point = GeoPoint(north, east, accuracy: accuracy);
          final area = point.area;
          final up = (area.latitude - north) * degree;
          final turn = (area.longitude - east + 180) % 360 - 180;
          final sideways = turn * degree * cos(north * pi / 180);
          // Somebody can be as far from the point as it says itself.
          expect(
            sqrt(up * up + sideways * sideways) + (accuracy ?? 0),
            lessThanOrEqualTo(area.accuracy!),
            reason: '$north $east $accuracy',
          );
          expect(area.accuracy! % 1000, 0);
          expect(GeoPoint.tryParse(area.uri), area);
        }
      }
    });

    test('of an area does not claim more than was known', () {
      const rough = GeoPoint(12.3456, -98.7654, accuracy: 4200.5);
      expect(rough.area.uri, 'geo:12.35,-98.77;u=6000');
      expect(rough.area.area, rough.area);
      // What is an area already is not made larger.
      final typed = GeoPoint.tryParse('geo:12.35,-98.77;u=2500')!;
      expect(typed.area, typed);
    });

    test('of an area is one field on both sides of 180 degrees', () {
      expect(
        const GeoPoint(-16.5, 179.999).area,
        const GeoPoint(-16.5, -179.999).area,
      );
    });
  });

  group('what is searched', () {
    test('of a poll are the question and the answers', () {
      final poll = PollContent(
        question: 'Lunch?',
        options: const [PollOption('a', 'Soup'), PollOption('b', 'Bread')],
      );
      expect(searchTextOf(poll), 'Lunch?\nSoup\nBread');
      expect(
        searchTextOf(const PollEndedContent(pollId: 'p', question: 'Lunch?')),
        isNull,
      );
    });

    test('of a place is never where it is', () {
      const point = GeoPoint(12.3456, -98.7654);
      expect(searchTextOf(const PlaceContent(point: point)), isNull);
      expect(
        searchTextOf(const PlaceContent(point: point, description: 'Pier')),
        'Pier',
      );
      for (final (name, isLeftIn) in [
        // Digits of any script, also as a sign of their own.
        ('Pier 7', false),
        ('N 12 34 56 W 98 45 56', false),
        ('Pier \uFF17', false),
        ('Pier \u0667', false),
        ('Pier \u096D', false),
        ('Pier \u2166', false),
        ('Pier \u00B2', false),
        ('CFG8+HJ', false),
        // Addresses, also without a digit.
        ('geo:north', false),
        ('GEO:north', false),
        ('https://maps.example.test/abc', false),
        ('maps.example.test', false),
        ('(www.example.test)', false),
        ('see maps.example.test/abc', false),
        ('The old pier', true),
        ('Rowing club e.V.', true),
        ('St. Example: the mill (left)', true),
        ('Pier\u2026', true),
        ('\u0627\u0644\u0645\u0631\u0633\u0649', true),
      ]) {
        expect(
          searchTextOf(PlaceContent(point: point, description: name)),
          isLeftIn ? name : isNull,
          reason: name,
        );
      }
      expect(searchTextOf(const LivePlaceContent()), isNull);
    });

    test('of a sticker is its name', () {
      final picture = AttachmentContent(kind: AttachmentKind.picture, name: '');
      expect(searchTextOf(StickerContent(name: '', picture: picture)), isNull);
      expect(
        searchTextOf(StickerContent(name: 'Fox', picture: picture)),
        'Fox',
      );
    });
  });
}
