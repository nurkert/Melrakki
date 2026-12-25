// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';

/// Places in words.
extension PlaceTexts on AppLocalizations {
  /// Kept in its order: numbers with a sign would be turned in Arabic, for
  /// example.
  String placeCoordinates(GeoPoint point) => '\u2066${point.coordinates}\u2069';

  /// Null if nobody said, or if it says nothing.
  String? placeAccuracy(GeoPoint point) => switch (point.accuracy) {
    final metres? when metres > 0 => placeWithin(_distance(metres)),
    _ => null,
  };

  /// Never less than it is.
  String _distance(double metres) {
    final isNear = metres.ceil() < 1000;
    final value = isNear ? metres.ceil() : (metres / 100).ceil() / 10;
    final number = NumberFormat.decimalPattern(localeName);
    return '${number.format(value)}\u00a0${isNear ? 'm' : 'km'}';
  }

  /// What was typed, and what to do about it.
  String placeProblem(TypedPlaceProblem problem) => switch (problem) {
    TypedPlaceProblem.oneNumber => placeOneNumber,
    TypedPlaceProblem.commas => placeCommas,
    TypedPlaceProblem.latitude => placeLatitude,
    TypedPlaceProblem.longitude => placeLongitude,
    TypedPlaceProblem.minutes => placeMinutes,
    TypedPlaceProblem.directions => placeDirections,
    TypedPlaceProblem.letterO => placeLetterO,
    TypedPlaceProblem.link => placeLink,
    TypedPlaceProblem.unclear => placeUnclear(placeExample, _exampleInDegrees),
  };
}

/// The Brandenburg Gate.
const placeExample = '\u206652.51628, 13.37770\u2069';
const _exampleInDegrees = '\u206652°30′59″N 13°22′40″E\u2069';

/// When somebody was where they say, if that is clearly before they wrote it.
/// Otherwise the time of the message says enough, and a time after it is wrong.
/// Of a place where nobody claims to be it says nothing.
DateTime? timeOfPlace(Message message, PlaceContent place) =>
    switch (place.time) {
      final time?
          when place.isOwnPlace &&
              message.time.difference(time) >= _noticeable =>
        time,
      _ => null,
    };

const _noticeable = Duration(minutes: 5);
