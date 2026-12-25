// SPDX-License-Identifier: AGPL-3.0-or-later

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

  /// Both numbers for people, to about a metre. The same in every language, so
  /// that it can be typed in elsewhere.
  String get coordinates => '${_short(latitude)}, ${_short(longitude)}';

  static String _short(double value) {
    final text = value.toStringAsFixed(5);
    return text == '-0.00000' ? '0.00000' : text;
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
