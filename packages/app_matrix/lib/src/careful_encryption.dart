// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart' show Protection;
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'delayed_events.dart' show WaitingMessage;
import 'link_preview_event.dart';
import 'matrix_client.dart';

/// The SDK's encryption, which does not believe every kind of event.
///
/// Servers check who may delete a message or change a chat, but they cannot
/// look into an encrypted event. The SDK treats what comes out of one like any
/// other event, so every member could delete the messages of others here. All
/// its ways to decrypt an event end in [decryptRoomEventSync].
///
/// At the end of a comparison the other side names the keys that it is about.
/// The SDK takes any of that user's, and signs each. The user has compared one
/// device, so here it is about that one and the identity, and nothing else.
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
      if (type == EventTypes.Message) payload = withPreviewChoice(payload);
    }
    return super.encryptGroupMessagePayload(roomId, payload, type: type);
  }

  static const _comparedKeys = 'm.key.verification.mac';

  @override
  Future<void> handleToDeviceEvent(ToDeviceEvent event) async {
    // The SDK would use a key or a secret before it stores it.
    if (!(_client.limits?.takes(event) ?? true)) return;
    if (event.type == _comparedKeys && _refuses(event.content, null)) return;
    await super.handleToDeviceEvent(event);
  }

  @override
  Future<void> handleEventUpdate(Event event, EventUpdateType type) async {
    if (type != EventUpdateType.history &&
        event.senderId != _client.userID &&
        (event.type == _comparedKeys ||
            event.content['msgtype'] == _comparedKeys) &&
        _refuses(event.content, event.eventId)) {
      return;
    }
    await super.handleEventUpdate(event, type);
  }

  /// Ends the comparison if [content] names other keys than it may.
  bool _refuses(Map<String, dynamic> content, String? eventId) {
    final id = KeyVerification.getTransactionId(content) ?? eventId;
    final request = id == null ? null : keyVerificationManager.getRequest(id);
    if (request == null || request.isDone) return false;
    final keys = _client.userDeviceKeys[request.userId];
    final device = 'ed25519:${request.deviceId}';
    final master = keys?.masterKey?.publicKey;
    if (keys != null && !hasDeviceNamedAsIdentity(keys)) {
      if (content['mac'] case final Map<Object?, Object?> named
          when named[device] is String &&
              named.keys.every(
                (name) =>
                    name == device ||
                    master != null && name == 'ed25519:$master',
              )) {
        return false;
      }
    }
    const code = 'm.key_mismatch';
    unawaited(
      request
          .cancel(code)
          // Here it ends in any case.
          .onError((_, _) => request.cancel(code, true)),
    );
    return true;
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
    if (_isForServers(opened)) return event;
    // A relation counts only outside the encryption. The server knows no other
    // one: it would count the message in another lane than we do, and refuse
    // that it is read there.
    if (event.content['m.relates_to'] == null) {
      opened.content.remove('m.relates_to');
    }
    return opened;
  }

  /// What the encrypted [content] says that waits on the server. Null if it
  /// cannot be read here, or not be believed: only a message of the user from a
  /// confirmed device or with a key from the backup counts, and only with a
  /// number that no message had. Else the server could show an old one as
  /// waiting.
  ///
  /// The function above would note the number for this event, and take the one
  /// that is sent later for a forgery.
  Future<WaitingMessage?> readWaiting(
    Room room,
    Map<String, Object?> content,
  ) async {
    final id = content['session_id'];
    final ciphertext = content['ciphertext'];
    if (content['algorithm'] != AlgorithmTypes.megolmV1AesSha2 ||
        id is! String ||
        ciphertext is! String) {
      return null;
    }
    final session = await keyManager.loadInboundGroupSession(room.id, id);
    final protection = _client.protectionBy(room.id, id, _client.userID!);
    if (protection != Protection.confirmed &&
        protection != Protection.restored) {
      return null;
    }
    final Object? opened;
    try {
      final result = session!.inboundGroupSession!.decrypt(ciphertext);
      if (session.indexes.containsKey('key-${result.messageIndex}')) {
        return null;
      }
      opened = jsonDecode(result.plaintext);
    } catch (_) {
      return null; // for another key, or damaged
    }
    if (opened
        case {
          'type': EventTypes.Message,
          'room_id': final String inside,
          'content': final Map<String, Object?> text,
        }
        when inside == room.id) {
      return (
        content: {...text, 'm.relates_to': ?content['m.relates_to']},
        protection: protection,
      );
    }
    return null;
  }

  /// Whether servers have to check it, so that it is never encrypted.
  static bool _isForServers(Event event) =>
      event.originalSource != null &&
      (event.stateKey != null ||
          event.type.startsWith('m.room.') &&
              event.type != EventTypes.Message &&
              event.type != EventTypes.Encrypted);
}

/// A device chooses its ID itself. With the public key of the identity as its
/// ID, the SDK would take the device for what was compared.
bool hasDeviceNamedAsIdentity(DeviceKeysList keys) =>
    keys.deviceKeys.containsKey(keys.masterKey?.publicKey);
