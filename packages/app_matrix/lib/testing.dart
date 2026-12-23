// SPDX-License-Identifier: AGPL-3.0-or-later

/// Somebody to talk to in tests of the app, which may not use the SDK itself.
/// The app must not import this: it accepts servers without a certificate.
library;

import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'src/matrix_account.dart' show OpenDatabase;

/// Another person with another app: the SDK as it is, on a local server.
final class TestPerson {
  TestPerson._(this._client);

  static Future<TestPerson> signIn({
    required Uri server,
    required String user,
    required String password,
    required OpenDatabase openDatabase,
  }) async {
    final client = Client(
      'other',
      database: await MatrixSdkDatabase.init(
        'other',
        database: await openDatabase('other'),
      ),
    );
    final identifier = AuthenticationUserIdentifier(user: user);
    client.onUiaRequest.stream
        .where((request) => request.state == UiaRequestState.waitForUser)
        .listen(
          (request) => request.completeStage(
            AuthenticationPassword(
              session: request.session,
              password: password,
              identifier: identifier,
            ),
          ),
        );
    await client.checkHomeserver(server, checkWellKnown: false);
    await client.login(
      LoginType.mLoginPassword,
      identifier: identifier,
      password: password,
    );
    // The app gives message keys only to confirmed devices.
    await client.initCryptoIdentity();
    return TestPerson._(client);
  }

  final Client _client;
  Timeline? _timeline;

  /// Accepts the first invitation. False if there is none yet.
  Future<bool> join() async {
    final room = _client.rooms.firstOrNull;
    if (room == null) return false;
    await room.join();
    _timeline = await room.getTimeline();
    return true;
  }

  Future<void> send(String text) => _timeline!.room.sendTextEvent(text);

  /// Everything that could be decrypted, newest first.
  List<String> get texts => [
    for (final event in _timeline!.events)
      if (event.messageType == MessageTypes.Text) event.body,
  ];

  /// The text that [text] answers, null without one.
  String? answeredBy(String text) {
    final answer = _find(text);
    final id = answer?.content
        .tryGetMap<String, Object?>('m.relates_to')
        ?.tryGetMap<String, Object?>('m.in_reply_to')
        ?.tryGet<String>('event_id');
    return _timeline!.events.where((e) => e.eventId == id).firstOrNull?.body;
  }

  /// What a message says now, by its first words.
  String? nowSaid(String text) => _find(text)?.getDisplayEvent(_timeline!).body;

  /// The symbols of the reactions to a message.
  Set<String> reactionsTo(String text) => {
    for (final event
        in _find(text)
                ?.aggregatedEvents(_timeline!, RelationshipTypes.reaction) ??
            const <Event>{})
      ?event.content
          .tryGetMap<String, Object?>('m.relates_to')
          ?.tryGet<String>('key'),
  };

  Event? _find(String text) =>
      _timeline!.events.where((e) => e.body == text).firstOrNull;

  /// Starts an encrypted group with the other person of the chat.
  Future<void> inviteToGroup(String name) => _client.createGroupChat(
    groupName: name,
    enableEncryption: true,
    invite: [_timeline!.room.directChatMatrixID ?? _others.first],
  );

  List<String> get _others => [
    for (final user in _timeline!.room.getParticipants())
      if (user.id != _client.userID) user.id,
  ];

  /// Whether somebody else has joined the group.
  bool isJoined(String name) => _client.rooms.any(
    (room) => room.name == name && (room.summary.mJoinedMemberCount ?? 0) == 2,
  );

  Future<void> close() => _client.dispose();
}
