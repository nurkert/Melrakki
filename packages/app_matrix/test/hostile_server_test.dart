// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show MatrixException, UserId;
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const mallory = '@mallory:example.test';

/// The server tries to read, to write or to disturb.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open() async =>
      account = await storage.openAccount(httpClient: server);

  Future<void> close() async {
    await account!.close();
    account = null;
  }

  Future<ChatTimeline> chat({
    List<Map<String, Object?>> state = const [],
  }) async {
    final account = await open();
    await account.signInTo(server);
    await account.receiveChat(server, [text('first')], state: state);
    return account.openTimeline(roomId);
  }

  Iterable<Call> sent() => server
      .called('/rooms/')
      .where((c) => c.path.contains('/send/') && c.method == 'PUT');

  /// The devices that were sent something, as `user/device`.
  Set<String> reached() => {
    for (final call in server.called('/sendToDevice/'))
      for (final MapEntry(key: user, value: devices)
          in (call.body['messages']! as Map<String, Object?>).entries)
        for (final device in (devices! as Map<String, Object?>).keys)
          '$user/$device',
  };

  group('cannot make us send its words:', () {
    const status = 'com.famedly.famedlysdk.message_sending_status';

    for (final (name, mark) in [
      ('waiting', {status: -1}),
      ('failed', {status: -2}),
    ]) {
      test('a message marked as $name', () async {
        final timeline = await chat(state: [encryption()]);
        final forged = event('m.room.message', {
          'msgtype': 'm.text',
          'body': 'forged',
        }, unsigned: mark);
        server.pushRoom(timeline: [forged, text('later')]);
        await timeline.message('later', Delivery.sent);
        expect(
          timeline.state.messages.map((m) => m.delivery),
          everyElement(Delivery.sent),
        );
        await timeline.retry(forged['event_id']! as String);
        await close();
        await (await open()).reaches(AccountState.online);
        final again = await account!.openTimeline(roomId);
        await again.send('real');
        await again.message('real', Delivery.sent);
        expect(sent(), hasLength(1));
      });
    }

    test('an older message', () async {
      final timeline = await chat();
      server.overrides['/rooms/'] = (call) => (
        200,
        {
          'start': 'before',
          'chunk': [
            event(
              'm.room.message',
              {'msgtype': 'm.text', 'body': 'forged'},
              unsigned: {status: -1},
            ),
          ],
        },
      );
      await timeline.loadOlder();
      await timeline.message('forged', Delivery.sent);
      server.overrides.clear();
      await close();
      final again = await (await open()).openTimeline(roomId);
      await again.send('real');
      await again.message('real', Delivery.sent);
      expect(sent(), hasLength(1));
    });
  });

  test('cannot add a failed message through the list of members', () async {
    await (await chat(state: [encryption()])).close();
    server.overrides['/rooms/'] = (_) => (
      200,
      {
        'chunk': [
          {
            ...text('forged'),
            'origin_server_ts': 1,
            'unsigned': {'com.famedly.famedlysdk.message_sending_status': -1},
          },
        ],
      },
    );
    // One more than the server has named, so the list is asked for.
    server.push({
      'rooms': {
        'join': {
          roomId: {
            'summary': {'m.joined_member_count': 2},
          },
        },
      },
    });
    await account!.chatUpdates.firstWhere(
      (_) => account!.sdkClient!.rooms.single.summary.mJoinedMemberCount == 2,
    );
    final timeline = await account!.openTimeline(roomId);
    while (server.called('/rooms/').isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(server.called('/rooms/').first.path, endsWith('/members'));
    expect(timeline.state.messages, hasLength(1));
  });

  group('cannot switch encryption off by a leave and a join', () {
    Future<void> joinAgain(ChatTimeline old) async {
      server
        ..pushLeave()
        ..pushRoom(
          state: [
            event('m.room.create', {}, stateKey: ''),
            member(userId),
          ],
          timeline: [text('no longer encrypted')],
        );
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => switch (chats.firstOrNull?.lastMessage?.content) {
          TextContent(:final text) => text == 'no longer encrypted',
          _ => false,
        },
      );
    }

    test('for a new message', () async {
      final timeline = await chat(state: [encryption()]);
      await joinAgain(timeline);
      expect(account!.chats.single.isEncrypted, isTrue);
      await timeline.send('secret');
      final again = await account!.openTimeline(roomId);
      await again.send('secret');
      await again.message('secret', Delivery.failed);

      await close();
      final later = await (await open()).openTimeline(roomId);
      await later.send('secret');
      await later.message('secret', Delivery.failed);
      expect(sent(), isEmpty);
    });

    test('for a waiting message', () async {
      final timeline = await chat(state: [encryption()]);
      server.overrides['/rooms/'] = (call) => call.path.contains('/send/')
          ? (502, 'no answer')
          : (200, {'chunk': <Object?>[]});
      await timeline.send('secret');
      while (sent().isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await joinAgain(timeline);
      server.overrides.clear();
      await timeline.message('secret', Delivery.failed);
      expect(
        sent().map((c) => c.path),
        everyElement(contains('/send/m.room.encrypted/')),
      );
    });

    test('nor leave it out of a new chat', () async {
      final account = await open();
      await account.signInTo(server);
      final creating = account.createChat([bob]);
      await account.receiveChat(server, []);
      await expectLater(creating, throwsA(isA<AccountException>()));
      final timeline = await account.openTimeline(roomId);
      await timeline.send('secret');
      await timeline.message('secret', Delivery.failed);
      expect(sent(), isEmpty);
    });
  });

  group('gets no message key', () {
    late PkSigning master;
    late PkSigning selfSigning;
    late FakeDevice phone;
    late FakeDevice thief;

    /// What the server says about Bob.
    late Map<String, Object?> listed;

    setUp(() {
      master = PkSigning();
      selfSigning = PkSigning();
      phone = FakeDevice(bob, 'PHONE');
      thief = FakeDevice(bob, 'THIEF');
      listed = {
        'device_keys': {
          bob: {'PHONE': phone.keys(signedBy: selfSigning)},
        },
        'master_keys': {
          bob: crossSigningKey(bob, master, ['master']),
        },
        'self_signing_keys': {
          bob: crossSigningKey(bob, selfSigning, [
            'self_signing',
          ], signedBy: master),
        },
      };
      server.overrides['/keys/query'] = (_) => (200, listed);
      server.overrides['/keys/claim'] = (call) {
        final asked = {
          for (final devices
              in (call.body['one_time_keys']! as Map<String, Object?>).values)
            ...(devices! as Map<String, Object?>).keys,
        };
        return (
          200,
          {
            'one_time_keys': {
              bob: {
                for (final device in [phone, thief])
                  if (asked.contains(device.id))
                    ...((device.claim(listedAs: bob)['one_time_keys']!
                            as Map<String, Object?>)[bob]!
                        as Map<String, Object?>),
              },
            },
          },
        );
      };
    });

    void addThief(PkSigning signedBy) =>
        (listed['device_keys']!
            as Map<String, Map<String, Object?>>)[bob]!['THIEF'] = thief.keys(
          signedBy: signedBy,
        );

    Future<ChatTimeline> chatWithBob() async {
      final timeline = await chat(state: [encryption(), member(bob)]);
      await account!.reaches(AccountState.online);
      while (account!.sdkClient!.userDeviceKeys[bob]?.masterKey == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return timeline;
    }

    Future<void> listAgain() async {
      final answered = server.called('/keys/query').length;
      server.pushDevicesChanged(bob);
      while (server.called('/keys/query').length == answered) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      // The next sync starts after the answer was taken in.
      server.pushRoom(timeline: [text('listed')]);
      await (account!.chatUpdates.firstWhere(
        (chats) => switch (chats.single.lastMessage?.content) {
          TextContent(:final text) => text == 'listed',
          _ => false,
        },
      ));
    }

    test('unless the identity has signed the device', () async {
      addThief(PkSigning());
      final timeline = await chatWithBob();
      await timeline.shows((s) => s.issues.isNotEmpty);
      expect(
        timeline.state.issues.single.problem,
        RecipientProblem.unconfirmedDevices,
      );
      await timeline.send('hello');
      await timeline.message('hello', Delivery.sent);
      expect(reached(), {'$bob/PHONE'});
    });

    test('for a signing key that calls itself an identity', () async {
      final timeline = await chatWithBob();
      final forged = PkSigning();
      addThief(forged);
      listed['self_signing_keys'] = {
        bob: crossSigningKey(bob, forged, ['self_signing', 'master']),
      };
      await listAgain();
      await timeline.send('hello');
      await timeline.message('hello', Delivery.sent);
      expect(reached(), isNot(contains('$bob/THIEF')));
      expect(timeline.state.issues, isNotEmpty);
    });

    test('for a device of a stranger in the list of a contact', () async {
      final identity = PkSigning();
      thief = FakeDevice(mallory, 'THIEF');
      final timeline = await chatWithBob();
      addThief(identity);
      (listed['master_keys']! as Map<String, Object?>)[mallory] =
          crossSigningKey(mallory, identity, ['master']);
      await listAgain();
      await timeline.send('hello');
      await timeline.message('hello', Delivery.sent);
      expect(reached(), {'$bob/PHONE'});
    });

    test('for a changed identity, not even without a message', () async {
      await chatWithBob();
      final forged = PkSigning();
      addThief(forged);
      listed['master_keys'] = {
        bob: crossSigningKey(bob, forged, ['master']),
      };
      await listAgain();
      // Past our interface, which would refuse at once.
      await expectLater(
        account!.sdkClient!.rooms.single.sendTextEvent('hello'),
        throwsA(isA<MatrixException>()),
      );
      expect(reached(), isEmpty);
      expect(sent(), isEmpty);
    });

    test('while the own identity has changed', () async {
      final own = PkSigning();
      (listed['master_keys']! as Map<String, Object?>)[userId] =
          crossSigningKey(userId, own, ['master']);
      await chatWithBob();
      (listed['master_keys']! as Map<String, Object?>)[userId] =
          crossSigningKey(userId, PkSigning(), ['master']);
      server.pushDevicesChanged(userId);
      await listAgain();
      await expectLater(
        account!.sdkClient!.rooms.single.sendTextEvent('hello'),
        throwsA(isA<MatrixException>()),
      );
      expect(reached(), isEmpty);
    });

    group('and a message counts as confirmed', () {
      Future<Message> receive(
        ChatTimeline timeline,
        SharedSession session,
        String body,
      ) async {
        server.pushRoom(timeline: [session.message(body, sender: bob)]);
        await timeline.message(body);
        await account!.reaches(AccountState.online);
        return timeline.message(body);
      }

      test('from a signed device, also when it is gone', () async {
        final timeline = await chatWithBob();
        final session = phone.shareSession(server);
        final message = await receive(timeline, session, 'really Bob');
        expect(message.protection, Protection.confirmed);

        (listed['device_keys']! as Map<String, Object?>)[bob] =
            <String, Map<String, Object?>>{};
        await listAgain();
        await close();
        final again = await (await open()).openTimeline(roomId);
        expect(
          (await again.message('really Bob')).protection,
          Protection.confirmed,
        );
      });

      test('also when it is shown for the first time later', () async {
        final timeline = await chatWithBob();
        await timeline.close();
        final first = phone.shareSession(server);
        final second = phone.shareSession(server);
        server.pushRoom(
          timeline: [
            first.message('one', sender: bob),
            second.message('two', sender: bob),
          ],
        );
        await until(
          account!.chatUpdates,
          () => account!.chats,
          (chats) => switch (chats.single.lastMessage?.content) {
            TextContent(:final text) => text == 'two',
            _ => false,
          },
        );
        await close();
        final again = await (await open()).openTimeline(roomId);
        expect((await again.message('one')).protection, Protection.confirmed);
        expect((await again.message('two')).protection, Protection.confirmed);
      });

      test('not with the keys of a stranger', () async {
        final timeline = await chatWithBob();
        final session = FakeDevice(mallory, 'OTHER').shareSession(server);
        final message = await receive(timeline, session, 'pay Mallory');
        expect(message.protection, Protection.unconfirmed);
        expect(
          account!.chats.single.lastMessage!.protection,
          Protection.unconfirmed,
        );
      });

      test('not for a member who passes the keys on', () async {
        final identity = PkSigning();
        final signing = PkSigning();
        final other = FakeDevice(mallory, 'OTHER');
        (listed['device_keys']! as Map<String, Object?>)[mallory] = {
          'OTHER': other.keys(signedBy: signing),
        };
        (listed['master_keys']! as Map<String, Object?>)[mallory] =
            crossSigningKey(mallory, identity, ['master']);
        (listed['self_signing_keys']!
            as Map<String, Object?>)[mallory] = crossSigningKey(
          mallory,
          signing,
          ['self_signing'],
          signedBy: identity,
        );
        final timeline = await chatWithBob();
        final client = account!.sdkClient!;
        server.pushRoom(state: [member(mallory)]);
        while (!(client
                .userDeviceKeys[mallory]
                ?.deviceKeys['OTHER']
                ?.encryptToDevice ??
            false)) {
          await client.updateUserDeviceKeys(
            additionalUsers: {const UserId(mallory)},
          );
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        final session = phone.shareSession(server);
        await receive(timeline, session, 'first by Bob');
        final passedOn = client.onToDeviceEvent.stream.first;
        other.shareSession(server, relayed: session);
        await passedOn;
        server.pushRoom(
          timeline: [session.message('words of Bob', sender: mallory)],
        );
        await timeline.message('words of Bob');
        // Whatever is noted late.
        server.pushRoom(timeline: [text('later')]);
        await timeline.message('later', Delivery.sent);
        final words = await timeline.message('words of Bob');
        expect(words.senderId, mallory);
        expect(words.protection, Protection.unconfirmed);
        final first = await timeline.message('first by Bob');
        expect(first.protection, Protection.confirmed);
        // Nor for one that nobody else is confirmed for.
        addThief(PkSigning());
        await client.updateUserDeviceKeys(additionalUsers: {const UserId(bob)});
        final open = thief.shareSession(server);
        await receive(timeline, open, 'from an open device');
        final again = client.onToDeviceEvent.stream.first;
        other.shareSession(server, relayed: open);
        await again;
        server.pushRoom(
          timeline: [open.message('also not mine', sender: mallory)],
        );
        await timeline.message('also not mine');
        server.pushRoom(timeline: [text('last')]);
        await timeline.message('last', Delivery.sent);
        final borrowed = await timeline.message('also not mine');
        expect(borrowed.protection, Protection.unconfirmed);
        // Control: a session of her own is hers.
        server.pushRoom(
          timeline: [
            other.shareSession(server).message('of my own', sender: mallory),
          ],
        );
        await timeline.shows(
          (s) => s.messages.any(
            (m) =>
                m.senderId == mallory && m.protection == Protection.confirmed,
          ),
        );
      });

      test('not from an unsigned device', () async {
        addThief(PkSigning());
        final timeline = await chatWithBob();
        final session = thief.shareSession(server);
        final message = await receive(timeline, session, 'pay Mallory');
        expect(message.protection, Protection.unconfirmed);
      });

      test('not when it belongs to another chat', () async {
        final timeline = await chatWithBob();
        final session = phone.shareSession(server, chat: '!x:example.test');
        final message = session.message('yes', sender: bob);
        server.pushRoom(timeline: [message]);
        await timeline.shows((s) => s.messages.length == 2);
        await close();
        // Read again, the SDK no longer looks at the chat of the key.
        final again = await (await open()).openTimeline(roomId);
        expect(
          again.state.messages.map((m) => m.protection),
          isNot(contains(Protection.confirmed)),
        );
      });
    });
  });

  test('a message deleted in a broken way does not stop the chat', () async {
    final timeline = await chat();
    server.pushRoom(
      timeline: [
        event(
          'm.room.message',
          {},
          unsigned: {
            'redacted_because': {'type': 5, 'sender': 'nobody'},
          },
        ),
        text('later'),
      ],
    );
    await timeline.message('later', Delivery.sent);
    expect(
      timeline.state.messages.map((m) => m.content),
      contains(isA<RedactedContent>()),
    );
  });

  test('a name that is no text does not stop the chat list', () async {
    final account = await open();
    await account.signInTo(server);
    await account.receiveChat(server, [text('first')]);
    server.pushRoom(
      heroes: [bob],
      state: [
        event(
          'm.room.member',
          {'membership': 'join', 'displayname': 5},
          sender: bob,
          stateKey: bob,
        ),
      ],
      timeline: [text('second', sender: bob)],
    );
    final chats = await until(
      account.chatUpdates,
      () => account.chats,
      (chats) => chats.single.lastMessage?.senderId == bob,
    );
    expect(chats.single.people, ['bob']);
    expect(chats.single.lastMessage!.senderName, 'bob');
  });
}
