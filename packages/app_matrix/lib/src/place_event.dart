// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

/// Somebody shares where they are for a while (MSC3672). The beginning is a
/// state of the room and never encrypted; the places come as events of their
/// own, which are not read.
const livePlaceTypes = {'m.beacon_info', 'org.matrix.msc3672.beacon_info'};

const _longestDescription = 200;

/// A name that has plain coordinates in it: an address, or a number with more
/// digits after the point than a price or a distance has. It would only repeat
/// them. What of a name can be searched is decided in [searchTextOf].
final _coordinates = RegExp(r'geo:|\d[.,]\d{3}', caseSensitive: false);

/// Whether [event] says that the sharing begins. Its end is no message.
bool isLivePlace(Event event) =>
    event.stateKey != null &&
    livePlaceTypes.contains(event.type) &&
    event.content['live'] == true;

bool isPlace(Map<String, Object?> content) =>
    content['msgtype'] == MessageTypes.Location;

/// The place in the [content] of a message. Null if it has none that is on this
/// earth.
PlaceContent? placeIn(Map<String, Object?> content) {
  if (!isPlace(content)) return null;
  // What Element sends (MSC3488), and the form of the specification below it.
  final location = _map(
    content['org.matrix.msc3488.location'] ?? content['m.location'],
  );
  final point = _point(location['uri']) ?? _point(content['geo_uri']);
  if (point == null) return null;
  final description = location['description'];
  final name = description is String
      ? cleanName(description, longest: _longestDescription)
      : '';
  final time = content['org.matrix.msc3488.ts'] ?? content['m.ts'];
  final asset = _map(content['org.matrix.msc3488.asset'] ?? content['m.asset']);
  return PlaceContent(
    point: point,
    description: name.isEmpty || name.contains(_coordinates) ? null : name,
    time: time is int && time > 0 && time < _latest
        ? DateTime.fromMillisecondsSinceEpoch(time, isUtc: true)
        : null,
    // MSC3488 takes a missing one for the sender's own place. Bridges leave it
    // out for both, and that somebody is there must not be claimed for them.
    isOwnPlace: asset['type'] == 'm.self',
  );
}

/// What Element sends for a place that somebody chose, not for where they are.
/// It has nothing but the numbers: no name, no time and no picture.
Map<String, Object?> placeContentFor(GeoPoint point) {
  final words = 'Location ${point.uri}';
  return {
    'msgtype': MessageTypes.Location,
    // For apps and bridges that know no places.
    'body': words,
    'geo_uri': point.uri,
    'org.matrix.msc1767.text': words,
    'org.matrix.msc3488.location': {'uri': point.uri},
    'org.matrix.msc3488.asset': {'type': 'm.pin'},
  };
}

/// The year 9999.
const _latest = 253402300800000;

GeoPoint? _point(Object? uri) => uri is String ? GeoPoint.tryParse(uri) : null;

Map<String, Object?> _map(Object? value) =>
    value is Map<String, Object?> ? value : const {};
