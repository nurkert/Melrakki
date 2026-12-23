// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';
const dave = '@dave:example.test';

/// What a chat is and what the user may do there, also when others have set
/// odd things. Everything between honest people is tested against Synapse.
void main() {
  late FakeServer server;
  late Storage storage;
  late MatrixAccount account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  Future<void> signIn({PreparePicture? preparePicture}) async {
    account = await storage.openAccount(
      httpClient: server,
      preparePicture: preparePicture,
    );
    await account.signInTo(server);
  }

  Map<String, Object?> state(String type, Map<String, Object?> content) =>
      event(type, content, stateKey: '');

  Map<String, Object?> levels(Map<String, Object?> content) =>
      state('m.room.power_levels', content);

  Map<String, Object?> being(
    String id,
    Object? membership, {
    Object? name,
    Object? reason,
  }) => event('m.room.member', {
    'membership': membership,
    'displayname': ?name,
    'reason': ?reason,
  }, stateKey: id);

  Future<ChatSettings> open(
    List<Map<String, Object?>> state, {
    PreparePicture? preparePicture,
  }) async {
    await signIn(preparePicture: preparePicture);
    await account.receiveChat(server, [text('first')], state: state);
    return account.openSettings(roomId);
  }

  Future<ChatSettingsState> shows(
    ChatSettings settings,
    bool Function(ChatSettingsState state) test,
  ) => until(settings.states, () => settings.state, test);

  ChatMember memberOf(ChatSettings settings, String id) =>
      settings.state.members.singleWhere((m) => m.person.id == id);

  Iterable<Call> changes() => server
      .called('/rooms/')
      .where((c) => c.method != 'GET' && !c.path.contains('/typing/'));

  group('roles', () {
    test('between the usual ones, and with odd levels', () async {
      final settings = await open([
        levels({
          'users': {userId: 75, bob: 'much', carol: 50, dave: 100},
          'ban': 'nonsense',
          'events': {'m.room.name': 100, 'm.room.topic': <Object?>[]},
        }),
        member(bob),
        member(carol),
        member(dave),
      ]);
      final now = settings.state;
      expect(now.role, ChatRole.moderator);
      expect(now.members.map((m) => m.person.id), [dave, userId, carol, bob]);
      expect(now.rights.canSetName, isFalse);
      expect(now.rights.canSetTopic, isTrue);
      expect(memberOf(settings, bob).roles, {ChatRole.moderator});
      expect(memberOf(settings, carol).roles, {ChatRole.member});
      expect(memberOf(settings, carol).canBan, isTrue);
      expect(memberOf(settings, dave).roles, isEmpty);
      expect(memberOf(settings, dave).canRemove, isFalse);
      expect(memberOf(settings, userId).roles, {ChatRole.member});
      expect(memberOf(settings, userId).canRemove, isFalse);
      for (final action in <Future<void> Function()>[
        () => settings.setName('x'),
        () => settings.setPicture(null),
        () => settings.setRole(dave, ChatRole.member),
        () => settings.setRole(bob, ChatRole.admin),
        () => settings.setRole(bob, ChatRole.owner),
        () => settings.remove(dave),
        () => settings.ban(userId),
        () => settings.unban(carol),
      ]) {
        await expectLater(action(), failsBecause(RefusalReason.notAllowed));
      }
      expect(changes(), isEmpty);
    });

    test('owners stay owners', () async {
      final settings = await open([
        state('m.room.create', {
          'room_version': '12',
          'additional_creators': [bob],
        }),
        levels({
          'users': {carol: 100},
        }),
        member(bob),
        member(carol),
      ]);
      expect(settings.state.role, ChatRole.owner);
      expect(memberOf(settings, userId).roles, isEmpty);
      expect(memberOf(settings, bob).role, ChatRole.owner);
      expect(memberOf(settings, bob).roles, isEmpty);
      expect(memberOf(settings, bob).canRemove, isFalse);
      expect(memberOf(settings, carol).role, ChatRole.admin);
      expect(memberOf(settings, carol).canRemove, isTrue);
      expect(memberOf(settings, carol).roles, {
        ChatRole.moderator,
        ChatRole.member,
      });
    });

    test('a new one keeps what others have set meanwhile', () async {
      final settings = await open([
        levels({
          'users': {userId: 100},
        }),
        member(bob),
        member(carol),
      ]);
      Object? now = {
        'users': {userId: 100, carol: 50},
        'invented': {'x': 1},
      };
      server.overrides['/rooms/'] = (call) {
        if (call.method == 'GET') return (200, now!);
        final set = levels(now = call.body);
        server.pushRoom(timeline: [set]);
        return (200, {'event_id': set['event_id']!});
      };
      await settings.setRole(bob, ChatRole.moderator);
      expect(changes().single.body, {
        'users': {userId: 100, carol: 50, bob: 50},
        'invented': {'x': 1},
      });
      expect(memberOf(settings, bob).role, ChatRole.moderator);
      await settings.setRole(bob, ChatRole.member);
      expect(changes().last.body['users'], {userId: 100, carol: 50});
      final calls = changes().length;
      await settings.setRole(bob, ChatRole.member);
      expect(changes(), hasLength(calls));
    });

    test('the first one leaves the creator in charge', () async {
      final settings = await open([member(bob)]);
      expect(settings.state.role, ChatRole.admin);
      server.echoState();
      await settings.setRole(bob, ChatRole.moderator);
      expect(changes().single.body, {
        'users': {userId: 100, bob: 50},
      });
    });
  });

  group('members', () {
    test('odd ones, and news while they are fetched', () async {
      final settings = await open([member(bob), member(carol)]);
      expect(settings.state.hasAllMembers, isFalse);
      final answer = Completer<(int, Object)>();
      server.overrides['/rooms/'] = (_) => answer.future;
      final loading = settings.loadMembers();
      server.pushRoom(timeline: [being(carol, 'leave')]);
      await shows(settings, (s) => !s.members.any((m) => m.person.id == carol));
      answer.complete((
        200,
        {
          'chunk': [
            being(userId, 'join', name: 'Alice'),
            being(bob, 'join', name: 'B\u202Eob\n'),
            being(carol, 'join'),
            being(dave, 'ban', reason: 'x\u202E${'y' * 9000}'),
            being('@asks:example.test', 'knock', name: 7, reason: 7),
            being('@odd:example.test', 'invented'),
            being('@odd:example.test', 5),
            being('nonsense', 'join'),
            being('@o dd:example.test', 'join'),
            text('no member'),
          ],
        },
      ));
      await loading;
      final now = settings.state;
      expect(now.hasAllMembers, isTrue);
      expect(now.isOnlyAdmin, isTrue);
      expect(now.members.map((m) => (m.person.name, m.state)), [
        ('Alice', MemberState.joined),
        ('asks', MemberState.asking),
        ('Bob', MemberState.joined),
        ('dave', MemberState.banned),
      ]);
      final banned = memberOf(settings, dave);
      expect(banned.reason, startsWith('xy'));
      expect(banned.reason!.length, lessThanOrEqualTo(500));
      expect(
        (banned.canUnban, banned.canBan, banned.canRemove),
        (true, false, false),
      );
      final asking = memberOf(settings, '@asks:example.test');
      expect((asking.reason, asking.canInvite), (null, true));
      server.overrides.clear();
      final calls = changes().length;
      await settings.invite(bob);
      await expectLater(
        settings.invite(dave),
        failsBecause(RefusalReason.notAllowed),
      );
      await expectLater(
        settings.invite('nonsense'),
        failsBecause(RefusalReason.invalidInput),
      );
      expect(changes(), hasLength(calls));
    });

    test('are asked for again after a gap', () async {
      final settings = await open([member(bob), member(carol)]);
      var people = [being(userId, 'join'), being(bob, 'join')];
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/members'] = (_) =>
          (200, {'chunk': people});
      await settings.loadMembers();
      expect(settings.state.members, hasLength(2));
      people = [being(userId, 'join'), being(dave, 'join')];
      server.pushRoom(timeline: [text('later')], gapFrom: 'gap');
      final now = await shows(
        settings,
        (s) => s.members.any((m) => m.person.id == dave),
      );
      expect(now.members, hasLength(2));
      expect(now.hasAllMembers, isTrue);
    });

    test('a failed fetch keeps those who are known', () async {
      final settings = await open([member(bob)]);
      server.isOnline = false;
      await expectLater(
        settings.loadMembers(),
        failsWith(AccountFailure.unreachable),
      );
      expect(settings.state.members, hasLength(2));
      expect(settings.state.hasAllMembers, isFalse);
    });
  });

  test('words this version does not know', () async {
    final settings = await open([
      state('m.room.join_rules', {'join_rule': 'invented'}),
      state('m.room.history_visibility', {'history_visibility': 5}),
      state('m.room.topic', {'topic': 7}),
      state('m.room.canonical_alias', {'alias': '#a\u202Eb:example.test'}),
    ]);
    expect(settings.state.access, ChatAccess.unknown);
    expect(settings.state.history, ChatHistory.everything);
    expect(settings.state.topic, isNull);
    expect(settings.state.address, isNull);
    // Asking to join needs a newer kind of chat, reading from outside an open
    // one.
    expect(settings.state.rights.accesses, {
      ChatAccess.invited,
      ChatAccess.everybody,
    });
    expect(
      settings.state.rights.histories,
      isNot(contains(ChatHistory.readableByEverybody)),
    );
    await expectLater(
      settings.setAccess(ChatAccess.askOrInvited),
      failsBecause(RefusalReason.notAllowed),
    );
    server.pushRoom(
      timeline: [
        state('m.room.join_rules', {'join_rule': 'knock_restricted'}),
      ],
    );
    await shows(settings, (s) => s.access == ChatAccess.membersElsewhere);
    server.pushRoom(
      timeline: [
        state('m.room.join_rules', {'join_rule': 'public'}),
      ],
    );
    final public = await shows(
      settings,
      (s) => s.access == ChatAccess.everybody,
    );
    expect(public.rights.histories, contains(ChatHistory.readableByEverybody));
    await expectLater(
      settings.setTopic('x' * 4001),
      failsBecause(RefusalReason.tooLong),
    );
    expect(changes(), isEmpty);
  });

  group('a picture', () {
    test('is asked only of the own server', () async {
      final settings = await open([]);
      for (final url in [
        'https://evil.test/x.png',
        'mxc://evil.test/a/b',
        'mxc://evil.test/x?y',
        'mxc://e vil/x',
        'mxc:///x',
        'mxc://evil.test/${'x' * 600}',
        5,
      ]) {
        server.pushRoom(
          timeline: [
            state('m.room.avatar', {'url': url}),
            state('m.room.topic', {'topic': '$url'}),
          ],
        );
        await shows(settings, (s) => s.topic == '$url');
        expect(settings.state.pictureId, isNull, reason: '$url');
        expect(await settings.loadPicture(), isNull);
      }
      server.pushRoom(
        timeline: [
          state('m.room.avatar', {'url': 'mxc://other.test/abc'}),
        ],
      );
      await shows(settings, (s) => s.pictureId != null);
      // Only when it is asked for.
      bool isMedia(Call call) => '${call.url}'.contains('abc');
      expect(server.calls.where(isMedia), isEmpty);
      server.overrides['/_matrix/media/'] = (_) => (200, 'picture');
      server.overrides['/media/'] = (_) => (200, 'picture');
      expect(await settings.loadPicture(), 'picture'.codeUnits);
      final call = server.calls.singleWhere(isMedia);
      expect(call.url.host, server.calls.first.url.host);
      server.overrides['/_matrix/media/'] = (_) => (200, 'x' * 6000000);
      server.overrides['/media/'] = (_) => (200, 'x' * 6000000);
      await expectLater(
        settings.loadPicture(),
        failsWith(AccountFailure.unexpected),
      );
    });

    test('without a way to draw it again none can be set', () async {
      final settings = await open([]);
      expect(settings.state.rights.canSetPicture, isFalse);
      await expectLater(
        settings.setPicture(Uint8List(3)),
        failsBecause(RefusalReason.notAllowed),
      );
    });

    test('one that cannot be drawn never leaves', () async {
      final settings = await open(
        [],
        preparePicture: (_) =>
            throw const AccountException.refused(RefusalReason.invalidInput),
      );
      expect(settings.state.rights.canSetPicture, isTrue);
      final calls = server.calls.length;
      await expectLater(
        settings.setPicture(Uint8List(3)),
        failsBecause(RefusalReason.invalidInput),
      );
      expect(server.calls.skip(calls).where((c) => c.path != '/sync'), isEmpty);
    });
  });

  test('once removed, nothing can be done and nothing stays', () async {
    final settings = await open([member(bob)]);
    final timeline = await account.openTimeline(roomId);
    expect(timeline.state.rights.canSend, isTrue);
    await account.saveDraft(roomId, const Draft('a marker'));
    server.pushLeave();
    final now = await shows(settings, (s) => !s.isMember);
    expect(now.members, isEmpty);
    expect(now.rights, SettingsRights());
    await timeline.shows((s) => s.rights == const ChatRights());
    await expectLater(
      timeline.send('to nobody'),
      failsBecause(RefusalReason.notAllowed),
    );
    await expectLater(
      settings.setName('x'),
      failsBecause(RefusalReason.notAllowed),
    );
    await until<Draft?>(
      Stream.periodic(
        const Duration(milliseconds: 10),
        (_) => account.draftOf(roomId),
      ),
      () => account.draftOf(roomId),
      (draft) => draft == null,
    );
    expect(account.chats, isEmpty);
    await account.close();
    final left = await storage.dump();
    expect(left, isNot(contains('a marker')));
    expect(left, isNot(contains('to nobody')));
    await expectLater(
      settings.invite(bob),
      failsWith(AccountFailure.wrongState),
    );
  });

  group('how loud a chat is', () {
    Map<String, Object?> rules(Map<String, Object?> global) => {
      'account_data': {
        'events': [
          {
            'type': 'm.push_rules',
            'content': {'global': global},
          },
        ],
      },
    };
    Future<void> showsAs(ChatNotices notices) => until<List<Chat>>(
      account.chatUpdates,
      () => account.chats,
      (chats) => chats.single.notices == notices,
    );
    final off = {'rule_id': roomId, 'enabled': false, 'actions': <Object?>[]};
    const muted = {'rule_id': roomId, 'actions': <Object?>[]};

    test('is read from odd rules', () async {
      await open([]);
      for (final (global, notices) in [
        (
          {
            'override': [
              5,
              {'rule_id': 3},
              {'rule_id': roomId, 'actions': 'x'},
              off,
            ],
            'room': [
              {
                'rule_id': roomId,
                'actions': ['dont_notify'],
              },
            ],
          },
          ChatNotices.mentions,
        ),
        (
          {
            'override': [muted],
            'room': 'nonsense',
          },
          ChatNotices.none,
        ),
        (
          {
            'room': [
              {
                'rule_id': roomId,
                'actions': ['notify'],
              },
            ],
          },
          ChatNotices.all,
        ),
      ]) {
        server.push(rules(global));
        await showsAs(notices);
      }
    });

    test('never gets louder by a change that breaks off', () async {
      await open([]);
      server.push(
        rules({
          'override': [muted],
        }),
      );
      await showsAs(ChatNotices.none);
      server.overrides['/pushrules/'] = (call) => call.method == 'DELETE'
          ? (403, {'errcode': 'M_FORBIDDEN'})
          : (200, <String, Object?>{});
      await expectLater(
        account.setNotices(roomId, ChatNotices.mentions),
        failsBecause(RefusalReason.notAllowed),
      );
      final calls = server.called('/pushrules/').toList();
      expect(calls.map((c) => c.method), ['PUT', 'DELETE']);
      expect(calls.first.path, contains('/room/'));
      expect(calls.last.path, contains('/override/'));
      expect(account.chats.single.notices, ChatNotices.none);
    });

    test('a rule that was off is switched on again', () async {
      await open([]);
      server.push(
        rules({
          'override': [off],
          'room': [muted],
        }),
      );
      await showsAs(ChatNotices.mentions);
      server.overrides['/pushrules/'] = (call) {
        if (call.path.endsWith('/enabled')) {
          server.push(
            rules({
              'override': [muted],
            }),
          );
        }
        return (200, <String, Object?>{});
      };
      await account.setNotices(roomId, ChatNotices.none);
      expect(server.called('/pushrules/').last.body, {'enabled': true});
      expect(account.chats.single.notices, ChatNotices.none);
    });
  });

  test('ignoring keeps what others wrote into the list', () async {
    await open([member(bob), member(carol)]);
    final timeline = await account.openTimeline(roomId);
    server.pushEphemeral('m.typing', {
      'user_ids': [bob, carol],
    });
    await timeline.shows((s) => s.typing.length == 2);
    server.overrides['/user/'] = (call) => (
      200,
      call.method == 'GET'
          ? {
              'ignored_users': {
                carol: <String, Object?>{},
                userId: <String, Object?>{},
                'nonsense': 5,
              },
              'invented': 1,
            }
          : <String, Object?>{},
    );
    await account.ignore(bob);
    final call = server
        .called('/user/')
        .lastWhere((c) => c.path.contains('ignored'));
    expect(call.method, 'PUT');
    expect(call.body['invented'], 1);
    expect((call.body['ignored_users']! as Map).keys, [
      carol,
      userId,
      'nonsense',
      bob,
    ]);
    expect(account.ignoredPeople, {bob, carol});
    await timeline.shows((s) => s.typing.isEmpty);
    for (final id in [userId, 'nonsense']) {
      await expectLater(
        account.ignore(id),
        failsBecause(RefusalReason.invalidInput),
      );
    }
  });

  test('reporting', () async {
    await open([member(bob)]);
    final bad = text('bad', sender: bob);
    server.pushRoom(timeline: [bad]);
    final timeline = await account.openTimeline(roomId);
    final message = await timeline.message('bad');
    final own = await timeline.message('first', Delivery.sent);
    expect(timeline.state.canReport(message), isTrue);
    expect(timeline.state.canReport(own), isFalse);
    for (final id in [own.id, 'unknown']) {
      await expectLater(timeline.report(id), failsWith(AccountFailure.refused));
    }
    expect(changes(), isEmpty);
    await timeline.report(message.id, reason: ' spam\u202E ');
    final call = changes().single;
    expect(call.path, contains('/report/'));
    expect(call.body, {'reason': 'spam'});
    server.isOnline = false;
    await expectLater(
      timeline.report(message.id),
      failsWith(AccountFailure.unreachable),
    );
  });
}
