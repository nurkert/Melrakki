// SPDX-License-Identifier: AGPL-3.0-or-later

/// Somebody to talk to in tests of the app, which may not use the SDK itself.
/// The app must not import this: it accepts servers without a certificate.
library;

// This is a test, only for another package.
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'src/matrix_account.dart';

/// Another person with this app, but without its screens, on a local server.
final class TestPerson {
  TestPerson._(this._account);

  static Future<TestPerson> signIn({
    required Uri server,
    required String user,
    required String password,
    required OpenDatabase openDatabase,
    required Future<void> Function() loadLibrary,
  }) async {
    final account = await MatrixAccount.open(
      profile: const PersonalProfile(),
      openDatabase: openDatabase,
      loadLibrary: loadLibrary,
      allowLoopbackHttp: true,
    );
    await account.signIn(
      await account.findServer('$server'),
      user: user,
      password: password,
      deviceName: 'Test',
    );
    final identity = account.ownIdentity;
    while (identity.status.state != IdentityState.missing) {
      await identity.statuses.first.timeout(const Duration(seconds: 30));
    }
    final setup = await identity.begin();
    await setup.finish(setup.recoveryKey, approve: (_) async => password);
    return TestPerson._(account).._agree();
  }

  final MatrixAccount _account;
  ChatTimeline? _timeline;

  /// Says yes to every comparison, as if both looked at the same.
  void _agree() => _account.ownIdentity.requests.listen((comparison) {
    comparison.states.listen((state) {
      if (state == ComparisonState.comparing) {
        unawaited(comparison.answer(isSame: true));
      }
    });
    unawaited(comparison.accept());
  });

  /// Accepts the first invitation. False if there is none yet.
  Future<bool> join() async {
    final client = _account.sdkClient!;
    final room = client.rooms.firstOrNull;
    if (room == null) return false;
    // Listens first: asked afterwards, it could miss the only sync it waits for.
    await Future.wait([
      client.waitForRoomInSync(room.id, join: true),
      room.join(),
    ]);
    _timeline = await _account.openTimeline(room.id);
    return true;
  }

  Future<void> send(String text) => _timeline!.send(text);

  /// Into another chat than the one of [join].
  Future<void> sendTo(String chatId, String text) async {
    final timeline = await _account.openTimeline(chatId);
    await timeline.send(text);
    while (timeline.state.messages.any(
      (message) => message.delivery == Delivery.sending,
    )) {
      await timeline.states.first.timeout(const Duration(seconds: 30));
    }
    await timeline.close();
  }

  Future<void> sendFile(String name, Uint8List bytes) =>
      _timeline!.attachments.send([
        NewAttachment(
          kind: AttachmentKind.file,
          name: name,
          bytes: Stream.value(bytes),
        ),
      ]);

  Future<void> sendVoice(Uint8List bytes, Duration duration) =>
      _timeline!.attachments.send([
        NewAttachment(
          kind: AttachmentKind.voice,
          name: 'voice.ogg',
          bytes: Stream.value(bytes),
          duration: duration,
        ),
      ]);

  /// The newest voice message, or null while there is none.
  Future<Uint8List?> loadVoice() async {
    for (final Message(:content) in _timeline!.state.messages) {
      if (content case AttachmentContent(
        kind: AttachmentKind.voice,
        :final name,
      )) {
        return loadFile(name);
      }
    }
    return null;
  }

  /// The attachment called [name], or null while its message is not here. It
  /// fails if the file did not leave its sender encrypted.
  Future<Uint8List?> loadFile(String name) => loadFrom(_timeline!, name);

  /// The same for any chat.
  static Future<Uint8List?> loadFrom(ChatTimeline timeline, String name) async {
    for (final Message(:id, :content) in timeline.state.messages) {
      if (content is! AttachmentContent || content.name != name) continue;
      if (content.cameUnencrypted) throw StateError('not encrypted');
      final file = await timeline.attachments.load(id, AttachmentPart.full);
      return file!.readAll();
    }
    return null;
  }

  /// Everything that could be decrypted, newest first.
  List<String> get texts => [
    for (final message in _timeline!.state.messages)
      if (message.content case TextContent(:final text)) text,
  ];

  Message? _find(String text) => _timeline!.state.messages
      .where(
        (message) => switch (message.content) {
          TextContent(text: final own) => own == text,
          _ => false,
        },
      )
      .firstOrNull;

  /// The text that [text] answers, null without one.
  String? answeredBy(String text) =>
      switch (_find(text)?.replyTo?.message?.content) {
        TextContent(:final text) => text,
        _ => null,
      };

  /// Every version of the message that says [text] now, the oldest first.
  List<String> versionsOf(String text) => [
    if (_find(text) case final message?)
      for (final version in _timeline!.versionsOf(message.id))
        if (version.content case TextContent(:final text)) text,
  ];

  /// The symbols of the reactions to a message.
  Set<String> reactionsTo(String text) => {
    for (final reaction in _find(text)?.reactions ?? const <Reaction>[])
      reaction.symbol,
  };

  /// Starts an encrypted group with [userId]. Returns its ID.
  Future<String> inviteToGroup(String name, String userId) async {
    final group = await _account.directory.createGroup(
      NewGroup(name: name, people: [userId]),
    );
    return group.chatId;
  }

  /// Whether the invited person is in the group.
  Future<bool> isJoined(String chatId, String userId) async {
    final settings = await _account.openSettings(chatId);
    try {
      await settings.loadMembers();
      return settings.state.members.any(
        (m) => m.person.id == userId && m.state == MemberState.joined,
      );
    } finally {
      await settings.close();
    }
  }

  Future<void> close() => _account.close();
}
