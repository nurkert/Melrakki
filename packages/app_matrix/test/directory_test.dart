// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';
const invited = '!invited:example.test';
const refused = (403, {'errcode': 'M_FORBIDDEN'});

/// Finding and entering chats, with a server and strangers that say odd things.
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

  Future<ChatDirectory> open() async {
    account = await storage.openAccount(httpClient: server);
    return account!.directory;
  }

  Future<ChatDirectory> signIn() async {
    final directory = await open();
    await account!.signInTo(server);
    return directory;
  }

  Future<ChatDirectory> restart() async {
    await account!.close();
    return open();
  }

  Future<Entries> waits(bool Function(Entries entries) test) => until(
    account!.directory.entryUpdates,
    () => account!.directory.entries,
    test,
  );

  Future<Invitation> invitation() async =>
      (await waits((e) => e.invitations.isNotEmpty)).invitations.single;

  Map<String, Object?> state(String type, Map<String, Object?> content) => {
    'type': type,
    'sender': bob,
    'state_key': '',
    'content': content,
  };

  /// All later syncs have arrived too.
  Future<void> settle() async {
    server.pushAccountData('invented.marker', {'at': server.calls.length});
    final syncs = server.called('/sync').length;
    await until<void>(
      Stream<void>.periodic(const Duration(milliseconds: 10)),
      () {},
      (_) => server.called('/sync').length > syncs + 1,
    );
  }

  group('an invitation', () {
    test('shows who sent it and loads nothing', () async {
      await signIn();
      // What is asked for after every sign-in, whoever invites: the identity,
      // as long as the server has not said that there is none, and once more
      // the page for the account.
      await account!.ownIdentity.reaches(IdentityState.missing);
      await until<void>(
        Stream<void>.periodic(const Duration(milliseconds: 10)),
        () {},
        (_) => server.called('/auth_metadata').length == 2,
      );
      final calls = server.calls.length;
      server.pushInvite(
        isDirect: true,
        state: [
          state('m.room.name', {'name': 'Free\u202E money\n\n'}),
          state('m.room.topic', {'topic': 'one\u202E\ntwo${'x' * 9000}'}),
          state('m.room.avatar', {'url': 'mxc://example.test/picture'}),
          state('m.room.encryption', {'algorithm': 'm.megolm.v1.aes-sha2'}),
          {
            ...state('m.room.member', {
              'membership': 'join',
              'displayname': '@alice:example.test\u200B',
              'avatar_url': 'mxc://example.test/face',
            }),
            'state_key': bob,
          },
        ],
      );
      final shown = await invitation();
      expect(shown.chatId, invited);
      expect(shown.inviter, const Person(bob, '@alice:example.test'));
      expect(shown.name, 'Free money');
      expect(shown.topic, startsWith('one\ntwo'));
      expect(shown.topic!.length, lessThanOrEqualTo(4000));
      expect((shown.isDirect, shown.isEncrypted), (true, true));
      expect(shown.wasAskedFor, isFalse);
      expect(account!.chats, isEmpty);
      await settle();
      // What a sync gives rise to can begin a moment after it.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final later = server.calls.skip(calls);
      // The SDK looks after the user's own keys at times.
      expect(
        later.where((c) => c.path != '/sync' && !c.path.startsWith('/keys/')),
        isEmpty,
      );
      expect('${later.map((c) => c.body)}', isNot(contains('bob')));

      // The same after a start without the server.
      server.goOffline();
      await restart();
      expect(
        await waits((e) => e.invitations.any((i) => i.topic != null)),
        Entries(invitations: [shown]),
      );
    });

    test('is no chat yet', () async {
      await signIn();
      server.pushInvite();
      await invitation();
      for (final action in <Future<void> Function()>[
        () => account!.openTimeline(invited),
        () => account!.openSettings(invited),
        () => account!.markRead(invited, tellOthers: true),
        () => account!.markUnread(invited),
        () => account!.setNotices(invited, ChatNotices.none),
        () => account!.leave(invited),
        () => account!.directory.linkTo(invited),
      ]) {
        await expectLater(action(), failsBecause(RefusalReason.notFound));
      }
    });

    test('with odd content, or from nobody', () async {
      await signIn();
      server
        ..pushInvite(chat: '!nobody:example.test', inviter: 'nobody')
        ..pushInvite(chat: '!odd:example.test', inviter: '@b\u202Eob:e.test')
        ..pushInvite(
          chat: '!own:example.test',
          state: [
            {'type': 3},
          ],
        )
        ..pushInvite(
          state: [
            state('m.room.name', {'name': 5}),
            state('m.room.topic', {
              'topic': ['x'],
            }),
            {
              ...state('m.room.member', {'membership': 7, 'displayname': {}}),
              'state_key': bob,
            },
          ],
        );
      final shown = await invitation();
      expect(
        shown,
        const Invitation(
          chatId: invited,
          inviter: Person(bob, 'bob'),
          name: null,
          topic: null,
          isDirect: false,
          isEncrypted: false,
        ),
      );
    });

    test('says nothing any more once the chat speaks for itself', () async {
      final directory = await signIn();
      server.pushInvite(
        state: [
          state('m.room.topic', {'topic': 'invented by the inviter'}),
          state('m.room.encryption', {'algorithm': 'invented'}),
        ],
      );
      await invitation();
      server.overrides['/join/'] = (_) {
        server.pushOther('join', invited, {
          'state': {
            'events': [member(userId), member(bob), encryption()],
          },
        });
        return (200, {'room_id': invited});
      };
      expect(await directory.accept(invited), invited);
      expect(directory.entries, Entries());
      expect(account!.chats.single.isEncrypted, isTrue);
      final settings = await account!.openSettings(invited);
      expect(settings.state.topic, isNull);
      // It goes out encrypted, not in a way nobody can read.
      final timeline = await account!.openTimeline(invited);
      await timeline.send('hello');
      await timeline.message('hello', Delivery.sent);
      expect(
        server.called('/rooms/').last.path,
        isNot(contains('m.room.message')),
      );
    });

    test('does not make a plain chat pass for an encrypted one', () async {
      await signIn();
      server.pushInvite(state: [encryption()]);
      expect((await invitation()).isEncrypted, isTrue);
      server.overrides['/join/'] = (_) {
        server.pushOther('join', invited, {
          'state': {
            'events': [member(userId), member(bob)],
          },
        });
        return (200, {'room_id': invited});
      };
      await account!.directory.accept(invited);
      expect(account!.chats.single.isEncrypted, isFalse);
      await restart();
      expect(account!.chats.single.isEncrypted, isFalse);
    });

    test('to a chat that is gone can only be declined', () async {
      final directory = await signIn();
      server.pushInvite();
      await invitation();
      server.overrides['/join/'] = (_) => (404, {'errcode': 'M_UNKNOWN'});
      await expectLater(
        directory.accept(invited),
        failsBecause(RefusalReason.notFound),
      );
      expect(directory.entries.invitations, hasLength(1));
      server.overrides['/rooms/'] = (_) => (404, {'errcode': 'M_UNKNOWN'});
      await directory.decline(invited);
      expect(directory.entries, Entries());
      expect(
        server.called('/user/').where((c) => c.path.contains('ignored')),
        isEmpty,
      );
      await restart();
      expect(directory.entries, Entries());
      await expectLater(
        directory.decline(invited),
        failsWith(AccountFailure.wrongState),
      );
      await expectLater(
        account!.directory.decline(invited),
        failsBecause(RefusalReason.notFound),
      );
    });

    test('stays when declining fails', () async {
      final directory = await signIn();
      server.pushInvite();
      await invitation();
      server.overrides['/rooms/'] = (_) => refused;
      await expectLater(
        directory.decline(invited),
        failsBecause(RefusalReason.notAllowed),
      );
      server.isOnline = false;
      await expectLater(
        directory.decline(invited),
        failsWith(AccountFailure.unreachable),
      );
      expect(directory.entries.invitations, hasLength(1));
    });

    test('of an ignored person never shows', () async {
      final directory = await signIn();
      server.pushInvite();
      await invitation();
      await directory.decline(invited, ignoreInviter: true);
      expect(account!.ignoredPeople, {bob});
      final ignored = server.calls.lastWhere(
        (c) => c.method == 'PUT' && c.path.contains('ignored'),
      );
      expect(ignored.body, {
        'ignored_users': {bob: <String, Object?>{}},
      });
      final left = server.calls.lastWhere((c) => c.path.endsWith('/leave'));
      expect(
        server.calls.indexOf(ignored),
        lessThan(server.calls.indexOf(left)),
      );
      server
        ..pushInvite()
        ..pushInvite(chat: '!other:example.test', inviter: carol);
      final shown = await invitation();
      expect(shown.inviter.id, carol);
    });
  });

  group('asking to join', () {
    final link = RoomLink('#club:example.test', servers: const ['a.test']);

    test('stays noted until there is an answer', () async {
      var directory = await signIn();
      server.overrides['/knock/'] = (_) => (200, {'room_id': invited});
      await directory.askToJoin(link, reason: ' please ');
      final call = server.called('/knock/').single;
      expect(call.path, '/knock/%23club%3Aexample.test');
      expect(call.url.queryParametersAll['via'], ['a.test']);
      expect(call.body, {'reason': 'please'});
      const request = JoinRequest(invited, name: '#club:example.test');
      expect(directory.entries.requests, [request]);

      directory = await restart();
      expect(directory.entries.requests, [request]);
      server.pushInvite();
      expect((await invitation()).wasAskedFor, isTrue);
      expect(directory.entries.requests, isEmpty);
      // The others said no after all.
      server.pushOther('leave', invited);
      await waits((e) => e == Entries());
      directory = await restart();
      expect(directory.entries, Entries());
    });

    test('on another device shows too, and can be taken back', () async {
      final directory = await signIn();
      server
        ..pushOther('knock', 'nonsense')
        ..pushOther('knock', invited, {
          'knock_state': {
            'events': [
              state('m.room.name', {'name': 'Cl\u202Eub'}),
            ],
          },
        });
      await waits((e) => e.requests.isNotEmpty);
      expect(directory.entries.requests, const [
        JoinRequest(invited, name: 'Club'),
      ]);
      server.overrides['/rooms/'] = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED'});
      await expectLater(
        directory.withdraw(invited),
        failsWith(AccountFailure.tooManyAttempts),
      );
      // Somebody has answered in the meantime.
      server.overrides['/rooms/'] = (_) => refused;
      await directory.withdraw(invited);
      expect(directory.entries, Entries());
      await expectLater(
        directory.withdraw(invited),
        failsBecause(RefusalReason.notFound),
      );
    });

    test('is refused as the server says', () async {
      final directory = await signIn();
      server.overrides['/knock/'] = (_) => refused;
      await expectLater(
        directory.askToJoin(link),
        failsBecause(RefusalReason.notAllowed),
      );
      await expectLater(
        directory.askToJoin(link, reason: 'x' * 501),
        failsBecause(RefusalReason.tooLong),
      );
      expect(directory.entries, Entries());
    });
  });

  group('people', () {
    test('are found without what the server cannot mean', () async {
      final directory = await signIn();
      server.overrides['/user_directory/search'] = (_) => (
        200,
        {
          'results': [
            // One of these would make the SDK drop the whole answer.
            {'user_id': bob, 'display_name': 'B\u202Eob', 'avatar_url': '::'},
            {'user_id': bob, 'display_name': 'Bob again'},
            {'user_id': carol, 'display_name': 7},
            {'user_id': userId},
            {'user_id': '@odd\u202E:example.test'},
            {'user_id': 5},
            'nonsense',
            for (var i = 0; i < 100; i++) {'user_id': '@p$i:example.test'},
          ],
        },
      );
      final found = await directory.findPeople(' bo ');
      expect(found.take(2), const [
        FoundPerson(Person(bob, 'Bob')),
        FoundPerson(Person(carol, 'carol')),
      ]);
      expect(found, hasLength(30));
      expect(server.called('/user_directory/').single.body, {
        'search_term': 'bo',
        'limit': 30,
      });
      server.overrides['/user_directory/search'] = (_) => (200, {'results': 3});
      expect(await directory.findPeople('bo'), isEmpty);
      server.overrides['/user_directory/search'] = (_) => (200, '[]');
      await expectLater(
        directory.findPeople('bo'),
        failsWith(AccountFailure.unexpected),
      );
      expect(await directory.findPeople('  '), isEmpty);
    });

    test('by ID or link, also when their server is silent', () async {
      final directory = await signIn();
      server.overrides['/profile/'] = (_) =>
          (200, {'displayname': 'Bob', 'avatar_url': '::'});
      for (final text in [bob, ' https://matrix.to/#/$bob ']) {
        expect(await directory.findPeople(text), const [
          FoundPerson(Person(bob, 'Bob')),
        ]);
      }
      for (final answer in <(int, Object)>[
        (404, {'errcode': 'M_NOT_FOUND'}),
        (502, {'errcode': 'M_UNKNOWN'}),
      ]) {
        server.overrides['/profile/'] = (_) => answer;
        expect(await directory.findPeople(bob), const [
          FoundPerson(Person(bob, 'bob'), isConfirmed: false),
        ]);
      }
      expect(server.called('/user_directory/'), isEmpty);
      server.overrides['/profile/'] = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED'});
      await expectLater(
        directory.findPeople(bob),
        failsWith(AccountFailure.tooManyAttempts),
      );
      server.isOnline = false;
      await expectLater(
        directory.findPeople(bob),
        failsWith(AccountFailure.unreachable),
      );
    });

    test('an endless answer is not read to its end', () async {
      final directory = await signIn();
      server.overrides['/user_directory/search'] = (_) =>
          (200, {'results': <Object?>[], 'more': 'x' * 6000000});
      await expectLater(
        directory.findPeople('bo'),
        failsWith(AccountFailure.unexpected),
      );
    });
  });

  group('a chat with one person', () {
    var next = 0;

    /// New chats get their own ID and come with the next sync.
    void createsChats() => server.overrides['/createRoom'] = (call) {
      final id = '!new${next++}:example.test';
      server.pushOther('join', id, {
        'state': {
          'events': [member(userId), encryption()],
        },
      });
      return (200, {'room_id': id});
    };

    Future<ChatDirectory> withDirect(List<Map<String, Object?>> state) async {
      final directory = await signIn();
      await account!.receiveChat(server, [], state: state);
      server.push({
        'account_data': {
          'events': [
            {
              'type': 'm.direct',
              'content': {
                bob: [roomId, 5],
                'odd': 'content',
              },
            },
          ],
        },
      });
      await until<void>(
        Stream<void>.periodic(const Duration(milliseconds: 10)),
        () {},
        (_) => account!.sdkClient!.directChats.containsKey(bob),
      );
      createsChats();
      return directory;
    }

    test('is taken again if nobody else is in it', () async {
      final directory = await withDirect([encryption(), member(bob)]);
      expect(await directory.startChat(bob), roomId);
      expect(server.called('/createRoom'), isEmpty);
      // Also without the server.
      server.goOffline();
      expect(await directory.startChat(bob), roomId);
    });

    for (final (name, state) in [
      ('not encrypted', [member(bob)]),
      (
        'one somebody else has joined',
        [encryption(), member(bob), member(carol)],
      ),
      (
        'one the person has left',
        [
          encryption(),
          {
            ...member(bob),
            'content': {'membership': 'leave'},
          },
        ],
      ),
    ]) {
      test('is a new one if the old one is $name', () async {
        final directory = await withDirect(state);
        expect(await directory.startChat(bob), isNot(roomId));
        final body = server.called('/createRoom').single.body;
        expect(body['is_direct'], isTrue);
        expect(body['invite'], [bob]);
        expect('${body['initial_state']}', contains('m.megolm.v1.aes-sha2'));
      });
    }

    /// Bob's invitation is not what it says.
    void turnsIntoGroup({bool isEncrypted = true}) =>
        server.overrides['/join/'] = (_) {
          server.pushOther('join', invited, {
            'summary': {
              'm.joined_member_count': 40,
              'm.invited_member_count': 0,
              'm.heroes': [bob, carol],
            },
            'state': {
              'events': [
                member(userId),
                member(bob),
                if (isEncrypted) encryption(),
              ],
            },
          });
          return (200, {'room_id': invited});
        };

    test('is not one because the inviter says so', () async {
      final directory = await signIn();
      server.pushInvite(isDirect: true);
      await invitation();
      turnsIntoGroup();
      await directory.accept(invited);
      final chat = account!.chats.single;
      expect((chat.isDirect, chat.contactId), (false, null));
      expect(chat.people, ['bob', 'carol']);
      expect(
        server.calls.where(
          (c) => c.method == 'PUT' && c.path.endsWith('m.direct'),
        ),
        isEmpty,
      );
    });

    test('is none any more when somebody joins', () async {
      await withDirect([encryption(), member(bob)]);
      Future<Chat> shows(bool isDirect) async => (await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.single.isDirect == isDirect,
      )).single;
      expect((await shows(true)).contactId, bob);
      // Only then the SDK looks at every member.
      await account!.openTimeline(roomId);
      server.pushRoom(timeline: [member(carol)]);
      expect((await shows(false)).contactId, isNull);
      server.pushRoom(
        timeline: [
          {
            ...member(carol),
            'content': {'membership': 'leave'},
          },
        ],
      );
      await shows(true);
      // Known only by the numbers.
      server.pushOther('join', roomId, {
        'summary': {'m.joined_member_count': 3},
      });
      await shows(false);
      server.pushOther('join', roomId, {
        'summary': {
          'm.joined_member_count': 2,
          'm.heroes': [carol],
        },
      });
      await settle();
      expect(account!.chats.single.isDirect, isFalse);
    });

    test('leaves an invitation again that was something else', () async {
      final directory = await signIn();
      createsChats();
      server.pushInvite(isDirect: true, state: [encryption()]);
      await invitation();
      turnsIntoGroup();
      final id = await directory.startChat(bob);
      expect(id, isNot(invited));
      expect(
        server.calls.where(
          (c) => Uri.decodeComponent(c.path) == '/rooms/$invited/leave',
        ),
        hasLength(1),
      );
      expect(account!.chats.map((c) => c.id), isNot(contains(invited)));
    });

    test('two taps start one', () async {
      final directory = await signIn();
      createsChats();
      final [first, second] = await Future.wait([
        directory.startChat(bob),
        directory.startChat(bob),
      ]);
      expect(first, second);
      expect(server.called('/createRoom'), hasLength(1));
      expect(account!.chats.single.isDirect, isTrue);
    });

    test('is not possible with the user or with nonsense', () async {
      final directory = await signIn();
      for (final id in [userId, 'bob', '@bob', '#club:example.test']) {
        await expectLater(
          directory.startChat(id),
          failsBecause(RefusalReason.invalidInput),
        );
      }
      await expectLater(
        account!.createChat(['bob']),
        failsBecause(RefusalReason.invalidInput),
      );
      expect(server.called('/createRoom'), isEmpty);
    });

    test('takes an encrypted invitation of the person', () async {
      final directory = await signIn();
      createsChats();
      server.pushInvite(isDirect: true, state: [encryption()]);
      await invitation();
      server.overrides['/join/'] = (_) => (404, {'errcode': 'M_UNKNOWN'});
      expect(await directory.startChat(bob), isNot(invited));
      expect(server.called('/join/'), hasLength(1));
      server.pushInvite(
        chat: '!plain:example.test',
        inviter: carol,
        isDirect: true,
      );
      await waits((e) => e.invitations.length == 2);
      await directory.startChat(carol);
      expect(server.called('/join/'), hasLength(1));
      expect(server.called('/createRoom'), hasLength(2));
    });
  });

  group('a new group', () {
    void creates(List<Map<String, Object?>> state) =>
        server.overrides['/createRoom'] = (_) {
          server.pushRoom(state: [member(userId), ...state]);
          return (200, {'room_id': roomId});
        };

    /// What the chat starts with, by its type.
    Map<Object?, Object?> initialState() => {
      for (final state
          in server.called('/createRoom').last.body['initial_state']!
              as List<Object?>)
        (state! as Map)['type']: (state as Map)['content'],
    };

    final named = event('m.room.name', {'name': 'Garden'}, stateKey: '');

    test('is encrypted and closed from its first moment', () async {
      final directory = await signIn();
      creates([encryption(), named]);
      final invites = <Object?>[];
      var isTooFast = true;
      server.overrides['/rooms/'] = (call) {
        if (!call.path.endsWith('/invite')) return (200, <String, Object?>{});
        if (isTooFast) {
          isTooFast = false;
          return (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 1});
        }
        invites.add(call.body['user_id']);
        return call.body['user_id'] == carol
            ? refused
            : (200, <String, Object?>{});
      };
      final created = await directory.createGroup(
        const NewGroup(name: ' Garden ', people: [bob, carol, bob]),
      );
      expect(created.chatId, roomId);
      expect(invites, [bob, carol]);
      expect(created.notInvited.keys, [carol]);
      expect(created.notInvited[carol]!.reason, RefusalReason.notAllowed);
      final body = server.called('/createRoom').single.body;
      expect(body['name'], 'Garden');
      expect(body['preset'], 'private_chat');
      expect(body.containsKey('invite'), isFalse);
      expect(initialState(), {
        'm.room.join_rules': {'join_rule': 'invite'},
        'm.room.history_visibility': {'history_visibility': 'invited'},
        'm.room.guest_access': {'guest_access': 'forbidden'},
        'm.room.encryption': {'algorithm': 'm.megolm.v1.aes-sha2'},
      });
      expect(account!.chats.single.isEncrypted, isTrue);
    });

    test('is without encryption only if the user said so', () async {
      final directory = await signIn();
      creates([named]);
      await directory.createGroup(
        const NewGroup.public(
          name: 'Garden',
          topic: 'Seeds',
          isEncrypted: false,
        ),
      );
      final body = server.called('/createRoom').single.body;
      expect(body['topic'], 'Seeds');
      expect(body['preset'], 'public_chat');
      expect(initialState(), {
        'm.room.join_rules': {'join_rule': 'public'},
        'm.room.history_visibility': {'history_visibility': 'shared'},
        'm.room.guest_access': {'guest_access': 'forbidden'},
      });
      expect(account!.chats.single.isEncrypted, isFalse);
    });

    test('is not used if the server left out the encryption', () async {
      final directory = await signIn();
      creates([named]);
      await expectLater(
        directory.createGroup(const NewGroup(name: 'Garden', people: [bob])),
        failsBecause(RefusalReason.notEncrypted),
      );
      expect(
        server.called('/rooms/').where((c) => c.path.endsWith('/invite')),
        isEmpty,
      );
      // It passes for encrypted, so no plain text goes there.
      expect(account!.chats.single.isEncrypted, isTrue);
    });

    test('with something impossible asks the server for nothing', () async {
      final directory = await signIn();
      for (final (group, reason) in [
        (const NewGroup(name: ' '), RefusalReason.invalidInput),
        (NewGroup(name: 'x' * 256), RefusalReason.tooLong),
        (NewGroup(name: 'x', topic: 'x' * 4001), RefusalReason.tooLong),
        (
          const NewGroup(name: 'x', people: ['bob']),
          RefusalReason.invalidInput,
        ),
        (
          const NewGroup(name: 'x', people: [userId]),
          RefusalReason.invalidInput,
        ),
        for (final address in ['', 'a b', 'a:b', 'a\u202Eb', 'x' * 250])
          (
            NewGroup.public(name: 'x', isEncrypted: true, address: address),
            RefusalReason.invalidInput,
          ),
      ]) {
        await expectLater(directory.createGroup(group), failsBecause(reason));
      }
      expect(server.called('/createRoom'), isEmpty);
    });
  });

  group('a preview', () {
    final link = RoomLink('#club:example.test', servers: const ['a.test']);

    Future<ChatPreview> previewOf(Map<String, Object?> summary) {
      server.overrides['/room_summary/'] = (_) => (200, summary);
      return account!.directory.preview(link);
    }

    test('survives odd answers', () async {
      await signIn();
      var preview = await previewOf({
        'room_id': 5,
        'name': ['x'],
        'topic': {'x': 'y'},
        'avatar_url': '::',
        'canonical_alias': '#a\u202Eb:example.test',
        'num_joined_members': -4,
        'join_rule': {},
        'membership': 'invented',
        'encryption': 7,
        'allowed_room_ids': 'x',
      });
      expect(preview.entry, ChatEntry.unknown);
      expect([
        preview.chatId,
        preview.name,
        preview.topic,
        preview.address,
        preview.memberCount,
        preview.isEncrypted,
        preview.isReadableByEverybody,
      ], everyElement(isNull));
      preview = await previewOf({
        'room_id': invited,
        'name': 'Cl\u202Eub',
        'topic': 'a\nb',
        'canonical_alias': '#other:example.test',
        'num_joined_members': 12,
        'world_readable': true,
        'room_type': 'm.space',
        'encryption': 'm.megolm.v1.aes-sha2',
      });
      expect(preview.name, 'Club');
      expect(preview.topic, 'a\nb');
      expect(preview.address, '#other:example.test');
      expect(preview.memberCount, 12);
      expect(preview.isEncrypted, isTrue);
      expect(preview.isReadableByEverybody, isTrue);
      expect(preview.isSpace, isTrue);
      final call = server.called('/room_summary/').last;
      expect(call.url.queryParametersAll['via'], ['a.test']);
    });

    test('says how to get in', () async {
      final directory = await signIn();
      await account!.receiveChat(server, []);
      server.overrides['/knock/'] = (_) => (200, {'room_id': '!k:a.test'});
      await directory.askToJoin(RoomLink('!k:a.test'));
      for (final (summary, entry) in <(Map<String, Object?>, ChatEntry)>[
        ({'join_rule': 'public'}, ChatEntry.open),
        ({'join_rule': 'knock'}, ChatEntry.ask),
        ({'join_rule': 'knock_restricted'}, ChatEntry.ask),
        ({'join_rule': 'restricted'}, ChatEntry.invitationNeeded),
        (
          {
            'join_rule': 'restricted',
            'allowed_room_ids': [roomId],
          },
          ChatEntry.open,
        ),
        (
          {
            'join_rule': 'knock_restricted',
            'allowed_room_ids': [roomId],
          },
          ChatEntry.open,
        ),
        ({'join_rule': 'invite'}, ChatEntry.invitationNeeded),
        ({'join_rule': 'private'}, ChatEntry.invitationNeeded),
        ({'join_rule': 'public', 'membership': 'ban'}, ChatEntry.banned),
        ({'join_rule': 'knock', 'membership': 'knock'}, ChatEntry.asked),
        ({'join_rule': 'knock', 'membership': 'invite'}, ChatEntry.invited),
        ({'join_rule': 'knock', 'membership': 'join'}, ChatEntry.member),
        ({'join_rule': 'knock', 'room_id': '!k:a.test'}, ChatEntry.asked),
        ({'join_rule': 'public', 'room_id': roomId}, ChatEntry.member),
      ]) {
        final preview = await previewOf({'room_id': invited, ...summary});
        expect(preview.entry, entry, reason: '$summary');
      }
    });

    test('of a chat or an invitation that is here asks nobody', () async {
      final directory = await signIn();
      await account!.receiveChat(server, [], state: [encryption()]);
      server.pushInvite(
        state: [
          state('m.room.name', {'name': 'Club'}),
        ],
      );
      await invitation();
      int asked() => server.calls
          .where((c) => c.path != '/sync' && !c.path.startsWith('/keys/'))
          .length;
      final calls = asked();
      var preview = await directory.preview(RoomLink(roomId));
      expect((preview.entry, preview.name), (ChatEntry.member, 'Invented'));
      expect(preview.isEncrypted, isTrue);
      preview = await directory.preview(RoomLink(invited));
      expect((preview.entry, preview.name), (ChatEntry.invited, 'Club'));
      expect(preview.isEncrypted, isFalse);
      expect(await directory.join(RoomLink(roomId)), roomId);
      expect(asked(), calls);
    });

    test('of an older server only finds the chat', () async {
      final directory = await signIn();
      server.overrides['/room_summary/'] = (_) =>
          (404, {'errcode': 'M_UNRECOGNIZED'});
      server.overrides['/directory/room/'] = (_) => (200, {'room_id': invited});
      var preview = await directory.preview(link);
      expect(preview.chatId, invited);
      expect(preview.entry, ChatEntry.unknown);
      preview = await directory.preview(RoomLink(invited));
      expect(preview.chatId, invited);
      await expectLater(
        directory.preview(RoomLink('nonsense')),
        failsBecause(RefusalReason.invalidInput),
      );
    });
  });

  group('joining', () {
    test('goes through the servers of the link', () async {
      final directory = await signIn();
      server.overrides['/join/'] = (_) {
        server.pushOther('join', invited, {
          'state': {
            'events': [member(userId)],
          },
        });
        return (200, {'room_id': invited});
      };
      final link = RoomLink(
        '#club:a.test',
        servers: const ['a.test', 'b.test'],
      );
      expect(await directory.join(link), invited);
      expect(server.called('/join/').single.url.queryParametersAll['via'], [
        'a.test',
        'b.test',
      ]);
      expect(account!.chats.single.id, invited);
    });

    test('fails with a reason', () async {
      final directory = await signIn();
      final link = RoomLink('#club:a.test');
      for (final (status, code, reason) in [
        (403, 'M_FORBIDDEN', RefusalReason.notAllowed),
        (404, 'M_NOT_FOUND', RefusalReason.notFound),
        (404, 'M_UNKNOWN', RefusalReason.notFound),
        (400, 'M_INCOMPATIBLE_ROOM_VERSION', RefusalReason.notSupported),
        (400, 'M_INVALID_PARAM', RefusalReason.invalidInput),
        (413, 'M_TOO_LARGE', RefusalReason.tooLong),
      ]) {
        server.overrides['/join/'] = (_) => (status, {'errcode': code});
        await expectLater(directory.join(link), failsBecause(reason));
      }
      server.overrides['/join/'] = (_) => (200, {'room_id': 'nonsense'});
      await expectLater(
        directory.join(link),
        failsWith(AccountFailure.unexpected),
      );
      for (final odd in [
        RoomLink(bob),
        RoomLink(invited, servers: const ['a b']),
      ]) {
        await expectLater(
          directory.join(odd),
          failsBecause(RefusalReason.invalidInput),
        );
      }
    });
  });

  test('a link names servers that can help', () async {
    final directory = await signIn();
    await account!.receiveChat(
      server,
      [],
      state: [
        event('m.room.power_levels', {
          'users': {'@admin:b.test': 100, userId: 0},
        }, stateKey: ''),
        member('@admin:b.test'),
        member('@one:c.test'),
        member('@two:c.test'),
        member('@one:127.0.0.1'),
        member('@one:[::1]'),
        member('@one:d.test'),
        member('@o ne:evil.test'),
      ],
    );
    final settings = await account!.openSettings(roomId);
    server.overrides['/rooms/'] = (_) => (
      200,
      {
        'chunk': [member('@one:c.test'), member('@two:c.test')],
      },
    );
    await settings.loadMembers();
    final link = await directory.linkTo(roomId, messageId: r'$event');
    expect(link.address, roomId);
    expect(link.messageId, r'$event');
    expect(link.servers, hasLength(3));
    expect(link.servers.first, 'b.test');
    expect(link.servers, contains('c.test'));
    await expectLater(
      directory.linkTo(roomId, messageId: 'not sent yet'),
      failsBecause(RefusalReason.invalidInput),
    );
    server.pushRoom(
      timeline: [
        event('m.room.canonical_alias', {
          'alias': '#club:example.test',
        }, stateKey: ''),
      ],
    );
    await settings.states.firstWhere((s) => s.address != null);
    expect(await directory.linkTo(roomId), RoomLink('#club:example.test'));
    expect((await directory.linkTo(roomId, messageId: r'$e')).address, roomId);
  });

  group('a chat that others end', () {
    Map<String, Object?> put(
      String membership, {
      String sender = bob,
      Object? reason,
    }) => {
      ...event('m.room.member', {
        'membership': membership,
        'reason': ?reason,
      }, sender: sender),
      'state_key': userId,
    };

    void end(String chat, Map<String, Object?> membership) =>
        server.pushOther('leave', chat, {
          'timeline': {
            'events': [membership],
          },
        });

    test('says who did it and why, until it was seen', () async {
      final directory = await signIn();
      await account!.receiveChat(server, [], state: [member(bob, name: 'Bob')]);
      final timeline = await account!.openTimeline(roomId);
      expect(timeline.state.isMember, isTrue);
      end(roomId, put('ban', reason: 'spam\u202E\n${'x' * 9000}'));
      final ending = (await waits((e) => e.endings.isNotEmpty)).endings.single;
      expect(ending.chatId, roomId);
      expect(ending.kind, EndingKind.banned);
      expect(ending.name, 'Invented');
      expect(ending.by, const Person(bob, 'Bob'));
      expect(ending.reason, startsWith('spam\nxxx'));
      expect(ending.reason!.length, lessThanOrEqualTo(500));
      await timeline.shows((s) => !s.isMember);
      expect(account!.chats, isEmpty);

      final again = await restart();
      expect((await waits((e) => e.endings.isNotEmpty)).endings, [ending]);
      await again.dismissEnding(roomId);
      expect(again.entries.endings, isEmpty);
      await restart();
      expect(account!.directory.entries.endings, isEmpty);
      await expectLater(
        directory.dismissEnding(roomId),
        failsWith(AccountFailure.wrongState),
      );
    });

    test('is forgotten once the user is back', () async {
      await signIn();
      await account!.receiveChat(server, []);
      end(roomId, put('leave', sender: carol));
      final ending = (await waits((e) => e.endings.isNotEmpty)).endings.single;
      expect(
        (ending.kind, ending.by.name, ending.reason),
        (EndingKind.removed, 'carol', null),
      );
      await account!.receiveChat(server, []);
      await waits((e) => e.endings.isEmpty);
    });

    test('keeps what the user was writing, until the user leaves', () async {
      await signIn();
      await account!.receiveChat(server, []);
      const draft = Draft('a long text');
      await account!.saveDraft(roomId, draft);
      final told = <String>[];
      final watch = account!.draftChanges.listen(told.add);
      end(roomId, put('leave', sender: carol));
      await waits((e) => e.endings.isNotEmpty);
      await settle();
      expect(account!.draftOf(roomId), draft);
      // To have seen it says nothing about the text, and neither does a ban.
      await account!.directory.dismissEnding(roomId);
      end(roomId, put('ban'));
      await settle();
      await watch.cancel();
      expect(told, isEmpty);
      await restart();
      expect(account!.draftOf(roomId), draft);
      await account!.receiveChat(server, []);
      expect(account!.draftOf(roomId), draft);
      // Left on another device.
      end(roomId, put('leave', sender: userId));
      await until<List<Chat>>(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.isEmpty,
      );
      await settle();
      expect(account!.draftOf(roomId), isNull);
    });

    test('or do not open', () async {
      final directory = await signIn();
      server.overrides['/knock/'] = (_) => (200, {'room_id': invited});
      await directory.askToJoin(RoomLink('#club:example.test'));
      end(invited, put('leave', reason: 'full'));
      final now = await waits((e) => e.endings.isNotEmpty);
      expect(now.requests, isEmpty);
      final ChatEnding(:kind, :name, :reason) = now.endings.single;
      expect(
        (kind, name, reason),
        (EndingKind.refused, '#club:example.test', 'full'),
      );
    });

    test('is nothing to tell if the user left, or never was in', () async {
      await signIn();
      await account!.receiveChat(server, []);
      end(roomId, put('leave', sender: userId));
      await until<List<Chat>>(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.isEmpty,
      );
      server.pushInvite();
      await invitation();
      end(invited, put('leave'));
      await waits((e) => e.invitations.isEmpty);
      end('!unknown:example.test', put('ban'));
      end('!odd:example.test', {...put('ban'), 'sender': 'nobody'});
      await settle();
      expect(account!.directory.entries, Entries());
    });
  });

  test('leaving takes everything of the chat along', () async {
    await signIn();
    await account!.receiveChat(
      server,
      [text('a marker', sender: bob)],
      state: [encryption()],
    );
    server.overrides['/user/'] = (call) => (
      200,
      call.method == 'GET' && call.path.endsWith('m.direct')
          ? {
              bob: [roomId],
              carol: [roomId, '!other:example.test'],
            }
          : <String, Object?>{},
    );
    final timeline = await account!.openTimeline(roomId);
    final settings = await account!.openSettings(roomId);
    await account!.saveDraft(roomId, const Draft('a marker'));
    final isClosed = Future.wait([
      timeline.states.drain<void>(),
      settings.states.drain<void>(),
    ]);
    server.overrides['/rooms/'] = (call) {
      if (call.path.endsWith('/leave')) server.pushLeave();
      return (200, <String, Object?>{});
    };
    await account!.leave(roomId);
    await isClosed;
    expect(account!.chats, isEmpty);
    expect(account!.draftOf(roomId), isNull);
    expect(server.called('/rooms/').last.path, endsWith('/forget'));
    final direct = server.calls.lastWhere(
      (c) => c.method == 'PUT' && c.path.endsWith('m.direct'),
    );
    expect(direct.body, {
      carol: ['!other:example.test'],
    });
    await storage.isIndexed(account!);
    await account!.close();
    account = null;
    expect(await storage.dump(), isNot(contains('a marker')));
  });

  test('leaving a chat the server has already closed', () async {
    await signIn();
    await account!.receiveChat(server, [text('first')]);
    server.overrides['/joined_rooms'] = (_) => (
      200,
      {
        'joined_rooms': [roomId],
      },
    );
    for (final answer in <(int, Object)>[
      (400, {'errcode': 'M_UNKNOWN'}),
      refused,
    ]) {
      server.overrides['/rooms/'] = (_) => answer;
      await expectLater(
        account!.leave(roomId),
        failsWith(AccountFailure.refused),
      );
    }
    expect(account!.chats, hasLength(1));
    server.overrides['/joined_rooms'] = (_) =>
        (200, {'joined_rooms': <Object?>[]});
    await account!.leave(roomId);
    expect(account!.chats, isEmpty);
  });

  test('without a session only links can be read', () async {
    final directory = await open();
    expect(directory.readLink(bob), const PersonLink(bob));
    expect(
      '${directory.writeLink(const PersonLink(bob))}',
      'https://matrix.to/#/$bob',
    );
    for (final action in <Future<void> Function()>[
      () => directory.findPeople('bob'),
      () => directory.startChat(bob),
      () => directory.join(RoomLink(roomId)),
      () => directory.accept(roomId),
      () => account!.ignore(bob),
      () => account!.openSettings(roomId),
    ]) {
      await expectLater(action(), failsWith(AccountFailure.wrongState));
    }
  });
}
