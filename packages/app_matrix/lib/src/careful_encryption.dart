// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';

/// The SDK's encryption, which does not believe every kind of event.
///
/// Servers check who may delete a message or change a chat, but they cannot
/// look into an encrypted event. The SDK treats what comes out of one like any
/// other event, so every member could delete the messages of others here. All
/// its ways to decrypt an event end in the method overridden below.
final class CarefulEncryption extends Encryption {
  CarefulEncryption({required MatrixClient super.client}) : _client = client;

  final MatrixClient _client;

  /// The last step before a message is encrypted: its files are sent first.
  @override
  Future<Map<String, dynamic>> encryptGroupMessagePayload(
    RoomId roomId,
    Map<String, dynamic> payload, {
    String type = EventTypes.Message,
  }) async {
    final room = _client.getRoomById(roomId);
    // The SDK would give it back as it is. Without its files it is refused.
    if (room != null && room.encrypted) {
      _client.requireSendable(room);
      payload = await _client.files.complete(room, payload, isEncrypted: true);
    }
    return super.encryptGroupMessagePayload(roomId, payload, type: type);
  }

  @override
  Event decryptRoomEventSync(Event event) {
    final Event opened;
    try {
      opened = super.decryptRoomEventSync(event);
    } catch (_) {
      return event; // not an event inside
    }
    // It stays what it was: an event that cannot be read.
    return _isForServers(opened) ? event : opened;
  }

  /// Whether servers have to check it, so that it is never encrypted.
  static bool _isForServers(Event event) =>
      event.originalSource != null &&
      (event.stateKey != null ||
          event.type.startsWith('m.room.') &&
              event.type != EventTypes.Message &&
              event.type != EventTypes.Encrypted);
}
