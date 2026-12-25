// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The places are public landmarks: the Brandenburg Gate, the opera house of
// Sydney, the Statue of Liberty and the Christ statue of Rio de Janeiro.
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  const gate = '52.51628, 13.37770';
  const opera = '-33.85678, 151.21530';
  const statue = '40.68925, -74.04450';
  const christ = '-22.95194, -43.21056';

  const clear = {
    // Decimal, with a point.
    '52.51628, 13.37770': gate,
    '52.51628,13.37770': gate,
    '52.51628 13.37770': gate,
    '52.51628;13.37770': gate,
    '  52.51628 ,  13.37770  ': gate,
    '52.51628\n13.37770': gate,
    '52.51628\t13.37770': gate,
    '52.51628\u00A013.37770': gate,
    '+52.51628, +13.37770': gate,
    '52.51628°, 13.37770°': gate,
    '52.51628° 13.37770°': gate,
    '-33.85678, 151.21530': opera,
    '\u221233.85678, 151.21530': opera,
    '40.68925 -74.04450': statue,
    '40.68925,-74.04450': statue,
    '-22.95194,-43.21056': christ,
    '52, 13': '52.00000, 13.00000',
    '40 -74': '40.00000, -74.00000',
    '52.5 13': '52.50000, 13.00000',
    '0, 0': '0.00000, 0.00000',
    '-0, -0': '0.00000, 0.00000',
    '90, 180': '90.00000, 180.00000',
    '-90, -180': '-90.00000, -180.00000',
    // Decimal, with a comma.
    '52,51628 13,37770': gate,
    '52,51628, 13,37770': gate,
    '52,51628; 13,37770': gate,
    '52,51628;13,37770': gate,
    '-33,85678 151,21530': opera,
    '52,51628° 13,37770°': gate,
    // With letters, in either order.
    '52.51628 N, 13.37770 E': gate,
    '52.51628N 13.37770E': gate,
    '52.51628N13.37770E': gate,
    '52.51628° N, 13.37770° E': gate,
    'N 52.51628, E 13.37770': gate,
    'N52.51628 E13.37770': gate,
    '52,51628 N 13,37770 E': gate,
    'n 52.51628 e 13.37770': gate,
    '13.37770 E, 52.51628 N': gate,
    '33.85678 S, 151.21530 E': opera,
    '40.68925 N 74.04450 W': statue,
    'S 22.95194 W 43.21056': christ,
    // Degrees, minutes and seconds.
    '52°30\'58.6"N 13°22\'39.7"E': '52.51628, 13.37769',
    '52° 30′ 58.6″ N, 13° 22′ 39.7″ E': '52.51628, 13.37769',
    '52°30’58,6”N 13°22’39,7”E': '52.51628, 13.37769',
    "52º30'58.6''N 13º22'39.7''E": '52.51628, 13.37769',
    '52 30 58.6 N 13 22 39.7 E': '52.51628, 13.37769',
    'N 52 30 58.6 E 13 22 39.7': '52.51628, 13.37769',
    'N 52° 30.977\' E 13° 22.662\'': gate,
    '52° 30.977 N, 13° 22.662 E': gate,
    '52°30\'58.6" 13°22\'39.7"': '52.51628, 13.37769',
    '-33°51\'24.4" 151°12\'55.1"': '-33.85678, 151.21531',
    '33°51\'24.4"S 151°12\'55.1"E': '-33.85678, 151.21531',
    '40°41\'21.3"N 74°02\'40.2"W': '40.68925, -74.04450',
    '89°59\'59.9"N 179°59\'59.9"W': '89.99997, -179.99997',
    // With marks for the direction, as copied from a page.
    '\u200E52.51628, 13.37770\u202C': gate,
    '\u206652.51628, 13.37770\u2069': gate,
    // Addresses.
    'geo:52.51628,13.37770': gate,
    'GEO:52.51628,13.37770': gate,
    ' geo:52.51628,13.37770;u=35 ': gate,
    'geo:52.51628,13.37770?z=17': gate,
  };
  for (final MapEntry(key: text, value: coordinates) in clear.entries) {
    test('"$text" is a place', () {
      final typed = readTypedPlace(text);
      expect(typed.problem, isNull);
      expect(typed.point!.coordinates, coordinates);
    });
  }

  const unclear = {
    TypedPlaceProblem.oneNumber: [
      '5',
      '52.51628',
      '-52.51628',
      '52.51628 N',
      '52°30\'58.6"N',
      '52°30\'58,6"N',
      'N 52 30 58',
    ],
    // One number with a fraction, or two whole ones.
    TypedPlaceProblem.commas: [
      '52,13',
      '52,51628',
      '52,51628,13,37770',
      '52,516,13',
      '52.51628, 13,37770',
      '-33,151',
      '52,13 N',
      // Thirteen degrees and 30 minutes, or a fraction of 52?
      '52,13 30',
      '-52,5 13',
      '52,5 13.4',
      '52,516.13,377',
    ],
    TypedPlaceProblem.latitude: [
      '90.00001, 13',
      '151.21530, -33.85678',
      '-91, 0',
      '90°0\'0.1"N 13°0\'0"E',
      '5251628, 1337770',
    ],
    TypedPlaceProblem.longitude: ['52, 180.00001', '52, -181', '52 N 200 W'],
    TypedPlaceProblem.minutes: [
      '52°60\'00"N 13°22\'39"E',
      '52°30\'60"N 13°22\'39"E',
      '52 30 58 N 13 99 39 E',
    ],
    TypedPlaceProblem.directions: [
      '52.51628 N, 13.37770',
      '52.51628, 13.37770 E',
      'N 52.51628 13.37770',
      '52.51628 N 13.37770 N',
      '52.51628 E 13.37770 W',
      '-33.85678 S 151.21530 E',
      '52.51628 N -13.37770 E',
      // No exponent, but a letter without its partner.
      '1e1, 5',
    ],
    TypedPlaceProblem.link: [
      'https://maps.example.test/@52.51628,13.37770',
      'maps.example.test/52.51628,13.37770',
      'www.example.test',
      'https://example.test/?q=52.51628,13.37770',
    ],
    TypedPlaceProblem.unclear: [
      'Berlin',
      'Pier 7',
      'S',
      'O',
      '-',
      ',',
      '°',
      '52 13',
      // Degrees and minutes, or two numbers?
      '52 30.5',
      '52° 30',
      '52.51628 - 13.37770',
      '52.51628-13.37770',
      '52.51628 \u2013 13.37770',
      '52.51628, 13.37770, 35',
      '52.51628 13.37770 35',
      '52, 13; 14',
      '52.51.628, 13.37',
      '52., 13.',
      '.5, .5',
      '0x10, 5',
      '--52, 13',
      '52.5°30\'N 13°22\'E',
      '52°30.5\'58"N 13°22\'39"E',
      '52"30\' 13"22\'',
      '\uFF15\uFF12, \uFF11\uFF13',
      '\u0665\u0662, \u0661\u0663',
      'NaN, NaN',
      'geo:',
      'geo:91,0',
      'geo:52,51628,13,37770',
      'geo:52.5,13.4;crs=moon',
      'geo:0,0?q=52.51628,13.37770',
      'CFG8+HJ',
      // Half a degree in the form of receivers, not thirty.
      '0030.50N 00012.34W',
      '-0030.50, 0012.34',
      '000059N 0000740W',
      '+52.51628+13.37770',
      '-33.85678-151.21530',
      '52, 5 N 13, 4 E',
      '52. 5, 13. 4',
      '52:30:59 13:22:40',
      'N 52.51628 13.37770 E',
      '(52.51628, 13.37770)',
      '[13.37770, 52.51628]',
      '52.51628 / 13.37770',
      '52.51628\u00AD, 13.37770',
      '52.51628 \uFF0D13.37770',
      '52.5\u200B13.4',
      '52° N 30′ 13° E',
    ],
  };
  for (final MapEntry(key: problem, value: texts) in unclear.entries) {
    for (final text in texts) {
      test('"$text" is refused: ${problem.name}', () {
        expect(readTypedPlace(text), (point: null, problem: problem));
        expect(readTypedPlace(text, oIsEast: true).point, isNull);
      });
    }
  }

  test('any way of writing gives the same place on its own side', () {
    final random = Random(21);
    for (var i = 0; i < 3000; i++) {
      final south = random.nextBool();
      final west = random.nextBool();
      // In thousandths of a second, so that every form can say it.
      final north = random.nextInt(90 * 3600000);
      final east = random.nextInt(180 * 3600000);
      double value(int parts, {required bool isNegative}) =>
          parts / 3600000 * (isNegative ? -1 : 1);
      String decimal(int parts, {int minutes = 0}) => minutes == 0
          ? (parts / 3600000).toStringAsFixed(9)
          : '${parts ~/ 3600000}° '
                '${(parts % 3600000 / 60000).toStringAsFixed(7)}\'';
      String seconds(int parts) =>
          '${parts ~/ 3600000}° ${parts ~/ 60000 % 60}\' '
          '${(parts % 60000 / 1000).toStringAsFixed(3)}"';
      final forms = {
        for (final (a, b) in [
          (decimal(north), decimal(east)),
          (seconds(north), seconds(east)),
          if (north % 3600000 < 3599999 && east % 3600000 < 3599999)
            (decimal(north, minutes: 1), decimal(east, minutes: 1)),
        ]) ...{
          for (final between in [', ', ' ', '; ', ' ; ', '\u00A0', '\n'])
            '${south ? '-' : ''}$a$between${west ? '-' : ''}$b',
          for (final between in [', ', ' ', '']) ...{
            '$a${south ? 'S' : 'N'}$between$b${west ? 'W' : 'E'}',
            '${west ? 'w' : 'e'} $b$between${south ? 's' : 'n'} $a',
          },
        },
      };
      for (final form in {
        ...forms,
        for (final form in forms)
          // A comma in the numbers, and nothing that looks like it between them.
          if (!form.contains(',')) form.replaceAll('.', ','),
      }) {
        final typed = readTypedPlace(form);
        expect(typed.problem, isNull, reason: form);
        expect(
          typed.point!.latitude,
          closeTo(value(north, isNegative: south), 1e-6),
          reason: form,
        );
        expect(
          typed.point!.longitude,
          closeTo(value(east, isNegative: west), 1e-6),
          reason: form,
        );
      }
    }
  });

  test('O is east only where people write it so', () {
    for (final text in [
      '52.51628 N, 13.37770 O',
      'N 52,51628 O 13,37770',
      '52°30\'58.6"N 13°22\'39.7"O',
    ]) {
      expect(readTypedPlace(text), (
        point: null,
        problem: TypedPlaceProblem.letterO,
      ));
      expect(readTypedPlace(text, oIsEast: true).point!.longitude, isPositive);
    }
  });

  test('how near an address says it is stays with it', () {
    expect(readTypedPlace('geo:52.5,13.4;u=35').point!.accuracy, 35);
    expect(readTypedPlace('52.5, 13.4').point!.accuracy, isNull);
  });

  test('nothing is neither a place nor a problem', () {
    for (final text in ['', ' ', '\n', '\u200B']) {
      expect(readTypedPlace(text), (point: null, problem: null));
    }
  });

  test('what is much too long ends at once', () {
    final clock = Stopwatch()..start();
    for (final piece in ['5', '5 ', "5'", '5,', 'N', '-', ' ', '\u200B']) {
      expect(
        readTypedPlace(piece * 1000000).problem,
        TypedPlaceProblem.unclear,
      );
      readTypedPlace(piece * 99);
    }
    expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('what is shown can be typed in again', () {
    for (final shown in [gate, opera, statue, christ]) {
      expect(readTypedPlace(shown).point!.coordinates, shown);
    }
    final area = readTypedPlace(gate).point!.area;
    expect(readTypedPlace(area.coordinates).point!.area, area);
    expect(readTypedPlace(area.uri).point, area);
  });
}
