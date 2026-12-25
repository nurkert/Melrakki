// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

/// A point on the earth, as in the addresses that begin with `geo:` (RFC 5870).
final class GeoPoint {
  const GeoPoint(this.latitude, this.longitude, {this.accuracy});

  /// More than any honest address has.
  static const _longest = 200;

  /// Half way around the earth and a bit more. Beyond it says nothing.
  static const _worstAccuracy = 40 * 1000 * 1000;

  static final _number = RegExp(r'^-?\d{1,20}(\.\d{1,30})?$');

  /// From -90 to 90.
  final double latitude;

  /// From -180 to 180.
  final double longitude;

  /// How far off it may be, in metres. Null if nobody said.
  final double? accuracy;

  /// Null for everything that is not exactly one point on this earth. The
  /// height and unknown parameters are left out.
  static GeoPoint? tryParse(String text) {
    if (text.length > _longest) return null;
    if (!text.toLowerCase().startsWith('geo:')) return null;
    final [place, ...parameters] = text.substring(4).split(';');
    final numbers = place.split(',');
    if (numbers.length < 2 || numbers.length > 3) return null;
    if (!numbers.every(_number.hasMatch)) return null;
    final latitude = double.parse(numbers[0]);
    final longitude = double.parse(numbers[1]);
    if (latitude.abs() > 90 || longitude.abs() > 180) return null;
    double? accuracy;
    for (final parameter in parameters) {
      final [name, ...values] = parameter.toLowerCase().split('=');
      final value = values.join('=');
      // Numbers of another system would be another place.
      if (name == 'crs' && value != 'wgs84') return null;
      if (name == 'u' && accuracy == null && _number.hasMatch(value)) {
        final metres = double.parse(value);
        if (metres >= 0 && metres <= _worstAccuracy) accuracy = metres;
      }
    }
    // Without the sign of a zero, which would make two texts of one point.
    return GeoPoint(latitude + 0.0, longitude + 0.0, accuracy: accuracy);
  }

  /// How far off [area] is at least said to be, in metres.
  static const _areaAccuracy = 1000.0;

  /// The most that rounding to hundredths moves a point: from a corner of its
  /// field at the equator to the middle, and a bit more.
  static const _areaShift = 800.0;

  /// Only about where it is, to about a kilometre. Every point of the same
  /// small field gives the same one. A random shift would not: over several
  /// messages it averages out.
  ///
  /// What it says about how far off it is stays true for a point that was not
  /// exact itself, in whole kilometres.
  GeoPoint get area {
    final east = _toHundredth(longitude);
    return GeoPoint(
      _toHundredth(latitude),
      // The same line as 180.
      east == -180 ? 180 : east,
      accuracy: _isArea
          ? accuracy
          : math.max(
              _areaAccuracy,
              (((accuracy ?? 0) + _areaShift) / 1000).ceil() * 1000,
            ),
    );
  }

  static double _toHundredth(double value) =>
      double.parse(value.toStringAsFixed(2)) + 0.0;

  bool get _isArea =>
      (accuracy ?? 0) >= _areaAccuracy &&
      latitude == _toHundredth(latitude) &&
      longitude == _toHundredth(longitude);

  /// Both numbers for people, to about a metre, and those of an [area] without
  /// digits that would claim more. The same in every language, so that it can
  /// be typed in elsewhere.
  String get coordinates => '$_latitude, $_longitude';

  /// The address that leaves this device. It says no more than [coordinates]
  /// and how far off they may be, in whole metres.
  String get uri => [
    'geo:$_latitude,$_longitude',
    if (accuracy case final metres?) 'u=${metres.ceil()}',
  ].join(';');

  String get _latitude => _short(latitude);
  String get _longitude => _short(longitude);

  String _short(double value) {
    final text = value.toStringAsFixed(_isArea ? 2 : 5);
    // A minus before nothing but zeros.
    return double.parse(text) == 0 ? text.replaceFirst('-', '') : text;
  }

  @override
  bool operator ==(Object other) =>
      other is GeoPoint &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.accuracy == accuracy;

  @override
  int get hashCode => Object.hash(latitude, longitude, accuracy);

  /// Without the numbers: a place must not get into a log.
  @override
  String toString() => 'GeoPoint';
}
