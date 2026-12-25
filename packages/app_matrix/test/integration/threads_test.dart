// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/storage.dart';

/// Threads between two of our own clients:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  Future<(Storage, MatrixAccount)> signIn(String name) async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    final account = await storage.openAccount();
    addTearDown(account.close);
    await account.signInAs(await register(name));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    return (storage, account);
  }

  /// Closes the program of an account and starts it again.
  Future<MatrixAccount> restart(Storage storage, MatrixAccount account) async {
    await account.close();
    final again = await storage.openAccount();
    addTearDown(again.close);
    await again.reaches(AccountState.online);
    return again;
  }

  /// A chat of both, and what each sees of it.
  Future<(String, ChatTimeline, ChatTimeline)> chatOf(
    MatrixAccount alice,
    MatrixAccount bob, {
    bool isEncrypted = true,
  }) async {
    final String chat;
    final people = [alice, bob];
    if (isEncrypted) {
      chat = await alice.createChat([bob.identity!.userId]);
      await bob.sdkClient!.joinRoom(RoomId(chat));
    } else {
      final host = await RawUser.signUp('host');
      chat = await host.createRoom(
        name: 'Open',
        invite: [for (final a in people) a.identity!.userId],
      );
      for (final account in people) {
        await account.sdkClient!.joinRoom(RoomId(chat));
      }
    }
    for (final account in people) {
      final client = account.sdkClient!;
      await client.waitForRoomInSync(RoomId(chat), join: true);
      final room = client.getRoomById(RoomId(chat))!;
      await eventually('the members', () async {
        await room.requestParticipants([Membership.join], true);
        return room.getParticipants([Membership.join]).length ==
                (isEncrypted ? 2 : 3)
            ? true
            : null;
      });
    }
    final [a, b] = [for (final x in people) await x.openTimeline(chat)];
    expect(a.state.rights.canStartThread, isTrue);
    expect(a.state.rights.sendsThreads, isTrue);
    return (chat, a, b);
  }

  /// Each message from the oldest on, with the thread it stands in.
  List<(String, String?)> lanes(ChatTimeline timeline) => [
    for (final m in timeline.state.messages.reversed) (m.id, m.threadId),
  ];

  /// What the server has of a message, which it may not be able to read.
  Future<MatrixEvent> onServer(MatrixAccount account, String chat, String id) =>
      account.sdkClient!.getOneRoomEvent(RoomId(chat), EventId(id));

  Future<Object?> relationOf(
    MatrixAccount account,
    String chat,
    String id,
  ) async => (await onServer(account, chat, id)).content['m.relates_to'];

  Map<String, Object?> relation(
    String root,
    String answered, {
    bool isReal = false,
  }) => {
    'rel_type': 'm.thread',
    'event_id': root,
    'is_falling_back': !isReal,
    'm.in_reply_to': {'event_id': answered},
  };

  Future<Message> shown(
    ChatTimeline timeline,
    String id,
    bool Function(Message m) test,
  ) async => (await timeline.shows(
    (s) => s.messages.any((m) => m.id == id && test(m)),
  )).messages.firstWhere((m) => m.id == id);

  for (final isEncrypted in [true, false]) {
    final kind = isEncrypted ? 'an encrypted' : 'an open';
    test('1, 2, 4, 5: a thread in $kind chat', () async {
      final (aliceStorage, alice) = await signIn('alice');
      final (bobStorage, bob) = await signIn('bob');
      final (chat, atAlice, atBob) = await chatOf(
        alice,
        bob,
        isEncrypted: isEncrypted,
      );
      Future<Message> say(
        ChatTimeline from,
        String text, [
        SendTarget target = SendTarget.main,
      ]) async {
        await from.send(text, target: target);
        await from.message(text, Delivery.sent);
        return (from == atAlice ? atBob : atAlice).message(text);
      }

      // 1: both see the same lanes.
      final root = (await say(atAlice, 'root')).id;
      final thread = SendTarget(threadId: root);
      final first = (await say(atBob, 'first', thread)).id;
      final beside = (await say(atAlice, 'beside')).id;
      // 2: a real answer, and the next one names the last message there.
      final real = await say(
        atAlice,
        'real',
        SendTarget(replyTo: first, threadId: root),
      );
      final next = (await say(atBob, 'next', thread)).id;
      expect(real.replyTo!.id, first);
      expect(real.mentionsMe, isTrue);
      expect(await relationOf(bob, chat, first), relation(root, root));
      expect(
        await relationOf(bob, chat, real.id),
        relation(root, first, isReal: true),
      );
      expect(await relationOf(alice, chat, next), relation(root, real.id));
      final expected = [
        (root, null),
        (first, root),
        (beside, null),
        (real.id, root),
        (next, root),
      ];
      for (final timeline in [atAlice, atBob]) {
        expect(lanes(timeline), expected);
        final fallback = timeline.state.messages.first;
        expect(fallback.replyTo, isNull);
        expect(fallback.mentionsMe, isFalse);
      }
      expect(
        (await onServer(alice, chat, next)).type,
        isEncrypted ? EventTypes.Encrypted : EventTypes.Message,
      );
      final page = await alice.sdkClient!.getRelatingEventsWithRelType(
        RoomId(chat),
        EventId(root),
        RelationshipTypes.thread,
      );
      expect([for (final e in page.chunk) e.eventId], [next, real.id, first]);

      // 4: edit, react and delete inside.
      await atBob.edit(first, 'first, edited');
      await shown(
        atAlice,
        first,
        (m) => m.content == const TextContent('first, edited'),
      );
      await atAlice.react(first, '👍');
      final liked = await shown(atBob, first, (m) => m.reactions.isNotEmpty);
      expect(liked.threadId, root);
      await atBob.delete(next);
      for (final timeline in [atAlice, atBob]) {
        final gone = await shown(
          timeline,
          next,
          (m) => m.content is RedactedContent && m.pending.isEmpty,
        );
        expect(gone.threadId, root);
        expect(lanes(timeline), expected);
      }
      // The server has forgotten it. After a restart it is still known here.
      expect(await relationOf(alice, chat, next), isNull);
      final aliceAgain = await restart(aliceStorage, alice);
      final bobAgain = await restart(bobStorage, bob);
      final again = await aliceAgain.openTimeline(chat);
      final bobs = await bobAgain.openTimeline(chat);
      expect(lanes(again), expected);
      expect(lanes(bobs), expected);

      // 5: without its first message the thread goes on.
      await again.delete(root);
      await shown(bobs, root, (m) => m.content is RedactedContent);
      await bobs.send('and on', target: thread);
      final on = await again.message('and on');
      expect(on.threadId, root);
      // The deleted message is not named, although it was the last one.
      expect(
        await relationOf(aliceAgain, chat, on.id),
        relation(root, real.id),
      );
    });
  }

  test('3: two answers at the same moment end in the same order', () async {
    final (aliceStorage, alice) = await signIn('alice');
    final (bobStorage, bob) = await signIn('bob');
    final (chat, atAlice, atBob) = await chatOf(alice, bob);
    await atAlice.send('root');
    final root = (await atBob.message('root')).id;
    final target = SendTarget(threadId: root);
    for (var i = 0; i < 10; i++) {
      await Future.wait([
        atAlice.send('alice $i', target: target),
        atBob.send('bob $i', target: target),
      ]);
    }
    for (var i = 0; i < 10; i++) {
      await atAlice.message('bob $i');
      await atAlice.message('alice $i', Delivery.sent);
      await atBob.message('alice $i');
      await atBob.message('bob $i', Delivery.sent);
    }
    final page = await alice.sdkClient!.getRoomEvents(
      RoomId(chat),
      Direction.b,
      limit: 100,
    );
    final order = [
      for (final e in page.chunk.reversed)
        if (e.type == EventTypes.Encrypted)
          (e.eventId as String, e.eventId == root ? null : root),
    ];
    expect(order, hasLength(21));
    final a = await restart(aliceStorage, alice);
    final b = await restart(bobStorage, bob);
    expect(lanes(await a.openTimeline(chat)), order);
    expect(lanes(await b.openTimeline(chat)), order);
  });

  test('8: what was written offline comes in order', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    final network = _Network();
    var alice = await storage.openAccount(httpClient: network);
    addTearDown(() => alice.close());
    await alice.signInAs(await register('alice'));
    await alice.reaches(AccountState.online);
    await alice.createIdentity();
    final (_, bob) = await signIn('bob');
    final (chat, atAlice, atBob) = await chatOf(alice, bob);
    await atBob.send('root of bob');
    final theirs = (await atAlice.message('root of bob')).id;

    network.isDown = true;
    final inTheirs = SendTarget(threadId: theirs);
    await atAlice.send('first', target: inTheirs);
    await atAlice.send('second', target: inTheirs);
    await atAlice.send('own root');
    final own = await atAlice.message('own root', Delivery.sending);
    await atAlice.send('below it', target: SendTarget(threadId: own.id));
    // Somebody answers there while nobody looks here.
    await atBob.send('meanwhile', target: inTheirs);
    final meanwhile = (await atBob.message('meanwhile', Delivery.sent)).id;
    await alice.close();
    network.isDown = false;
    alice = await storage.openAccount(httpClient: network);
    final again = await alice.openTimeline(chat);
    final ids = <String, String>{};
    for (final text in ['first', 'second', 'own root', 'below it']) {
      ids[text] = (await again.message(text, Delivery.sent)).id;
      expect((await atBob.message(text)).id, ids[text]);
    }
    expect(lanes(atBob), [
      (theirs, null),
      (meanwhile, theirs),
      (ids['first']!, theirs),
      (ids['second']!, theirs),
      (ids['own root']!, null),
      (ids['below it']!, ids['own root']!),
    ]);
    // The first one may leave before this device has heard of the other.
    expect(
      await relationOf(bob, chat, ids['first']!),
      anyOf(relation(theirs, meanwhile), relation(theirs, theirs)),
    );
    // The second one is named by neither chance nor its old ID.
    expect(
      await relationOf(bob, chat, ids['second']!),
      anyOf(relation(theirs, ids['first']!), relation(theirs, meanwhile)),
    );
    expect(
      await relationOf(bob, chat, ids['below it']!),
      relation(ids['own root']!, ids['own root']!),
    );
  });

  test('10: a thread that the server refuses marks the message', () async {
    final (aliceStorage, alice) = await signIn('alice');
    final (_, bob) = await signIn('bob');
    final (chat, atAlice, atBob) = await chatOf(alice, bob);
    await atBob.send('words');
    final words = await atBob.message('words', Delivery.sent);
    await atBob.edit(words.id, 'other words');
    await shown(
      atAlice,
      words.id,
      (m) => m.content == const TextContent('other words'),
    );
    final edits = await alice.sdkClient!.getRelatingEventsWithRelType(
      RoomId(chat),
      EventId(words.id),
      RelationshipTypes.edit,
    );
    final edit = edits.chunk.single.eventId as String;
    // So far down that this device does not see that it is an edit.
    for (var i = 0; i < 60; i++) {
      await atBob.send('$i');
    }
    await atAlice.message('59');
    final again = await restart(aliceStorage, alice);
    final timeline = await again.openTimeline(chat);
    expect(timeline.state.messages.any((m) => m.id == words.id), isFalse);
    await timeline.send('refused', target: SendTarget(threadId: edit));
    final failed = await timeline.message('refused', Delivery.failed);
    expect(failed.threadId, edit);
    // The next one does not wait for it, and nobody got the first.
    await timeline.send('later');
    await atBob.message('later');
    expect(
      atBob.state.messages.any(
        (m) => m.content == const TextContent('refused'),
      ),
      isFalse,
    );
    await timeline.retry(failed.id);
    await timeline.shows(
      (s) => s.messages.any(
        (m) => m.id == failed.id && m.delivery == Delivery.sending,
      ),
    );
    await timeline.message('refused', Delivery.failed);
    expect(
      atBob.state.messages.any(
        (m) => m.content == const TextContent('refused'),
      ),
      isFalse,
    );
  });
}

/// The way to the server, which can be cut.
final class _Network extends http.BaseClient {
  final _inner = http.Client();
  var isDown = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (isDown) throw const SocketException('down');
    return _inner.send(request);
  }
}
