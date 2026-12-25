// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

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
    final way = isBuiltHere ? 'a relation built here' : 'the SDK';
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
        await client.post(room, {
          'msgtype': MessageTypes.Text,
          'body': text,
          'm.mentions': <String, Object?>{},
          'm.relates_to': {
            'rel_type': RelationshipTypes.thread,
            'event_id': root,
            'is_falling_back': !isReal,
            'm.in_reply_to': {'event_id': last},
          },
        });
        return idOf(text);
      }

      // From here to Element.
      await timeline.send('our root');
      final root = await idOf('our root');
      final first = await answer('first', root: root, last: root);
      final second = await answer('second', root: root, last: first);
      final real = await answer('real', root: root, last: first, isReal: true);
      await element.shows(
        'the summary',
        (m) => m.id == root && (m.summary?.contains('3 replies') ?? false),
      );
      // Only below its first message, not between the others.
      expect(
        (await element.readTimeline()).map((m) => m.id),
        isNot(anyOf(contains(first), contains(second), contains(real))),
      );
      await element.openThread(root);
      final thread = await eventually('the thread', () async {
        final thread = await element.readThread();
        return thread.length == 4 && thread.last.quote != null ? thread : null;
      });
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
