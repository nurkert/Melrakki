// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:matrix/matrix.dart';

/// The key of the setting, and the one from before it was accepted (MSC4278).
/// Element Web 1.12.36 still writes only the older one.
const previewSettings = {
  'm.media_preview_config',
  'io.element.msc4278.media_preview_config',
};

/// Whether the account lets pictures of others appear in [room] without a
/// click. What the user has set for the room counts before what is set for all.
/// A value that is not known here forbids it, and so does the stricter one if
/// both keys are there: nobody knows which app was used last.
bool allowsPreviews(Room room) {
  var values = _valuesIn(room.roomAccountData);
  if (values.isEmpty) values = _valuesIn(room.client.accountData);
  return values.every(
    (value) => switch (value) {
      'on' => true,
      'private' => !_isPublic(room),
      _ => false,
    },
  );
}

List<Object> _valuesIn(Map<String, BasicEvent> data) => [
  for (final key in previewSettings) ?data[key]?.content['media_previews'],
];

/// Also while nobody has looked yet who may enter, and for a rule that is not
/// known here.
bool _isPublic(Room room) {
  if (room.partial) return true;
  final rule = room.getState(EventTypes.RoomJoinRules)?.content['join_rule'];
  // Without a rule, only the invited may enter.
  return rule != null &&
      !const {
        'invite',
        'knock',
        'restricted',
        'knock_restricted',
        'private',
      }.contains(rule);
}
