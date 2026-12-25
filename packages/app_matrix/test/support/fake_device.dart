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

  /// A session of which nobody has the key yet.
  SharedSession newSession() =>
      SharedSession._(GroupSession(), _identityKey, id);

  /// Gives the keys of a new session for [chat] to the account at [server].
  SharedSession shareSession(FakeServer server, {String chat = roomId}) {
    final session = newSession();
    share(session, server, chat: chat);
    return session;
  }

  void share(SharedSession session, FakeServer server, {String chat = roomId}) {
    send(server, 'm.room_key', {
      'algorithm': 'm.megolm.v1.aes-sha2',
      'room_id': chat,
      'session_id': session._group.sessionId,
      'session_key': session._key,
    });
  }

  /// Tells the account at [server] something that nobody else can read.
  void send(FakeServer server, String type, Map<String, Object?> content) {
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
    final used = _used[server] ?? 0;
    _used[server] = used + 1;
    final message = _account
        .createOutboundSession(
          identityKey: Curve25519PublicKey.fromBase64(receiverKey),
          oneTimeKey: Curve25519PublicKey.fromBase64(
            (oneTimeKeys.values.elementAt(used)!
                    as Map<String, Object?>)['key']!
                as String,
          ),
        )
        .encrypt(
          jsonEncode({
            'type': type,
            'sender': user,
            'recipient': userId,
            'recipient_keys': {'ed25519': receiver['ed25519:FAKEDEVICE']},
            'keys': {'ed25519': _fingerprint},
            'content': content,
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
  }

  /// How many one-time keys of the account at a server are gone.
  static final _used = Expando<int>();
}

final class SharedSession {
  SharedSession._(this._group, this._senderKey, this._device)
    : _key = _group.sessionKey;

  String get id => _group.sessionId;

  /// Its key as a backup has it, from the next message on.
  String get exported => exportOf(_group);

  final GroupSession _group;

  /// Opens all messages. Later the session gives out only a key for new ones.
  final String _key;
  final String _senderKey;
  final String _device;

  /// [body] as an encrypted event that claims to be from [sender]. With
  /// [replaces] it is an edit of that message.
  Map<String, Object?> message(
    String body, {
    required String sender,
    Object? replaces,
  }) => hide(
    'm.room.message',
    {
      'msgtype': 'm.text',
      'body': body,
      if (replaces != null)
        'm.new_content': {'msgtype': 'm.text', 'body': body},
    },
    sender: sender,
    relation: replaces == null
        ? null
        : {'rel_type': 'm.replace', 'event_id': replaces},
  );

  /// An encrypted event with one of any [type] inside.
  Map<String, Object?> hide(
    String type,
    Object? content, {
    required String sender,
    Map<String, Object?>? relation,
    String? stateKey,
  }) => event(
    'm.room.encrypted',
    {
      'algorithm': 'm.megolm.v1.aes-sha2',
      'session_id': _group.sessionId,
      'sender_key': _senderKey,
      'device_id': _device,
      'ciphertext': _group.encrypt(
        jsonEncode({'type': type, 'room_id': roomId, 'content': content}),
      ),
      'm.relates_to': ?relation,
    },
    sender: sender,
    stateKey: stateKey,
  );
}
