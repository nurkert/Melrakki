// SPDX-License-Identifier: AGPL-3.0-or-later
import 'geo_point.dart';

/// Why a text is not clearly one place. Each has a sentence that helps.
enum TypedPlaceProblem {
  /// Only north and south, or only east and west.
  oneNumber,

  /// A comma could stand inside a number or between the two.
  commas,

  /// Beyond a pole. Often the two numbers are the wrong way round.
  latitude,
  longitude,

  /// 60 minutes or seconds are the next degree or minute.
  minutes,

  /// One letter alone, two for the same axis, or a letter and a sign.
  directions,

  /// East in German, west in French, Italian and Spanish.
  letterO,

  /// The address of a web page. None is opened or read.
  link,

  /// Everything else.
  unclear,
}

/// What somebody typed as a place. Without both, nothing was typed.
typedef TypedPlace = ({GeoPoint? point, TypedPlaceProblem? problem});

/// Reads coordinates the way people write and copy them: with a point or a
/// comma, in degrees with minutes and seconds, with a sign or a letter, or as an
/// address that begins with `geo:`.
///
/// Nothing is guessed. What can be read in two ways is a problem, not the more
/// likely one of them. With [oIsEast] the letter O means east, as in German.
TypedPlace readTypedPlace(String text, {bool oIsEast = false}) {
  if (text.length > _longest) return _problem(TypedPlaceProblem.unclear);
  final typed = _plain(text);
  if (typed.isEmpty) return (point: null, problem: null);
  if (typed.toLowerCase().startsWith('geo:')) {
    // Maps on Android add how near they were.
    final point = GeoPoint.tryParse(typed.replaceFirst(_zoom, ''));
    return point == null
        ? _problem(TypedPlaceProblem.unclear)
        : (point: point, problem: null);
  }
  if (_address.hasMatch(typed)) return _problem(TypedPlaceProblem.link);
  if (_packed.hasMatch(typed)) return _problem(TypedPlaceProblem.unclear);

  final upper = typed.toUpperCase();
  final withPoint = _pairIn(_partsOf(upper, '.'));
  final commas = _partsOf(upper, ',');
  final withComma = _pairIn(commas);
  // "52,13" is a pair for one reader and a single number for another.
  if (withPoint != null &&
      (_angleOf(commas) != null ||
          withComma != null && withComma != withPoint)) {
    return _problem(TypedPlaceProblem.commas);
  }
  if (_oneFraction.hasMatch(typed)) return _problem(TypedPlaceProblem.commas);
  final pair = withPoint ?? withComma;
  if (pair != null) return _pointOf(pair, oIsEast: oIsEast);
  if (_angleOf(_partsOf(upper, '.')) != null || _angleOf(commas) != null) {
    return _problem(TypedPlaceProblem.oneNumber);
  }
  if (!_isWritten.hasMatch(upper)) return _problem(TypedPlaceProblem.unclear);
  return _problem(
    upper.contains(_letter) && _letter.allMatches(upper).length != 2
        ? TypedPlaceProblem.directions
        : upper.contains(RegExp(r'\d,\d'))
        ? TypedPlaceProblem.commas
        : TypedPlaceProblem.unclear,
  );
}

/// Longer than any honest way to write two numbers.
const _longest = 200;

TypedPlace _problem(TypedPlaceProblem problem) =>
    (point: null, problem: problem);

final _zoom = RegExp(r'\?z=\d{1,2}(\.\d+)?$', caseSensitive: false);
final _address = RegExp(
  r'://|\bwww\.|\p{L}{2}\.\p{L}{2}',
  unicode: true,
  caseSensitive: false,
);
final _letter = RegExp('[NSEWO]');

/// Something with a number, and nothing that has no place in one.
final _isWritten = RegExp('^(?=.*\\d)[-+\\d.,; \u00B0\'"NSEWO]*\$');

/// Degrees and minutes without anything between them, as receivers write them:
/// "00030.5" is half a degree and not thirty.
final _packed = RegExp(r'(?<![\d.,])0\d{3}');

/// "52,13 30" is one comma between two numbers, the second with minutes, or one
/// inside the first.
final _oneFraction = RegExp(r'^[-+]?\d+,\d+ \d+$');

final _commasInRow = RegExp(r'\d,\d+,\d');

/// With one kind of each sign, and without characters that nobody sees, which
/// copied texts often carry.
String _plain(String text) => text
    .replaceAll(RegExp('[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]'), '')
    .replaceAll('\u2212', '-')
    .replaceAll(RegExp('[\u00BA\u02DA]'), '\u00B0')
    .replaceAll(RegExp('[\u2032\u2019\u2018\u00B4`]'), "'")
    .replaceAll(RegExp("[\u2033\u201C\u201D\u201E]|''"), '"')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

enum _Kind { number, unit, letter, sign, between }

typedef _Part = ({_Kind kind, String text, bool afterSpace});

/// Cuts [text] into numbers and what stands around them, with [mark] before a
/// fraction. Empty if something else is in it, or if it is not clear which comma
/// belongs to a number: "52,516,13".
List<_Part> _partsOf(String text, String mark) {
  if (mark == ',' && _commasInRow.hasMatch(text)) return const [];
  final number = RegExp('\\d{1,9}(?:\\$mark\\d{1,20})?(?!\\d)');
  final parts = <_Part>[];
  var at = 0;
  while (at < text.length) {
    final afterSpace = text[at] == ' ';
    if (afterSpace) at++;
    final sign = text[at];
    final digits = number.matchAsPrefix(text, at)?[0];
    final kind = digits != null
        ? _Kind.number
        : switch (sign) {
            '\u00B0' || "'" || '"' => _Kind.unit,
            '-' || '+' => _Kind.sign,
            ',' || ';' => _Kind.between,
            _ when _letter.hasMatch(sign) => _Kind.letter,
            _ => null,
          };
    if (kind == null) return const [];
    parts.add((kind: kind, text: digits ?? sign, afterSpace: afterSpace));
    at += (digits ?? sign).length;
  }
  return parts;
}

/// One of the two numbers, as it was written. Its degrees are never negative.
typedef _Angle = ({
  String? letter,
  String? sign,
  double degrees,
  double minutes,
  double seconds,
});

/// The first and the second number. Null if there are not exactly two, or if it
/// is not clear where the second one begins.
(_Angle, _Angle)? _pairIn(List<_Part> parts) {
  bool isA(int i, _Kind kind) => i < parts.length && parts[i].kind == kind;
  final between = [
    for (var i = 0; i < parts.length; i++)
      if (isA(i, _Kind.between)) i,
  ];
  if (between.length > 1) return null;
  if (between.length == 1) {
    final first = _angleOf(parts.sublist(0, between.single));
    final second = _angleOf(parts.sublist(between.single + 1));
    return first == null || second == null ? null : (first, second);
  }
  // Without a comma something has to say that the second one begins: a letter,
  // a second sign for degrees, or nothing but two numbers.
  final letters = [
    for (var i = 0; i < parts.length; i++)
      if (isA(i, _Kind.letter)) i,
  ];
  final int start;
  if (letters.isNotEmpty) {
    start = letters.first > 0
        ? letters.first + 1
        : letters.length < 2
        ? 0
        : letters[1];
  } else {
    final degrees = [
      for (var i = 0; i < parts.length; i++)
        if (parts[i].text == '\u00B0') i,
    ];
    final numbers = [
      for (var i = 0; i < parts.length; i++)
        if (isA(i, _Kind.number)) i,
    ];
    if (degrees.length != 2 && (degrees.isNotEmpty || numbers.length != 2)) {
      return null;
    }
    final number = degrees.length == 2 ? degrees[1] - 1 : numbers[1];
    final hasSign = number > 0 && isA(number - 1, _Kind.sign);
    start = hasSign ? number - 1 : number;
    if (start <= 0 || !parts[start].afterSpace) return null;
    // "52 30" can be degrees and minutes of one number.
    if (degrees.isEmpty && !hasSign && !parts[numbers[0]].text.hasFraction) {
      return null;
    }
  }
  if (start == 0 || start >= parts.length) return null;
  final first = _angleOf(parts.sublist(0, start));
  final second = _angleOf(parts.sublist(start));
  return first == null || second == null ? null : (first, second);
}

/// The one number that [parts] are. Null if they are something else.
_Angle? _angleOf(List<_Part> parts) {
  final rest = [...parts];
  String? take(_Kind kind, [String? text]) =>
      rest.isNotEmpty &&
          rest.first.kind == kind &&
          (text == null || rest.first.text == text)
      ? rest.removeAt(0).text
      : null;

  final before = take(_Kind.letter);
  final sign = take(_Kind.sign);
  // "52.5 - 13.4" has a dash between two numbers.
  if (sign != null && rest.isNotEmpty && rest.first.afterSpace) return null;
  final numbers = <String>[];
  var isMarked = true;
  for (final unit in const ['\u00B0', "'", '"']) {
    final number = take(_Kind.number);
    if (number == null) break;
    // Only the last one can have a fraction.
    if (numbers.isNotEmpty && numbers.last.hasFraction) return null;
    numbers.add(number);
    final hasUnit = take(_Kind.unit, unit) != null;
    isMarked &= hasUnit;
  }
  final after = take(_Kind.letter);
  if (rest.isNotEmpty || numbers.isEmpty || before != null && after != null) {
    return null;
  }
  final letter = before ?? after;
  if (numbers.length > 1 && !isMarked && letter == null) return null;
  double at(int i) =>
      i < numbers.length ? double.parse(numbers[i].replaceFirst(',', '.')) : 0;
  return (
    letter: letter,
    sign: sign,
    degrees: at(0),
    minutes: at(1),
    seconds: at(2),
  );
}

extension on String {
  bool get hasFraction => contains('.') || contains(',');
}

TypedPlace _pointOf((_Angle, _Angle) pair, {required bool oIsEast}) {
  final (first, second) = pair;
  final letters = [?first.letter, ?second.letter];
  final hasSign = first.sign != null || second.sign != null;
  if (letters.length == 1 || letters.isNotEmpty && hasSign) {
    return _problem(TypedPlaceProblem.directions);
  }
  if (letters.contains('O') && !oIsEast) {
    return _problem(TypedPlaceProblem.letterO);
  }
  bool isNorthOrSouth(_Angle angle) => 'NS'.contains(angle.letter!);
  final isTurned = letters.isNotEmpty && !isNorthOrSouth(first);
  if (letters.isNotEmpty && isNorthOrSouth(second) != isTurned) {
    return _problem(TypedPlaceProblem.directions);
  }
  if ([first, second].any((a) => a.minutes >= 60 || a.seconds >= 60)) {
    return _problem(TypedPlaceProblem.minutes);
  }
  double valueOf(_Angle angle) {
    final value = angle.degrees + angle.minutes / 60 + angle.seconds / 3600;
    final isNegative =
        angle.sign == '-' || angle.letter == 'S' || angle.letter == 'W';
    // Without the sign of a zero, which would make two texts of one point.
    return isNegative && value != 0 ? -value : value;
  }

  final latitude = valueOf(isTurned ? second : first);
  final longitude = valueOf(isTurned ? first : second);
  if (latitude.abs() > 90) return _problem(TypedPlaceProblem.latitude);
  if (longitude.abs() > 180) return _problem(TypedPlaceProblem.longitude);
  return (point: GeoPoint(latitude, longitude), problem: null);
}
