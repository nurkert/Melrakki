// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart'
    show EventId, Membership, RoomId, StateEvent, UserId;

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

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
    List<Map<String, Object?>>? timeline,
  }) async {
    final account = await open();
    await account.signInTo(server);
    await account.receiveChat(
      server,
      timeline ?? [text('first')],
      state: state,
    );
    return account.openTimeline(roomId);
  }

  Iterable<Call> sent() => server
      .called('/rooms/')
      .where((c) => c.path.contains('/send/') && c.method == 'PUT');

  void refuseMessages() => server.overrides['/rooms/'] = (call) =>
      call.path.contains('/send/')
      ? (403, {'errcode': 'M_FORBIDDEN'})
      : (200, <String, Object?>{});

  test('shows text, deleted, unreadable and unknown messages', () async {
    final deleted = event(
      'm.room.message',
      {},
      sender: '@bob:example.test',
      unsigned: {
        'redacted_because': event('m.room.redaction', {'redacts': 'x'}),
      },
    );
    final timeline = await chat(
      state: [
        member('@bob:example.test', name: 'Bob'),
        encryption(),
      ],
      timeline: [
        text('without protection', sender: '@bob:example.test'),
        deleted,
        event('m.room.encrypted', {
          'algorithm': 'm.megolm.v1.aes-sha2',
          'ciphertext': 'invented',
          'session_id': 'invented',
          'sender_key': 'invented',
        }, sender: '@bob:example.test'),
        event('m.room.message', {'msgtype': 'm.location', 'body': 'x'}),
        event('m.room.topic', {'topic': 'not a message'}, stateKey: ''),
      ],
    );
    final messages = timeline.state.messages.reversed.toList();
    expect(messages.map((m) => m.content), [
      isA<TextContent>().having((c) => c.text, 'text', 'without protection'),
      isA<RedactedContent>(),
      isA<UndecryptableContent>(),
      isA<UnsupportedContent>(),
    ]);
    expect(messages.map((m) => m.protection), [
      Protection.none,
      Protection.unconfirmed,
      Protection.unconfirmed,
      Protection.none,
    ]);
    expect(messages.first.senderName, 'Bob');
    expect(messages.map((m) => m.delivery), [null, null, null, Delivery.sent]);
    expect(account!.chats.single.isEncrypted, isTrue);
  });

  test('tells members with the same name apart', () async {
    final timeline = await chat(
      state: [
        member('@bob:example.test', name: 'Bob'),
        // Looks the same, but is somebody else.
        member('@eve:evil.test', name: '\u200Bbob '),
        member('@carol:example.test', name: 'Carol'),
        member('@dave:example.test', name: '@bob:example.test'),
        member('@fay:example.test', name: '\u2800'),
      ],
      timeline: [
        for (final name in ['bob', 'carol', 'dave', 'fay'])
          text('from $name', sender: '@$name:example.test'),
        text('from eve', sender: '@eve:evil.test'),
        text('mine'),
      ],
    );
    expect(
      {
        for (final m in timeline.state.messages)
          (m.content as TextContent).text: (m.senderName, m.isNameShared),
      },
      {
        'from bob': ('Bob', true),
        'from eve': ('bob', true),
        'from carol': ('Carol', false),
        'from dave': ('@bob:example.test', true),
        'from fay': ('fay', false),
        'mine': ('Alice', false),
      },
    );
  });

  test('a name is shared as long as somebody else has it', () async {
    const bob = '@bob:example.test';
    const eve = '@eve:evil.test';
    final first = text('from bob', sender: bob);
    final timeline = await chat(
      state: [member(bob, name: 'Bob')],
      timeline: [first],
    );
    expect(timeline.state.messages.single.isNameShared, isFalse);
    // Somebody comes later and takes the name.
    server.pushRoom(
      state: [member(eve, name: 'BOB')],
      timeline: [
        event('m.room.message', {
          'msgtype': 'm.text',
          'body': 'answer',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': first['event_id']},
          },
        }, sender: eve),
      ],
    );
    final both = await timeline.shows(
      (s) => s.messages.length == 2 && s.messages.last.isNameShared,
    );
    expect(both.messages.first.isNameShared, isTrue);
    expect(both.messages.first.replyTo!.message!.isNameShared, isTrue);
    server.pushRoom(state: [member(eve, name: 'Eve')]);
    final again = await timeline.shows(
      (s) => s.messages.every((m) => !m.isNameShared),
    );
    expect(again.messages.first.senderName, 'Eve');
    expect(again.messages.first.replyTo!.message!.isNameShared, isFalse);

    // The SDK also takes in members without telling anybody.
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/members'] = (_) => (
      200,
      {
        'chunk': [
          member(bob, name: 'Bob'),
          member('@mallory:evil.test', name: 'bob'),
        ],
      },
    );
    await account!.sdkClient!.rooms.single.requestParticipants(
      [Membership.join],
      true,
      true,
      true,
    );
    server.pushRoom(timeline: [text('later', sender: eve)]);
    await timeline.message('later');
    expect(timeline.state.messages.last.isNameShared, isTrue);
  });

  test('marks as read without telling the others', () async {
    final timeline = await chat(
      state: [member('@bob:example.test', name: 'Bob')],
      timeline: [text('hello', sender: '@bob:example.test')],
    );
    final newest = timeline.state.messages.first.id;
    await account!.markRead(roomId, tellOthers: false);
    // It is stored now and goes to the server after that.
    bool isMark(Call c) => c.path.endsWith('/read_markers');
    for (var i = 0; !server.calls.any(isMark); i++) {
      expect(i, lessThan(1000), reason: 'the server is never told');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final body = server.calls.lastWhere(isMark).body;
    expect(body['m.fully_read'], newest);
    expect(body['m.read.private'], newest);
    expect(body, isNot(contains('m.read')));
    expect(account!.chats.single.unread, 0);
    await expectLater(
      account!.markRead('!other:example.test', tellOthers: false),
      failsWith(AccountFailure.refused),
    );
  });

  test('loads older messages', () async {
    final timeline = await chat();
    expect(timeline.state.hasOlder, isTrue);
    server.overrides['/rooms/'] = (call) => (
      200,
      {
        'start': 'before',
        'end': 'long before',
        'chunk': [text('older')],
      },
    );
    await timeline.loadOlder();
    await timeline.loadOlder();
    expect(await timeline.message('older', Delivery.sent), isNotNull);
  });

  test('commands in a text are only text', () async {
    final timeline = await chat();
    await timeline.send('/create @bob:example.test');
    await timeline.message('/create @bob:example.test', Delivery.sent);
    expect(server.called('/createRoom'), isEmpty);
    expect(sent().single.body, {
      'msgtype': 'm.text',
      'body': '/create @bob:example.test',
      // Bob is not called because his name is in it.
      'm.mentions': <String, Object?>{},
      // The name of a server could be taken for a link.
      'm.url_previews': <Object?>[],
      'com.beeper.linkpreviews': <Object?>[],
    });
  });

  test('a refused message can be sent again or taken back', () async {
    final timeline = await chat();
    refuseMessages();
    await timeline.send('one');
    await timeline.send('number two');
    final one = await timeline.message('one', Delivery.failed);
    final two = await timeline.message('number two', Delivery.failed);
    server.overrides.clear();
    await timeline.retry(one.id);
    await timeline.message('one', Delivery.sent);
    await timeline.cancel(two.id);
    expect(timeline.state.messages.map((m) => m.id), isNot(contains(two.id)));
    await close();
    // The space keeps it apart from the random letters of the keys.
    expect(await storage.dump(), isNot(contains('number two')));
  });

  test('offline a message waits and goes out by itself', () async {
    final timeline = await chat();
    server.goOffline();
    await account!.reaches(AccountState.offline);
    await timeline.send('waiting');
    await timeline.message('waiting', Delivery.sending);
    server.isOnline = true;
    await timeline.message('waiting', Delivery.sent);
  });

  test('a waiting message can be taken back', () async {
    final timeline = await chat();
    server.goOffline();
    await account!.reaches(AccountState.offline);
    await timeline.send('never');
    final message = await timeline.message('never', Delivery.sending);
    await timeline.cancel(message.id);
    server.isOnline = true;
    await account!.reaches(AccountState.online);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(sent(), isEmpty);
    expect(timeline.state.messages, hasLength(1));
    await close();
    expect(await storage.dump(), isNot(contains('never')));
  });

  test('taking back too late keeps the message as sent', () async {
    final timeline = await chat();
    final accepted = Future<void>.delayed(const Duration(milliseconds: 300));
    server.overrides['/rooms/'] = (call) async {
      await accepted;
      return (200, {'event_id': r'$accepted'});
    };
    await timeline.send('too fast');
    final message = await timeline.message('too fast', Delivery.sending);
    // Until the request is on its way.
    while (sent().isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await timeline.cancel(message.id);
    expect(
      (await timeline.message('too fast', Delivery.sent)).id,
      r'$accepted',
    );
  });

  test('taking back does not wait for the messages before it', () async {
    final timeline = await chat();
    server.goOffline();
    await account!.reaches(AccountState.offline);
    await timeline.send('one');
    await timeline.send('taken back');
    final two = await timeline.message('taken back', Delivery.sending);
    await timeline.cancel(two.id).timeout(const Duration(seconds: 1));
    // Nor would it come back if the program was killed now.
    final killed = storage.snapshot();
    addTearDown(killed.delete);
    expect(
      await killed.dump(),
      allOf(contains('one'), isNot(contains('taken back'))),
    );
    String? last() => switch (account!.chats.single.lastMessage?.content) {
      TextContent(:final text) => text,
      final other => '$other',
    };
    await until(account!.chatUpdates, last, (text) => text == 'one');

    server.isOnline = true;
    await timeline.message('one', Delivery.sent);
    await timeline.send('three');
    await timeline.message('three', Delivery.sent);
    expect(sent().map((c) => c.body['body']), ['one', 'three']);
    expect(last(), 'three');
    expect(timeline.state.messages, hasLength(3));
    await close();
    expect(await storage.dump(), isNot(contains('taken back')));
  });

  test('a sent message survives a kill right afterwards', () async {
    final timeline = await chat();
    server.goOffline();
    await account!.reaches(AccountState.offline);
    await timeline.send('just stored');
    final killed = storage.snapshot();
    addTearDown(killed.delete);
    expect(await killed.dump(), contains('just stored'));
  });

  group('after a gap in the sync', () {
    test('unsent messages are still there', () async {
      final timeline = await chat();
      refuseMessages();
      await timeline.send('failed');
      final failed = await timeline.message('failed', Delivery.failed);
      server.goOffline();
      await account!.reaches(AccountState.offline);
      await timeline.send('waiting');
      server.overrides['/rooms/'] = (call) => call.path.contains('/send/')
          ? (502, 'no answer')
          : (200, {'start': 'x', 'chunk': <Object?>[]});
      server
        ..isOnline = true
        ..pushRoom(timeline: [text('newest')], gapFrom: 'newer');
      final state = await timeline.shows(
        (s) =>
            s.messages.length == 3 &&
            s.messages.any(
              (m) => switch (m.content) {
                TextContent(:final text) => text == 'newest',
                _ => false,
              },
            ),
      );
      expect(
        state.messages.map((m) => m.delivery),
        unorderedEquals([Delivery.failed, Delivery.sending, Delivery.sent]),
      );
      server.overrides.clear();
      await timeline.message('waiting', Delivery.sent);
      await timeline.retry(failed.id);
      await timeline.message('failed', Delivery.sent);
    });

    test('the messages in the gap can be loaded', () async {
      final timeline = await chat();
      final answer = Completer<void>();
      server.overrides['/rooms/'] = (call) async {
        final from = call.url.queryParameters['from'];
        if (from == 'before') await answer.future;
        return (
          200,
          {
            'start': from,
            'end': ?{'before': 'x', 'newer': 'before again'}[from],
            'chunk': [
              if (from == 'before') text('old'),
              if (from == 'newer') text('in the gap'),
            ],
          },
        );
      };
      // The answer comes after the sync that says that there is a gap.
      final loading = timeline.loadOlder();
      while (server.called('/rooms/').isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      server.pushRoom(timeline: [text('newest')], gapFrom: 'newer');
      await timeline.message('newest', Delivery.sent);
      answer.complete();
      await loading;
      await timeline.message('in the gap', Delivery.sent);
      expect(
        [
          for (final message in timeline.state.messages)
            (message.content as TextContent).text,
        ],
        ['newest', 'in the gap'],
      );
      expect(timeline.state.hasOlder, isTrue);
    });
  });

  test('closing sends nothing more', () async {
    final timeline = await chat();
    final answer = Completer<void>();
    server.overrides['/rooms/'] = (_) async {
      await answer.future;
      return (200, {'event_id': r'$sent'});
    };
    await timeline.send('one');
    await timeline.send('two');
    while (sent().isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final client = account!.sdkClient!;
    await close();
    answer.complete();
    // As the SDK does when it is this message's turn.
    unawaited(
      client.sendMessage(const RoomId(roomId), 'm.room.message', 'x', {}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(sent().map((c) => c.body['body']), ['one']);

    server.overrides.clear();
    final again = await (await open()).openTimeline(roomId);
    await again.message('two', Delivery.sent);
    // The server knows the first one by its transaction.
    expect(sent().map((c) => c.body['body']), ['one', 'one', 'two']);
    expect({for (final call in sent()) call.path}, hasLength(2));
  });

  test('an old message that comes again is shown once', () async {
    final all = [for (var i = 0; i < 70; i++) text('message $i')];
    final timeline = await chat(timeline: all);
    server.pushRoom(timeline: [all[10], text('newest')]);
    await timeline.message('newest', Delivery.sent);
    server.overrides['/rooms/'] = (_) =>
        (200, {'start': 'before', 'chunk': <Object?>[]});
    while (timeline.state.hasOlder) {
      await timeline.loadOlder();
    }
    final ids = [for (final message in timeline.state.messages) message.id];
    expect(ids, hasLength(71));
    expect({...ids}, hasLength(71));
  });

  test('loading older messages skips none for unsent ones', () async {
    final words = [for (var i = 0; i < 70; i++) 'message $i'];
    final first = await chat(timeline: [...words.map(text)]);
    server.overrides['/rooms/'] = (call) => call.path.contains('/send/')
        ? (403, {'errcode': 'M_FORBIDDEN'})
        // The beginning of the chat comes without a position.
        : (
            200,
            {
              'start': 'before',
              'chunk': [text('the very first')],
            },
          );
    for (final word in ['a', 'b', 'c']) {
      await first.send(word);
      await first.message(word, Delivery.failed);
    }
    await first.close();
    final timeline = await account!.openTimeline(roomId);
    while (timeline.state.hasOlder) {
      await timeline.loadOlder();
    }
    await timeline.message('the very first', Delivery.sent);
    expect(
      [
        for (final message in timeline.state.messages)
          (message.content as TextContent).text,
      ],
      ['c', 'b', 'a', ...words.reversed, 'the very first'],
    );
  });

  test('an encrypted message waits while the password is needed', () async {
    const bob = '@bob:example.test';
    final timeline = await chat(state: [encryption(), member(bob)]);
    server.endSession(soft: true);
    await account!.reaches(AccountState.passwordNeeded);
    final calls = server.calls.length;
    await timeline.send('patient');
    // Longer than the SDK waits before it tries again.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await timeline.message('patient', Delivery.sending);
    expect(server.calls, hasLength(calls));
    await account!.continueSession(password);
    await timeline.message('patient', Delivery.sent);
  });

  for (final (status, code) in [(500, 'M_UNKNOWN'), (401, 'M_UNKNOWN_TOKEN')]) {
    test('an answer of $status is not a refusal', () async {
      final timeline = await chat();
      server.overrides['/rooms/'] = (_) => (status, {'errcode': code});
      await timeline.send('patient');
      while (sent().isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await timeline.message('patient', Delivery.sending);
      server.overrides.clear();
      server.push({});
      await timeline.message('patient', Delivery.sent);
    });
  }

  test('a message still goes out after two days', () async {
    final timeline = await chat();
    server.goOffline();
    await account!.reaches(AccountState.offline);
    await timeline.send('patient');
    await timeline.send('last');
    await close();
    await storage.inspect('matrix', (db) async {
      for (final table in ['box_events', 'box_rooms']) {
        for (final row in await db.query(table)) {
          final aged = (row['v']! as String).replaceAllMapped(
            RegExp(r'"origin_server_ts":(\d+)'),
            (m) =>
                '"origin_server_ts":'
                '${int.parse(m[1]!) - const Duration(days: 2).inMilliseconds}',
          );
          await db.update(
            table,
            {'v': aged},
            where: 'k = ?',
            whereArgs: [row['k']],
          );
        }
      }
    });
    server.isOnline = true;
    final again = await (await open()).openTimeline(roomId);
    await again.message('last', Delivery.sent);
    expect(sent().map((c) => c.body['body']), ['patient', 'last']);
  });

  test('unsent messages go out in order after a restart', () async {
    final timeline = await chat();
    refuseMessages();
    await timeline.send('failed');
    await timeline.message('failed', Delivery.failed);
    server.goOffline();
    await account!.reaches(AccountState.offline);
    for (final word in ['one', 'two', 'three']) {
      await timeline.send(word);
    }
    final id = (await timeline.message('one', Delivery.sending)).id;
    await close();

    server
      ..overrides.clear()
      ..isOnline = true
      ..calls.clear();
    final again = await (await open()).openTimeline(roomId);
    await again.send('new');
    await again.message('new', Delivery.sent);
    expect(sent().map((c) => c.body['body']), ['one', 'two', 'three', 'new']);
    // The same ID, so the server can drop one it already has.
    expect(sent().first.path, endsWith('/$id'));
    // What had failed waits for the user.
    await again.message('failed', Delivery.failed);
  });

  group('encryption', () {
    test('is part of every new chat', () async {
      final account = await open();
      await account.signInTo(server);
      final client = account.sdkClient!;
      Map<String, Object?> algorithm(Call call) =>
          ((call.body['initial_state']! as List<Object?>).single!
                  as Map<String, Object?>)['content']!
              as Map<String, Object?>;

      await client.createRoom();
      await client.createSpace(waitForSync: false);
      await client.createGroupChat(enableEncryption: false, waitForSync: false);
      // Bob has no keys: this is where the SDK would leave it out.
      await client.startDirectChat(
        const UserId('@bob:example.test'),
        waitForSync: false,
      );
      await client.createRoom(
        initialState: [
          StateEvent(type: 'm.room.encryption', content: {'algorithm': 'none'}),
        ],
      );
      final calls = server.called('/createRoom').toList();
      expect(calls, hasLength(5));
      for (final call in calls) {
        expect(algorithm(call), {'algorithm': 'm.megolm.v1.aes-sha2'});
      }
    });

    test('a server that leaves it out is noticed', () async {
      final account = await open();
      await account.signInTo(server);
      final creating = account.createChat(['@bob:example.test']);
      await account.receiveChat(server, []);
      await expectLater(creating, failsWith(AccountFailure.refused));
    });

    test('plain text never goes to an encrypted chat', () async {
      await chat(state: [encryption()]);
      await expectLater(
        account!.sdkClient!.sendMessage(
          const RoomId(roomId),
          'm.room.message',
          'id',
          {'body': 'plain'},
        ),
        throwsA(anything),
      );
      expect(sent(), isEmpty);
    });

    test('cannot be switched off afterwards', () async {
      final timeline = await chat(state: [encryption()]);
      server.pushRoom(timeline: [encryption(null), text('after')]);
      await timeline.message('after', Delivery.sent);
      expect(account!.chats.single.isEncrypted, isTrue);
      await timeline.send('hidden');
      await timeline.message('hidden', Delivery.sent);
      expect(sent().single.path, contains('/send/m.room.encrypted/'));
      expect('${sent().single.body}', isNot(contains('hidden')));
    });

    test('new keys count as not backed up until the user says so', () async {
      final timeline = await chat(state: [encryption()]);
      await timeline.send('hidden');
      await timeline.message('hidden', Delivery.sent);
      await expectLater(
        account!.signOut(),
        failsWith(AccountFailure.keysNotBackedUp),
      );
      expect(account!.state, AccountState.online);
      await account!.signOut(loseKeys: true);
      expect(account!.state, AccountState.signedOut);
      await expectLater(
        timeline.send('closed'),
        failsWith(AccountFailure.wrongState),
      );
    });

    test('stops at a changed identity until it is confirmed', () async {
      const bob = '@bob:example.test';
      void setIdentity(String key) => server.overrides['/keys/query'] = (_) => (
        200,
        {
          'device_keys': {bob: <String, Object?>{}},
          'master_keys': {
            bob: {
              'user_id': bob,
              'usage': ['master'],
              'keys': {'ed25519:$key': key},
            },
          },
        },
      );
      final first = 'A' * 43;
      final second = 'B' * 42 + 'A';
      setIdentity(first);
      final timeline = await chat(state: [encryption(), member(bob)]);
      await timeline.shows(
        (s) => s.issues.any((i) => i.problem == RecipientProblem.noKeys),
      );
      await timeline.send('before');
      await timeline.message('before', Delivery.sent);

      setIdentity(second);
      server.push({
        'device_lists': {
          'changed': [bob],
        },
      });
      final issue = (await timeline.shows(
        (s) =>
            s.issues.any((i) => i.problem == RecipientProblem.identityChanged),
      )).issues.single;
      expect((issue.userId, issue.identity), (bob, second));
      await expectLater(
        timeline.send('to whom?'),
        failsWith(AccountFailure.identityChanged),
      );
      expect(sent(), hasLength(1));

      await expectLater(
        account!.confirmIdentity(bob, first),
        failsWith(AccountFailure.identityChanged),
      );
      await account!.confirmIdentity(bob, second);
      await timeline.send('after');
      await timeline.message('after', Delivery.sent);
      expect(sent(), hasLength(2));
    });

    test('files are not kept outside of the database', () async {
      await chat();
      final database = account!.sdkClient!.database;
      expect(database.supportsFileStoring, isFalse);
      expect(
        storage.directory.listSync().map((f) => f.path.split('/').last),
        everyElement(
          matches(r'^matrix(_trust|_work|_files|_search)?\.db(-wal|-shm)?$'),
        ),
      );
      expect(
        await database.getEventById(
          const EventId(''),
          account!.sdkClient!.rooms.single,
        ),
        isNull,
      );
    });
  });
}
