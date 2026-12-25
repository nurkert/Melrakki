// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Threads between our client and Element Web, in an encrypted chat.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  /// What our device has stored of a message, opened.
  Future<Event> stored(Room room, String id) => eventually(
    'the event $id',
    () async {
      final event = await room.client.database.getEventById(EventId(id), room);
      return event?.type == EventTypes.Message ? event : null;
    },
  );

  Map<String, Object?> relationOf(MatrixEvent event) =>
      (event.content['m.relates_to']! as Map).cast();

  for (final isBuiltHere in [false, true]) {
    final way = isBuiltHere ? 'our own way to send' : 'the SDK';
    test('threads go both ways, with $way', () async {
      final alice = await signedIn(await register('alice'));
      await alice.createIdentity();
      final bob = await register('bob');
      final element = await ElementWeb.start();
      await element.signIn(bob);
      final chat = await alice.createChat(['@$bob:localhost']);
      final timeline = await alice.openTimeline(chat);
      await element.openChat(chat);
      await timeline.shows((state) => state.issues.isEmpty);
      final client = alice.sdkClient! as MatrixClient;
      final room = client.getRoomById(RoomId(chat))!;

      /// The ID the server gave to the message with [text].
      Future<String> idOf(String text) async =>
          (await timeline.message(text, Delivery.sent)).id;

      /// An answer in the thread of [root] after its message [last], or a real
      /// one to it.
      Future<String> answer(
        String text, {
        required String root,
        required String last,
        bool isReal = false,
      }) async {
        if (!isBuiltHere) {
          return (await room.sendTextEvent(
            text,
            threadRootEventId: EventId(root),
            threadLastEventId: EventId(last),
            inReplyTo: isReal ? await stored(room, last) : null,
          ))!;
        }
        await timeline.send(
          text,
          target: SendTarget(replyTo: isReal ? last : null, threadId: root),
        );
        return idOf(text);
      }

      // From here to Element.
      await timeline.send('our root');
      final root = await idOf('our root');
      // Element can show two messages that come at once in the wrong order, and
      // it stays so. So each one is there before the next one is sent.
      Future<void> counts(String answers) => element.shows(
        'the summary with $answers',
        (m) => m.id == root && (m.summary?.contains(answers) ?? false),
      );
      final first = await answer('first', root: root, last: root);
      await counts('1 reply');
      final second = await answer('second', root: root, last: first);
      await counts('2 replies');
      final real = await answer('real', root: root, last: first, isReal: true);
      await counts('3 replies');
      // Only below its first message, not between the others.
      expect(
        (await element.readTimeline()).map((m) => m.id),
        isNot(anyOf(contains(first), contains(second), contains(real))),
      );
      await element.openThread(root);
      // The quote comes a little later than its message.
      await element.showsInThread(
        'the quote',
        (m) => m.id == real && m.quote != null,
      );
      final thread = await element.readThread();
      expect([for (final m in thread) m.id], [root, first, second, real]);
      expect(
        [for (final m in thread) m.quote],
        [null, null, null, contains('first')],
      );

      // From Element to here, in a thread that begins there.
      await timeline.send('second root');
      final root2 = await idOf('second root');
      await element.message('second root');
      await element.openThread(root2);
      final one = await element.sendInThread('one');
      final two = await element.sendInThread('two');
      final three = await element.answerInThread(one, 'three');
      final relations = [
        for (final id in [one, two, three]) relationOf(await stored(room, id)),
      ];
      Map<String, Object?> expected(String answered, {required bool isReal}) =>
          {
            'rel_type': 'm.thread',
            'event_id': root2,
            'is_falling_back': !isReal,
            'm.in_reply_to': {'event_id': answered},
          };
      expect(relations, [
        expected(root2, isReal: false),
        expected(one, isReal: false),
        expected(one, isReal: true),
      ]);
      // A quote for the real answer only, and we know who wrote them.
      for (final (text, answered) in [
        ('one', null),
        ('two', null),
        ('three', one),
      ]) {
        final message = await timeline.message(text);
        expect(message.replyTo?.id, answered);
        expect(message.threadId, root2);
        expect(message.protection, Protection.confirmed);
      }

      // The server groups them the same way and can read none.
      for (final (id, answers) in [
        (root, [real, second, first]),
        (root2, [three, two, one]),
      ]) {
        final page = await client.getRelatingEventsWithRelType(
          room.id,
          EventId(id),
          RelationshipTypes.thread,
        );
        expect([for (final event in page.chunk) event.eventId], answers);
        expect(
          {for (final event in page.chunk) event.type},
          {EventTypes.Encrypted},
        );
      }
    });
  }

  test('edits, reactions and deletions keep the thread, both ways', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    var alice = await storage.openAccount();
    addTearDown(() => alice.close());
    await alice.signInAs(await register('alice'));
    await alice.reaches(AccountState.online);
    await alice.createIdentity();
    final bob = await register('bob');
    final element = await ElementWeb.start();
    await element.signIn(bob);
    final chat = await alice.createChat(['@$bob:localhost']);
    var timeline = await alice.openTimeline(chat);
    await element.openChat(chat);
    await timeline.shows((state) => state.issues.isEmpty);
    Future<String> say(
      String text, [
      SendTarget target = SendTarget.main,
    ]) async {
      await timeline.send(text, target: target);
      return (await timeline.message(text, Delivery.sent)).id;
    }

    Future<Message> here(String id, bool Function(Message m) test) async {
      try {
        final state = await timeline.shows(
          (s) => s.messages.any((m) => m.id == id && test(m)),
        );
        return state.messages.firstWhere((m) => m.id == id);
      } on TimeoutException {
        final shown = timeline.state.messages.where((m) => m.id == id);
        fail(
          'Shown here: ${[for (final m in shown) (m.content, m.reactions.length, m.edit)]}\n'
          'In Element: ${await element.readThread()}',
        );
      }
    }

    Future<ElementMessage> there(
      String what,
      String id,
      bool Function(ElementMessage m) test,
    ) => element.showsInThread(what, (m) => m.id == id && test(m));

    final root = await say('root');
    final thread = SendTarget(threadId: root);
    final [ours, second, third] = [
      for (final text in ['ours', 'ours too', 'ours as well'])
        await say(text, thread),
    ];
    await element.message('root');
    await element.openThread(root);
    await there('our message', third, (_) => true);
    final theirs = await element.sendInThread('theirs');
    final theirSecond = await element.sendInThread('theirs too');
    expect((await here(theirSecond, (_) => true)).threadId, root);

    // From here to there.
    await timeline.edit(ours, 'ours, edited');
    await there('our edit', ours, (m) => m.text.contains('ours, edited'));
    await timeline.react(theirs, '👍');
    await there('our reaction', theirs, (m) => m.reactions.contains('👍'));

    // From there to here.
    await element.editInThread(theirs, 'theirs, edited');
    final edited = await here(theirs, (m) => m.edit != null);
    expect(edited.content, const TextContent('theirs, edited'));
    expect(edited.threadId, root);
    await element.reactInThread(ours, '👍');
    final liked = await here(ours, (m) => m.reactions.isNotEmpty);
    expect(liked.reactions.single.symbol, startsWith('👍'));
    expect(liked.threadId, root);

    await element.deleteInThread(theirSecond);
    final deleted = await here(
      theirSecond,
      (m) => m.content is RedactedContent,
    );
    expect(deleted.threadId, root);
    await timeline.delete(second);
    await there('our deletion', second, (m) => !m.text.contains('ours too'));
    // A fault of Element 1.12.36: when somebody deletes a message of the open
    // thread, it often stumbles ("reading 'isState'") and never sends what its
    // user does next. Loaded anew, it goes on.
    await element.reload();
    await element.openChat(chat);
    await element.message('root');
    await element.openThread(root);

    // Edited, the first message is still the first one.
    await timeline.edit(root, 'root, edited');
    await element.shows(
      'the edited root',
      (m) => m.id == root && m.text.contains('root, edited'),
    );
    final below = await element.sendInThread('below the edited one');
    expect((await here(below, (_) => true)).threadId, root);
    final ourBelow = await say('ours below the edited one', thread);
    await there('our answer below', ourBelow, (_) => true);

    // Deleted, the thread goes on in both apps.
    await timeline.delete(root);
    await there('the deleted root', root, (m) => !m.text.contains('edited'));
    final after = await element.sendInThread('below the deleted one');
    expect((await here(after, (_) => true)).threadId, root);
    final ourAfter = await say('ours below the deleted one', thread);
    await there('our answer after it', ourAfter, (_) => true);
    expect(
      (await element.readTimeline()).map((m) => m.id),
      isNot(anyOf(contains(ourAfter), contains(after), contains(ourBelow))),
    );

    // Known here after a restart, with the first message far above.
    final lanes = {for (final m in timeline.state.messages) m.id: m.threadId};
    expect(lanes, {
      root: null,
      for (final id in [
        ours,
        second,
        third,
        theirs,
        theirSecond,
        below,
        ourBelow,
        after,
        ourAfter,
      ])
        id: root,
    });
    for (var i = 0; i < 60; i++) {
      await timeline.send('later $i');
    }
    await timeline.message('later 59', Delivery.sent);
    await alice.close();
    alice = await storage.openAccount();
    await alice.reaches(AccountState.online);
    timeline = await alice.openTimeline(chat);
    expect(timeline.state.messages.any((m) => lanes.containsKey(m.id)), false);
    final far = await element.sendInThread('from far below');
    final shown = await here(far, (_) => true);
    expect(shown.threadId, root);
    expect(shown.replyTo, isNull);
    final ourFar = await say('ours from far below', thread);
    await there('our answer from far below', ourFar, (_) => true);
    while (timeline.state.hasOlder) {
      await timeline.loadOlder();
    }
    expect({
      for (final m in timeline.state.messages)
        if (lanes.containsKey(m.id)) m.id: m.threadId,
    }, lanes);
  });

  test('answers of apps without a fallback stand in the thread', () async {
    final alice = await signedIn(await register('alice'));
    final paul = await RawUser.signUp('paul');
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final chat = await paul.createRoom(
      name: 'Without fallback',
      invite: ['@$dan:localhost', alice.identity!.userId],
    );
    await alice.sdkClient!.joinRoom(RoomId(chat));
    await alice.sdkClient!.waitForRoomInSync(RoomId(chat), join: true);
    final timeline = await alice.openTimeline(chat);
    await element.openChat(chat);
    Future<String> write(String text, [Map<String, Object?>? relation]) =>
        paul.send(chat, 'm.room.message', {
          'msgtype': 'm.text',
          'body': text,
          'm.relates_to': ?relation,
        });
    final root = await write('root');
    final bare = await write('bare', {
      'rel_type': 'm.thread',
      'event_id': root,
    });
    final real = await write('real', {
      'rel_type': 'm.thread',
      'event_id': root,
      'm.in_reply_to': {'event_id': bare},
    });
    await timeline.message('real');
    // Element can show two messages that come at once in the wrong order.
    await element.shows(
      'both answers',
      (m) => m.id == root && (m.summary?.contains('2 replies') ?? false),
    );
    // The next one from here names the last message, although that named none.
    await timeline.send('ours', target: SendTarget(threadId: root));
    final ours = (await timeline.message('ours', Delivery.sent)).id;
    await element.shows(
      'the summary',
      (m) => m.id == root && (m.summary?.contains('3 replies') ?? false),
    );
    await element.openThread(root);
    await element.showsInThread('our message', (m) => m.id == ours);
    await element.showsInThread(
      'the quote',
      (m) => m.id == real && (m.quote?.contains('bare') ?? false),
    );
    final thread = await element.readThread();
    expect([for (final m in thread) m.id], [root, bare, real, ours]);
    expect(thread[1].quote, isNull);
    expect(thread[3].quote, isNull);
    expect(
      {
        for (final m in timeline.state.messages.reversed)
          m.id: (m.threadId, m.replyTo?.id),
      },
      {
        root: (null, null),
        bare: (root, null),
        real: (root, bare),
        ours: (root, null),
      },
    );
    final event = await alice.sdkClient!.getOneRoomEvent(
      RoomId(chat),
      EventId(ours),
    );
    expect(relationOf(event)['m.in_reply_to'], {'event_id': real});
  });

  test('what Element reads, another device learns by lane', () async {
    final paul = await RawUser.signUp('paul');
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final second = await signedIn(dan);
    final chat = await paul.createRoom(
      name: 'Reading',
      invite: ['@$dan:localhost'],
    );
    Future<String> write(String text, [String? root]) =>
        paul.send(chat, 'm.room.message', {
          'msgtype': 'm.text',
          'body': text,
          if (root != null)
            'm.relates_to': {
              'rel_type': 'm.thread',
              'event_id': root,
              'is_falling_back': true,
              'm.in_reply_to': {'event_id': root},
            },
        });
    await element.openChat(chat);
    final root = await write('root');
    final inMain = await write('in the main lane');
    final answer = await write('in the thread', root);
    await element.message('in the main lane');
    final client = second.sdkClient!;
    Room room() => client.getRoomById(RoomId(chat))!;

    /// The own receipts by lane: public, private, and how far all is read.
    Map<String, Object?> receipts() {
      final state = room().receiptState;
      String? name(String? id) => switch (id) {
        _ when id == root => 'root',
        _ when id == inMain => 'main',
        _ when id == answer => 'answer',
        _ => id,
      };
      return {
        for (final (lane, receipts) in [
          ('all', state.global),
          ('main', state.mainThread),
          ('thread', state.byThread[root]),
        ])
          lane: (
            name(receipts?.ownPublic?.eventId),
            name(receipts?.ownPrivate?.eventId),
          ),
        'fully read': name(room().fullyRead),
      };
    }

    await eventually(
      'the receipt for the main lane',
      () async => receipts()['main'] == ('main', null) ? true : null,
    ).onError((error, _) => throw StateError('$error ${receipts()}'));
    await element.openThread(root);
    await eventually(
      'the receipt for the thread',
      () async => receipts()['thread'] == ('answer', null) ? true : null,
    ).onError((error, _) => throw StateError('$error ${receipts()}'));
  });
}
