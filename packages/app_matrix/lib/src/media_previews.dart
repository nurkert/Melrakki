// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:matrix/matrix.dart';

/// The key of the setting, and the one that apps wrote before it was accepted
/// (MSC4278).
const _keys = [
  'm.media_preview_config',
  'io.element.msc4278.media_preview_config',
];

/// Whether the account lets pictures of others appear in [room] without a
/// click. What the user has set for the room counts before what is set for all.
/// A value that is not known here forbids it.
bool allowsPreviews(Room room) => switch (_valueIn(room.roomAccountData) ??
    _valueIn(room.client.accountData)) {
  null || 'on' => true,
  'private' => !_isPublic(room),
  _ => false,
};

Object? _valueIn(Map<String, BasicEvent> data) => _keys
    .map((key) => data[key]?.content['media_previews'])
    .nonNulls
    .firstOrNull;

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
