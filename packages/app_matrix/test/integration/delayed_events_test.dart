// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/delayed_events.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Whether scheduled messages work with a real server. D1 to D5 are the
/// questions that were fixed before anything was built on them.
///
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  const rounds = 20;

  setUpAll(loadLibrary);

  MatrixClient clientOf(MatrixAccount account) =>
      account.sdkClient! as MatrixClient;

  /// Without pauses, as this server does not count requests.
  DelayedEventsApi apiOf(MatrixAccount account) {
    final api = DelayedEventsApi(clientOf(account), gap: Duration.zero);
    addTearDown(api.close);
    return api;
  }

  Map<String, Object?> textOf(String body) => {
    'msgtype': 'm.text',
    'body': body,
    'm.mentions': <String, Object?>{},
  };

  DateTime after(int seconds) => DateTime.now().add(Duration(seconds: seconds));

  Future<String> schedule(
    MatrixAccount account,
    DelayedEventsApi api,
    String chat,
    String body,
    DateTime time,
  ) async {
    final client = clientOf(account);
    final room = client.getRoomById(RoomId(chat))!;
    final answer = await api.schedule(
      room,
      await client.sealForLater(room, textOf(body)),
      transaction: 'transaction ${body.hashCode}',
      time: time,
    );
    expect(answer.sentAs, isNull);
    expect(answer.off, Duration.zero);
    return answer.delayId!;
  }

  /// The answer of the server as it is, without our own client.
  Future<String> raw(MatrixAccount account, String path) async {
    final response = await http.get(
      Uri.parse('$homeserver/_matrix/client/v3/$path'),
      headers: {'authorization': 'Bearer ${account.sdkClient!.bearerToken}'},
    );
    expect(response.statusCode, 200, reason: response.body);
    return response.body;
  }

  /// What the server has of [chat] for [account].
  Future<List<Map<String, Object?>>> messagesOf(
    MatrixAccount account,
    String chat,
  ) async {
    final page = jsonDecode(
      await raw(
        account,
        'rooms/${Uri.encodeComponent(chat)}/messages?dir=b&limit=200',
      ),
    ) as Map<String, Object?>;
    return [
      for (final event in (page['chunk']! as List).cast<Map<String, Object?>>())
        if (event['type'] == EventTypes.Encrypted) event,
    ];
  }

  /// What the device knows of [chat] from its sync.
  Future<List<Event>> storedOf(MatrixAccount account, String chat) async {
    final client = clientOf(account);
    final room = client.getRoomById(RoomId(chat))!;
    return [
      for (final event in await client.store.getEventList(room))
        if ((event.originalSource ?? event).type == EventTypes.Encrypted) event,
    ];
  }

  /// Loads what is missing of [chat] while [read] does not give all [rounds].
  /// They are due at the same moment, and one answer to a sync holds at most
  /// ten of them, depending on how busy the computer is.
  Future<T> all<T extends Object>(
    MatrixAccount account,
    String chat,
    Future<T?> Function() read,
  ) => eventually('all of them', () async {
    final found = await read();
    if (found != null) return found;
    final client = clientOf(account);
    await client.loadHistory(client.getRoomById(RoomId(chat))!);
    return null;
  });

  /// Alice and Bob in an encrypted chat.
  Future<(MatrixAccount, MatrixAccount, String)> pair() async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await alice.createChat([bob.identity!.userId]);
    await bob.sdkClient!.joinRoom(RoomId(chat));
    await bob.sdkClient!.waitForRoomInSync(RoomId(chat), join: true);
    await eventually(
      'Bob in the chat',
      () async =>
          alice.sdkClient!
                  .getRoomById(RoomId(chat))!
                  .summary
                  .mJoinedMemberCount ==
              2
          ? true
          : null,
    );
    return (alice, bob, chat);
  }

  /// Two devices of Alice that trust each other, and a chat.
  Future<(MatrixAccount, MatrixAccount, String)> twoDevices() async {
    final name = await register('alice');
    final laptop = await signedIn(name);
    final key = await laptop.createIdentity();
    final chat = await laptop.createChat([]);
    final phone = await signedIn(name);
    await phone.ownIdentity.confirmWithKey(key);
    await phone.ownIdentity.shows((s) => s.isComplete);
    final id = phone.sdkClient!.deviceID!;
    await eventually('the phone as a confirmed device', () async {
      final own = laptop.sdkClient!.userDeviceKeys[laptop.identity!.userId];
      final device = own?.deviceKeys[id];
      return device != null && clientOf(laptop).isConfirmed(device)
          ? true
          : null;
    });
    await eventually(
      'the chat on the phone',
      () async => phone.sdkClient!.getRoomById(RoomId(chat)),
    );
    return (laptop, phone, chat);
  }

  test('the server says what it can do', () async {
    final alice = await signedIn(await register('alice'));
    final support = (await apiOf(alice).support())!;
    expect(support.longest, const Duration(days: 90));
    expect(support.most, 100);
    expect(support.isListed, isTrue);
  });

  test('D1: encrypted messages arrive while their sender is closed', () async {
    final (alice, bob, chat) = await pair();
    final atBob = await bob.openTimeline(chat);
    final api = apiOf(alice);
    final due = after(12);
    for (var i = 0; i < rounds; i++) {
      await schedule(alice, api, chat, 'later $i', due);
    }
    await alice.close();
    expect(DateTime.now().isBefore(due), isTrue, reason: 'closed too late');
    expect(await messagesOf(bob, chat), isEmpty);

    final state = await all(bob, chat, () async {
      final state = atBob.state;
      final texts = state.messages.where((m) => m.content is TextContent);
      return texts.length == rounds ? state : null;
    });
    final arrived = [
      for (final message in state.messages)
        if (message.content case TextContent(:final text)) (text, message),
    ];
    expect(
      {for (final (text, _) in arrived) text},
      {for (var i = 0; i < rounds; i++) 'later $i'},
    );
    for (final (_, message) in arrived) {
      expect(message.protection, Protection.confirmed);
      expect(message.time.isBefore(due), isFalse);
    }
    printOnFailure('D1: ${arrived.length} of $rounds');
    expect(await messagesOf(bob, chat), hasLength(rounds));
  });

  test('D2: what waits can be read, and also what is sent later', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final chat = await alice.createChat([]);
    final api = apiOf(alice);
    final id = await schedule(alice, api, chat, 'read before', after(8));
    final spoiled = await schedule(alice, api, chat, 'spoiled', after(8));

    for (var i = 0; i < 10; i++) {
      final waiting = (await api.list()).events;
      expect(waiting.map((e) => e.id), unorderedEquals([id, spoiled]));
      final event = waiting.firstWhere((e) => e.id == id);
      expect(event.roomId, chat);
      final read = (await api.read(event))!;
      expect(read.content['body'], 'read before');
      expect(read.protection, Protection.confirmed);
    }
    // The control: the function of the SDK for events spoils the real one.
    final event = (await api.list()).events.firstWhere((e) => e.id == spoiled);
    final client = clientOf(alice);
    final room = client.getRoomById(RoomId(chat))!;
    final opened = client.encryption!.decryptRoomEventSync(
      Event(
        type: event.type,
        content: {...event.content!},
        senderId: client.userID!,
        eventId: const EventId(r'$waiting'),
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    expect(opened.body, 'spoiled');

    final timeline = await alice.openTimeline(chat);
    final message = await timeline.message('read before', Delivery.sent);
    expect(message.protection, Protection.confirmed);
    final sent = await eventually('both on this device', () async {
      final stored = await storedOf(alice, chat);
      return stored.length == 2 ? stored : null;
    });
    final types = {for (final event in sent) delayIdOf(event): event.type};
    expect(types, {id: EventTypes.Message, spoiled: EventTypes.Encrypted});
  });

  test('D3: another device lists, reads and cancels', () async {
    final (laptop, phone, chat) = await twoDevices();
    final here = apiOf(laptop), there = apiOf(phone);
    final due = after(20);
    final texts = <String, String>{};
    for (var i = 0; i < rounds; i++) {
      texts[await schedule(laptop, here, chat, 'later $i', due)] = 'later $i';
    }
    final sentNow = await schedule(laptop, here, chat, 'now', after(600));

    final waiting = (await there.list()).events;
    expect(waiting.map((e) => e.id), unorderedEquals([...texts.keys, sentNow]));
    // The key comes on its own way.
    await eventually('the message key', () => there.read(waiting.first));
    for (final event in waiting.where((e) => e.id != sentNow)) {
      final read = (await there.read(event))!;
      expect(read.content['body'], texts[event.id]);
      expect(read.protection, Protection.confirmed);
      expect(event.time.difference(due).abs(), lessThan(_second * 3));
    }
    for (final id in texts.keys) {
      expect(await there.cancel(id), isTrue);
      expect(await there.cancel(id), isFalse, reason: 'it is gone by now');
      expect(await here.find(id), isNull);
    }
    expect(DateTime.now().isBefore(due), isTrue, reason: 'cancelled too late');

    expect(await there.send(sentNow), isTrue);
    await (await laptop.openTimeline(chat)).message('now', Delivery.sent);
    expect((await here.list()).events, isEmpty);
    await Future<void>.delayed(due.difference(DateTime.now()) + _second * 4);
    expect(await messagesOf(laptop, chat), hasLength(1));
  });

  test('D4: only the sender learns which message it was', () async {
    final (alice, bob, chat) = await pair();
    final api = apiOf(alice);
    final due = after(8);
    final ids = {
      for (var i = 0; i < rounds; i++)
        await schedule(alice, api, chat, 'later $i', due),
    };
    expect(ids, hasLength(rounds));
    Future<Set<String?>> stored(MatrixAccount account) =>
        all(account, chat, () async {
          final stored = await storedOf(account, chat);
          return stored.length == rounds
              ? {for (final event in stored) delayIdOf(event)}
              : null;
        });

    // On the device, from the sync and what it left out.
    expect(await stored(alice), ids);
    expect(await stored(bob), {null});
    // From the history.
    Future<Set<String?>> page(MatrixAccount account) async {
      final page = await clientOf(account)
          .getRoomEvents(RoomId(chat), Direction.b, limit: 200);
      return {
        for (final event in page.chunk)
          if (event.type == EventTypes.Encrypted) delayIdOf(event),
      };
    }

    expect(await page(alice), ids);
    expect(await page(bob), {null});
    // The server did not even tell Bob.
    for (final path in [
      'sync?timeout=0&full_state=true',
      'rooms/${Uri.encodeComponent(chat)}/messages?dir=b&limit=200',
    ]) {
      expect(await raw(alice, path), contains('delay_id'));
      expect(await raw(bob, path), isNot(contains('delay_id')));
    }

    // Still there when the message is deleted.
    final timeline = await alice.openTimeline(chat);
    final gone = (await timeline.message('later 0', Delivery.sent)).id;
    await alice.sdkClient!
        .getRoomById(RoomId(chat))!
        .redactEvent(EventId(gone));
    await eventually('the deletion', () async {
      final events = await messagesOf(alice, chat);
      return events.any((e) => '$e'.contains('redacted_because')) ? true : null;
    });
    expect(await page(alice), ids);
  });

  test('D5: the same request twice makes one message', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final chat = await alice.createChat([]);
    final api = apiOf(alice);
    final client = clientOf(alice);
    final room = client.getRoomById(RoomId(chat))!;
    final due = after(8);
    final ids = <String>{};
    for (var i = 0; i < rounds; i++) {
      final sealed = await client.sealForLater(room, textOf('later $i'));
      final answers = [
        for (var turn = 0; turn < 2; turn++)
          await api.schedule(room, sealed, transaction: 'once $i', time: due),
      ];
      expect(answers.first, answers.last);
      ids.add(answers.first.delayId!);
    }
    expect(ids, hasLength(rounds));
    expect((await api.list()).events.map((e) => e.id), unorderedEquals(ids));
    await eventually(
      'an empty list',
      () async => (await api.list()).events.isEmpty ? true : null,
    );
    await Future<void>.delayed(_second * 3);
    expect(await messagesOf(alice, chat), hasLength(rounds));
  });

  test('the longest message arrives, and a longer one is refused', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final chat = await alice.createChat([]);
    final api = apiOf(alice);
    final longest = 'x' * 44000;
    await schedule(alice, api, chat, longest, after(5));
    await expectLater(
      schedule(alice, api, chat, 'x' * 50000, after(5)),
      throwsA(
        isA<AccountException>().having(
          (e) => e.reason,
          'reason',
          RefusalReason.tooLong,
        ),
      ),
    );
    await (await alice.openTimeline(chat)).message(longest, Delivery.sent);

    // Why we have to look at it: the server says yes, and nothing comes.
    final user = await RawUser.signUp('bob');
    final room = Uri.encodeComponent(await user.createRoom());
    final later = await user.request(
      'PUT',
      '/_matrix/client/unstable/org.matrix.msc4140/rooms/$room/delayed_event/m.room.message/1',
      {
        'delay_ms': 1000,
        'content': {'msgtype': 'm.text', 'body': 'x' * 66000},
      },
    );
    expect(later.statusCode, 200, reason: later.body);
    expect(later.body, contains('delay_id'));
    await Future<void>.delayed(_second * 5);
    final page = await user.call('GET', '/rooms/$room/messages?dir=b');
    expect('$page', isNot(contains('xxxx')));
  });

  test('an address the server does not know sends nothing', () async {
    final user = await RawUser.signUp('alice');
    final chat = Uri.encodeComponent(await user.createRoom());
    const hour = 3600 * 1000;
    final later = await user.request(
      'PUT',
      '/_matrix/client/unstable/invented/rooms/$chat/delayed_event/m.room.message/1',
      {
        'delay_ms': hour,
        'content': {'msgtype': 'm.text', 'body': 'later'},
      },
    );
    expect(later.statusCode, 404);
    Future<List<Object?>> bodies() async {
      final page = await user.call('GET', '/rooms/$chat/messages?dir=b');
      return [
        for (final event
            in (page['chunk']! as List).cast<Map<String, Object?>>())
          if (event['type'] == EventTypes.Message)
            (event['content']! as Map<String, Object?>)['body'],
      ];
    }

    expect(await bodies(), isEmpty);
    // The control, and why the older way is not used: a parameter that is not
    // known is ignored, and the message goes out at once.
    final atOnce = await user.request(
      'PUT',
      '/_matrix/client/v3/rooms/$chat/send/m.room.message/2?invented.delay=$hour',
      {'msgtype': 'm.text', 'body': 'too early'},
    );
    expect(atOnce.statusCode, 200);
    expect(await bodies(), ['too early']);
  });
}

const _second = Duration(seconds: 1);
