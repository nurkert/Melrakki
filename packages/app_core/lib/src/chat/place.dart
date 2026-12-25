// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'message.dart';

/// One place that somebody sent. Its coordinates belong into the conversation
/// only: not into the list of chats, a quote, a notice or the search.
final class PlaceContent extends MessageContent {
  const PlaceContent({
    required this.point,
    this.description,
    this.time,
    this.isOwnPlace = false,
  });

  final GeoPoint point;

  /// What the sender calls it, on one line. It can be wrong, so it never stands
  /// without the coordinates.
  final String? description;

  /// When somebody was there, as they say.
  final DateTime? time;

  /// Whether the sender says that they were there. Otherwise any place.
  final bool isOwnPlace;

  @override
  bool operator ==(Object other) =>
      other is PlaceContent &&
      other.point == point &&
      other.description == description &&
      other.time == time &&
      other.isOwnPlace == isOwnPlace;

  @override
  int get hashCode => Object.hash(point, description, time, isOwnPlace);
}

/// A place that somebody chose to send. It is any place, and does not claim that
/// somebody is there.
///
/// Whoever wants to send only about where it is gives [GeoPoint.area].
final class NewPlace extends NewContent {
  const NewPlace(this.point);

  final GeoPoint point;
}

/// Somebody began to share where they are for a while. Nothing of it is read or
/// shown but that.
final class LivePlaceContent extends MessageContent {
  const LivePlaceContent();

  @override
  bool get isNews => false;
}
