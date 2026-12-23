// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late TestDevice alice;
  late TestDevice bob;
  late RoomId room;

  setUpAll(() async {
    await initCrypto();
    alice = await TestDevice.login(await register('alice'), Kind.full);
    bob = await TestDevice.login(await register('bob'), Kind.full);
    await alice.client.initCryptoIdentity();
    await bob.client.initCryptoIdentity();
    room = await createSharedRoom(alice.client, bob.client);
  });

  tearDownAll(() async {
    await alice.close();
    await bob.close();
  });

  test('a thread in an encrypted room', () async {
    final alicesRoom = alice.client.getRoomById(room)!;
    final bobsRoom = bob.client.getRoomById(room)!;

    // Sending: the caller passes root and latest event.
    final rootId = EventId((await alicesRoom.sendTextEvent('root'))!);
    await bob.read(room, 'root');
    final firstId = EventId(
      (await bobsRoom.sendTextEvent('first', threadRootEventId: rootId))!,
    );
    await alice.read(room, 'first');
    await alicesRoom.sendTextEvent(
      'second',
      threadRootEventId: rootId,
      threadLastEventId: firstId,
    );
    final second = await bob.read(room, 'second');
    await bobsRoom.sendTextEvent(
      'answer in thread',
      threadRootEventId: rootId,
      inReplyTo: second,
    );
    final answer = await alice.read(room, 'answer in thread');
    await alicesRoom.sendTextEvent(
      'plain reply',
      inReplyTo: await alice.read(room, 'root'),
    );
    final plain = await bob.read(room, 'plain reply');

    // Receiving: type, root, and whether the reply is only a fallback.
    expect(second.relationshipType, RelationshipTypes.thread);
    expect(second.relationshipEventId, rootId);
    expect(second.inReplyToEventId(), firstId);
    expect(second.inReplyToEventId(includingFallback: false), isNull);
    expect(answer.relationshipEventId, rootId);
    expect(answer.inReplyToEventId(includingFallback: false), second.eventId);
    expect(plain.relationshipType, isNull);
    expect(plain.inReplyToEventId(), rootId);

    // The timeline is flat: thread messages stand between the others and are
    // also grouped under their root.
    final timeline = await alicesRoom.getTimeline();
    timeline.cancelSubscriptions();
    expect(
      timeline.events.map((e) => e.body.split('\n').last),
      contains('second'),
    );
    final root = timeline.events.firstWhere((e) => e.eventId == rootId);
    expect(
      root
          .aggregatedEvents(timeline, RelationshipTypes.thread)
          .map((e) => e.body.split('\n').last),
      unorderedEquals(['first', 'second', 'answer in thread']),
    );
    expect(alicesRoom.lastEvent!.body, endsWith('plain reply'));

    // From the server: raw calls, the caller decrypts.
    final roots = await alice.client.getThreadRoots(room);
    expect(roots.chunk.single.eventId, rootId);
    final summary =
        (roots.chunk.single.unsigned!['m.relations'] as Map)['m.thread'] as Map;
    expect(summary['count'], 3);
    expect(summary['current_user_participated'], isTrue);
    final page = await alice.client.getRelatingEventsWithRelType(
      room,
      rootId,
      RelationshipTypes.thread,
    );
    expect(page.chunk.map((e) => e.type).toSet(), {EventTypes.Encrypted});
    final decrypted = [
      for (final raw in page.chunk)
        await alice.client.encryption!.decryptRoomEvent(
          Event.fromMatrixEvent(raw, alicesRoom),
        ),
    ];
    expect(decrypted.map((e) => e.body.split('\n').last), [
      'answer in thread',
      'second',
      'first',
    ]);

    // Receipts per thread are sent with the raw call and parsed by the SDK.
    await alice.client.postReceipt(
      room,
      ReceiptType.mRead,
      answer.eventId,
      threadId: rootId,
    );
    await waitUntil(
      'receipt',
      () => bobsRoom.receiptState.byThread.containsKey(rootId),
    );
    final receipts = bobsRoom.receiptState;
    expect(
      receipts.byThread[rootId]!.otherUsers[alice.client.userID]!.eventId,
      answer.eventId,
    );
    expect(receipts.global.otherUsers, isNot(contains(alice.client.userID)));
  });

  test('unread counts per thread are lost', () async {
    // With this filter flag the server counts threads separately; the SDK
    // sends the flag but its sync model has no field for the answer.
    const json = {
      'unread_notifications': {'notification_count': 1},
      'unread_thread_notifications': {
        r'$root': {'notification_count': 2},
      },
    };
    expect(
      JoinedRoomUpdate.fromJson(json).toJson(),
      isNot(contains('unread_thread_notifications')),
    );
  });
}
