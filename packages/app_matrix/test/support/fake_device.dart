// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:vodozemac/vodozemac.dart';

import 'fake_server.dart';

/// A cross-signing key as a server lists it. Real ones have one [usage].
Map<String, Object?> crossSigningKey(
  String user,
  PkSigning key,
  List<String> usage, {
  PkSigning? signedBy,
}) => _signed(
  {
    'user_id': user,
    'usage': usage,
    'keys': {'ed25519:${key.publicKey.toBase64()}': key.publicKey.toBase64()},
  },
  user,
  {
    if (signedBy != null)
      signedBy.publicKey.toBase64(): (text) => signedBy.sign(text).toBase64(),
  },
);

/// Adds what each signer makes of [json], by the ID of its key.
Map<String, Object?> _signed(
  Map<String, Object?> json,
  String user,
  Map<String, String Function(String)> signers,
) {
  final text = jsonEncode(sorted(json));
  return {
    ...json,
    'signatures': {
      user: {
        for (final MapEntry(key: id, value: sign) in signers.entries)
          'ed25519:$id': sign(text),
      },
    },
  };
}

/// Matrix signs JSON with sorted keys.
Object? sorted(Object? json) => json is Map<String, Object?>
    ? {for (final key in json.keys.toList()..sort()) key: sorted(json[key])}
    : json;

/// The key of [group] in the format of a backup.
String exportOf(GroupSession group) =>
    group.toInbound().exportAtFirstKnownIndex();

/// Somebody's device with real keys, which a server may show to anyone.
final class FakeDevice {
  FakeDevice(this.user, this.id);

  final String user;
  final String id;
  final _account = Account();

  String get _identityKey => _account.identityKeys.curve25519.toBase64();
  String get _fingerprint => _account.identityKeys.ed25519.toBase64();
  String _sign(String text) => _account.sign(text).toBase64();

  Map<String, Object?> keys({PkSigning? signedBy}) => _signed(
    {
      'user_id': user,
      'device_id': id,
      'algorithms': ['m.olm.v1.curve25519-aes-sha2', 'm.megolm.v1.aes-sha2'],
      'keys': {'curve25519:$id': _identityKey, 'ed25519:$id': _fingerprint},
    },
    user,
    {
      id: _sign,
      if (signedBy != null)
        signedBy.publicKey.toBase64(): (text) => signedBy.sign(text).toBase64(),
    },
  );

  /// The answer to a request for a one-time key, given out for [listedAs].
  Map<String, Object?> claim({String? listedAs}) {
    _account.generateOneTimeKeys(1);
    final key = _account.oneTimeKeys.values.first.toBase64();
    _account.markKeysAsPublished();
    final owner = listedAs ?? user;
    return {
      'one_time_keys': {
        owner: {
          id: {
            'signed_curve25519:AAAAAQ': _signed(
              {'key': key},
              owner,
              {id: _sign},
            ),
          },
        },
      },
    };
  }

  /// Gives the keys of a session for [chat] to the account at [server]: of a
  /// new one, or passed on from [relayed].
  SharedSession shareSession(
    FakeServer server, {
    String chat = roomId,
    SharedSession? relayed,
  }) {
    final uploads = [
      for (final call in server.called('/keys/upload')) call.body,
    ];
    final receiver =
        (uploads.map((u) => u['device_keys']).nonNulls.first
                as Map<String, Object?>)['keys']!
            as Map<String, Object?>;
    final oneTimeKeys = uploads
        .map((u) => u['one_time_keys'] as Map<String, Object?>?)
        .firstWhere((keys) => keys?.isNotEmpty ?? false)!;
    final receiverKey = receiver['curve25519:FAKEDEVICE']! as String;
    final group = relayed?._group ?? GroupSession();
    final message = _account
        .createOutboundSession(
          identityKey: Curve25519PublicKey.fromBase64(receiverKey),
          oneTimeKey: Curve25519PublicKey.fromBase64(
            (oneTimeKeys.values.elementAt(_used++)!
                    as Map<String, Object?>)['key']!
                as String,
          ),
        )
        .encrypt(
          jsonEncode({
            'type': 'm.room_key',
            'sender': user,
            'recipient': userId,
            'recipient_keys': {'ed25519': receiver['ed25519:FAKEDEVICE']},
            'keys': {'ed25519': _fingerprint},
            'content': {
              'algorithm': 'm.megolm.v1.aes-sha2',
              'room_id': chat,
              'session_id': group.sessionId,
              'session_key': group.sessionKey,
            },
          }),
        );
    server.push({
      'to_device': {
        'events': [
          {
            'type': 'm.room.encrypted',
            'sender': user,
            'content': {
              'algorithm': 'm.olm.v1.curve25519-aes-sha2',
              'sender_key': _identityKey,
              'ciphertext': {
                receiverKey: {
                  'type': message.messageType,
                  'body': message.ciphertext,
                },
              },
            },
          },
        ],
      },
    });
    return SharedSession._(group, _identityKey, id);
  }

  static var _used = 0;
}

final class SharedSession {
  SharedSession._(this._group, this._senderKey, this._device);

  final GroupSession _group;
  final String _senderKey;
  final String _device;

  /// [body] as an encrypted event that claims to be from [sender].
  Map<String, Object?> message(String body, {required String sender}) =>
      event('m.room.encrypted', {
        'algorithm': 'm.megolm.v1.aes-sha2',
        'session_id': _group.sessionId,
        'sender_key': _senderKey,
        'device_id': _device,
        'ciphertext': _group.encrypt(
          jsonEncode({
            'type': 'm.room.message',
            'room_id': roomId,
            'content': {'msgtype': 'm.text', 'body': body},
          }),
        ),
      }, sender: sender);
}
