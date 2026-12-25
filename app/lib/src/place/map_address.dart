// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';

/// Where a map of [point] opens on this system, and who shows it. Without a name
/// it is the app that somebody has chosen for maps.
///
/// The address is made from the two numbers as they are shown, and from nothing
/// else: neither the words nor further digits of the sender are in it.
({Uri address, String? map}) mapOf(GeoPoint point) {
  final [north, east] = point.coordinates.split(', ');
  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.macOS => (
      address: Uri.parse(
        'https://maps.apple.com/?ll=$north,$east&q=$north,$east',
      ),
      map: 'Apple Maps',
    ),
    // The second pair sets a mark there.
    TargetPlatform.android => (
      address: Uri.parse('geo:$north,$east?q=$north,$east'),
      map: null,
    ),
    TargetPlatform.linux ||
    TargetPlatform.windows ||
    TargetPlatform.fuchsia => (
      address: Uri.parse(
        'https://www.openstreetmap.org/?mlat=$north&mlon=$east'
        '#map=${(point.accuracy ?? 0) < 1000 ? 16 : 13}/$north/$east',
      ),
      map: 'OpenStreetMap',
    ),
  };
}
