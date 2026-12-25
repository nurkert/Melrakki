// SPDX-License-Identifier: AGPL-3.0-or-later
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
      'geo:12.3,-98.7;crs=WGS84;u=1000': ('12.30000, -98.70000', 1000.0),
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
    ];
    for (final text in wrong) {
      test('"${text.length > 60 ? text.substring(0, 60) : text}" is none', () {
        expect(GeoPoint.tryParse(text), isNull);
      });
    }

    test('does not show itself in a log', () {
      expect('${GeoPoint.tryParse('geo:12.3,-98.7')}', isNot(contains('12')));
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
