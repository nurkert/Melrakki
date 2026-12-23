// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// Finding, creating, joining and managing chats with three accounts:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];
  final names = <MatrixAccount, String>{};

  setUpAll(loadLibrary);
  tearDown(() async {
    for (final account in accounts) {
      await account.close();
    }
    for (final storage in storages) {
      storage.delete();
    }
    accounts.clear();
    storages.clear();
    names.clear();
  });

  Future<MatrixAccount> signIn(String name) async {
    final storage = await Storage.temporary();
    storages.add(storage);
    final account = await storage.openAccount(preparePicture: redrawnPicture);
    accounts.add(account);
    await account.signInAs(names[account] = await register(name));
    await account.reaches(AccountState.online);
    await account.sdkClient!.initCryptoIdentity();
    return account;
  }

  String idOf(MatrixAccount account) => account.identity!.userId;

  Future<Entries> waits(
    MatrixAccount account,
    bool Function(Entries entries) test,
  ) => until(
    account.directory.entryUpdates,
    () => account.directory.entries,
    test,
  );

  Future<Invitation> invited(MatrixAccount account, [String? chat]) async =>
      (await waits(
        account,
        (e) => e.invitations.any((i) => chat == null || i.chatId == chat),
      )).invitations.firstWhere((i) => chat == null || i.chatId == chat);

  Future<void> isGone(MatrixAccount account, String chat) => until<List<Chat>>(
    account.chatUpdates,
    () => account.chats,
    (chats) => !chats.any((c) => c.id == chat),
  );

  Future<Chat> listed(
    MatrixAccount account,
    String id, [
    bool Function(Chat chat)? test,
  ]) async => (await until(
    account.chatUpdates,
    () => account.chats,
    (chats) => chats.any((c) => c.id == id && (test?.call(c) ?? true)),
  )).firstWhere((c) => c.id == id);

  Future<ChatSettingsState> settled(
    ChatSettings settings,
    bool Function(ChatSettingsState state) test,
  ) => until(settings.states, () => settings.state, test);

  ChatMember? memberOf(ChatSettingsState state, String id) =>
      state.members.where((m) => m.person.id == id).firstOrNull;

  Future<ChatSettings> manage(MatrixAccount account, String chat) async {
    final settings = await account.openSettings(chat);
    await settings.loadMembers();
    expect(settings.state.hasAllMembers, isTrue);
    return settings;
  }

  test(
    'one person: search, request, answer, and the same chat again',
    () async {
      final alice = await signIn('alice');
      final bob = await signIn('bob');

      final entered = await alice.directory.findPeople(idOf(bob));
      expect(entered.single.person.id, idOf(bob));
      expect(entered.single.isConfirmed, isTrue);
      final wrong = await alice.directory.findPeople(
        '@nobody-at-all:localhost',
      );
      expect(wrong.single.isConfirmed, isFalse);

      final chat = await alice.directory.startChat(idOf(bob));
      final request = await invited(bob);
      expect(request.chatId, chat);
      expect(request.inviter.id, idOf(alice));
      expect(request.isDirect, isTrue);
      expect(request.isEncrypted, isTrue);
      expect(bob.chats, isEmpty);
      await expectLater(
        bob.openTimeline(chat),
        failsWith(AccountFailure.refused),
      );

      expect(await bob.directory.accept(chat), chat);
      expect(
        (await waits(bob, (e) => e.invitations.isEmpty)).requests,
        isEmpty,
      );
      final atBob = await listed(bob, chat, (c) => c.isDirect);
      expect(atBob.isEncrypted, isTrue);

      // Both sides find the chat they have.
      expect(await alice.directory.startChat(idOf(bob)), chat);
      expect(await bob.directory.startChat(idOf(alice)), chat);

      // Somebody in a chat is found by name on the own server.
      final found = await eventually('the directory', () async {
        final people = await alice.directory.findPeople(names[bob]!);
        return people.isEmpty ? null : people;
      });
      expect(found.single.person.id, idOf(bob));

      // Left and forgotten, it is not taken again.
      await bob.leave(chat);
      await isGone(bob, chat);
      expect(bob.sdkClient!.directChats[idOf(alice)], isNull);
      final settings = await manage(alice, chat);
      await settled(settings, (s) => memberOf(s, idOf(bob)) == null);
      final next = await alice.directory.startChat(idOf(bob));
      expect(next, isNot(chat));

      // An invitation of this person to such a chat is taken as well.
      await invited(bob, next);
      expect(await bob.directory.startChat(idOf(alice)), next);
    },
  );

  test('a declined and ignored person cannot come back', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final first = await alice.directory.startChat(idOf(bob));
    await invited(bob, first);
    await bob.directory.decline(first, ignoreInviter: true);
    expect(bob.directory.entries.invitations, isEmpty);
    expect(bob.ignoredPeople, {idOf(alice)});

    final settings = await manage(alice, first);
    await settled(settings, (s) => memberOf(s, idOf(bob)) == null);
    final group = await alice.directory.createGroup(
      NewGroup(name: 'Again', people: [idOf(bob)]),
    );
    expect(group.notInvited, isEmpty);
    final carol = await signIn('carol');
    final other = await carol.directory.startChat(idOf(bob));
    await invited(bob, other);
    expect(bob.directory.entries.invitations, hasLength(1));
  });

  test('a group: members, roles, texts, picture, and leaving', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final carol = await signIn('carol');
    final created = await alice.directory.createGroup(
      NewGroup(
        name: 'Invented garden',
        topic: 'Seeds\nand soil',
        people: [idOf(bob), idOf(carol)],
      ),
    );
    expect(created.notInvited, isEmpty);
    final chat = created.chatId;
    final request = await invited(bob);
    expect(request.name, 'Invented garden');
    expect(request.isDirect, isFalse);
    expect(request.isEncrypted, isTrue);
    await bob.directory.accept(chat);
    await invited(carol);
    await carol.directory.accept(chat);

    final atAlice = await manage(alice, chat);
    final atBob = await manage(bob, chat);
    var state = await settled(
      atAlice,
      (s) => s.members.where((m) => m.state == MemberState.joined).length == 3,
    );
    expect(state.name, 'Invented garden');
    expect(state.topic, 'Seeds\nand soil');
    expect(state.isEncrypted, isTrue);
    expect(state.access, ChatAccess.invited);
    expect(state.history, ChatHistory.sinceInvited);
    expect(state.isOnlyAdmin, isTrue);
    expect(memberOf(state, idOf(bob))!.canRemove, isTrue);
    expect(atBob.state.role, ChatRole.member);
    expect(atBob.state.rights.canSetName, isFalse);
    expect(atBob.state.rights.accesses, isEmpty);
    expect(memberOf(atBob.state, idOf(carol))!.canRemove, isFalse);
    await expectLater(
      atBob.setName('Mine'),
      failsBecause(RefusalReason.notAllowed),
    );

    await atAlice.setRole(idOf(bob), ChatRole.moderator);
    state = await settled(atBob, (s) => s.role == ChatRole.moderator);
    expect(state.rights.canSetName, isTrue);
    expect(memberOf(state, idOf(carol))!.canRemove, isTrue);
    expect(memberOf(state, idOf(alice))!.canRemove, isFalse);
    expect(memberOf(state, idOf(alice))!.roles, isEmpty);

    await atBob.setName('Orchard');
    await atBob.setTopic(null);
    state = await settled(
      atAlice,
      (s) => s.name == 'Orchard' && s.topic == null,
    );
    await atAlice.setPicture(base64Decode(pictureWithPlace));
    state = await settled(atBob, (s) => s.pictureId != null);
    final picture = (await atBob.loadPicture())!;
    expect(latin1.decode(picture), isNot(contains(hiddenPlace)));
    await atAlice.setPicture(null);
    await settled(atBob, (s) => s.pictureId == null);

    await atBob.remove(idOf(carol), reason: 'invented');
    await isGone(carol, chat);
    final ending = (await waits(
      carol,
      (e) => e.endings.isNotEmpty,
    )).endings.single;
    expect(
      (ending.chatId, ending.kind, ending.name, ending.by.id, ending.reason),
      (chat, EndingKind.removed, 'Orchard', idOf(bob), 'invented'),
    );
    await atAlice.ban(idOf(carol), reason: 'really');
    state = await settled(
      atBob,
      (s) => memberOf(s, idOf(carol))?.state == MemberState.banned,
    );
    expect(memberOf(state, idOf(carol))!.reason, 'really');
    await expectLater(
      atAlice.invite(idOf(carol)),
      failsBecause(RefusalReason.notAllowed),
    );
    await atAlice.unban(idOf(carol));
    await atAlice.invite(idOf(carol));
    await invited(carol, chat);
    await carol.directory.accept(chat);
    await waits(carol, (e) => e.endings.isEmpty);
    await atAlice.setRole(idOf(bob), ChatRole.admin);
    await settled(atAlice, (s) => !s.isOnlyAdmin);

    // Everything written there leaves this device too.
    final timeline = await carol.openTimeline(chat);
    await timeline.send('a marker that must go');
    await timeline.message('a marker that must go', Delivery.sent);
    await carol.saveDraft(chat, const Draft('a marker in a draft'));
    await carol.leave(chat);
    expect(carol.chats, isEmpty);
    final storage = storages[accounts.indexOf(carol)];
    await carol.close();
    expect(await storage.dump(), isNot(contains('a marker')));
  });

  test('asking to join, and the answers', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final created = await alice.directory.createGroup(
      const NewGroup(name: 'Knock', canAsk: true),
    );
    final link = alice.directory.writeLink(
      await alice.directory.linkTo(created.chatId),
    );
    final read = bob.directory.readLink('$link')! as RoomLink;
    expect(read.address, created.chatId);
    expect(read.servers, ['localhost']);
    var preview = await bob.directory.preview(read);
    expect(preview.entry, ChatEntry.ask);
    expect(preview.name, 'Knock');
    expect(preview.memberCount, 1);
    expect(preview.isEncrypted, isTrue);
    await expectLater(
      bob.directory.join(read),
      failsBecause(RefusalReason.notAllowed),
    );

    final atAlice = await manage(alice, created.chatId);
    await bob.directory.askToJoin(read, reason: 'I like doors');
    expect(bob.directory.entries.requests.single.chatId, created.chatId);
    var state = await settled(atAlice, (s) => memberOf(s, idOf(bob)) != null);
    var asking = memberOf(state, idOf(bob))!;
    expect(asking.state, MemberState.asking);
    expect(asking.reason, 'I like doors');
    expect(asking.canInvite, isTrue);
    preview = await bob.directory.preview(read);
    expect(preview.entry, ChatEntry.asked);

    await bob.directory.withdraw(created.chatId);
    expect(bob.directory.entries.requests, isEmpty);
    await settled(atAlice, (s) => memberOf(s, idOf(bob)) == null);

    await bob.directory.askToJoin(read);
    state = await settled(atAlice, (s) => memberOf(s, idOf(bob)) != null);
    asking = memberOf(state, idOf(bob))!;
    await atAlice.remove(asking.person.id);
    final no = await waits(
      bob,
      (e) => e.requests.isEmpty && e.endings.isNotEmpty,
    );
    expect(no.endings.single.kind, EndingKind.refused);
    expect(no.endings.single.by.id, idOf(alice));

    await bob.directory.askToJoin(read);
    await settled(atAlice, (s) => memberOf(s, idOf(bob)) != null);
    await atAlice.invite(idOf(bob));
    final answer = await invited(bob);
    expect(answer.wasAskedFor, isTrue);
    await bob.directory.accept(answer.chatId);
    expect(bob.directory.entries, Entries());
  });

  test('a public chat by its address, with and without encryption', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    for (final isEncrypted in [false, true]) {
      final address = 'square-${DateTime.now().microsecondsSinceEpoch}';
      final group = NewGroup.public(
        name: 'Square',
        isEncrypted: isEncrypted,
        address: address,
      );
      final chat = (await alice.directory.createGroup(group)).chatId;
      final atAlice = await listed(alice, chat);
      expect(atAlice.isEncrypted, isEncrypted);
      await expectLater(
        alice.directory.createGroup(group),
        failsBecause(RefusalReason.addressTaken),
      );

      final link = await alice.directory.linkTo(chat);
      expect(link.address, '#$address:localhost');
      final preview = await bob.directory.preview(link);
      expect(preview.entry, ChatEntry.open);
      expect(preview.chatId, chat);
      expect(preview.address, link.address);
      expect(preview.isEncrypted, isEncrypted ? isTrue : isNull);
      expect(bob.chats.any((c) => c.id == chat), isFalse);
      expect(await bob.directory.join(link), chat);
      expect((await listed(bob, chat)).isEncrypted, isEncrypted);
      expect((await bob.directory.preview(link)).entry, ChatEntry.member);
      if (isEncrypted) continue;

      // Turned on later, it holds for both.
      final settings = await alice.openSettings(chat);
      expect(settings.state.rights.canTurnOnEncryption, isTrue);
      await settings.turnOnEncryption();
      expect(settings.state.isEncrypted, isTrue);
      expect(settings.state.rights.canTurnOnEncryption, isFalse);
      await listed(bob, chat, (c) => c.isEncrypted);
      await settings.setAccess(ChatAccess.invited);
      await settings.setHistory(ChatHistory.sinceJoined);
      expect(settings.state.access, ChatAccess.invited);
      expect(settings.state.history, ChatHistory.sinceJoined);
    }
    await expectLater(
      bob.directory.join(RoomLink('#nowhere:localhost')),
      failsBecause(RefusalReason.notFound),
    );
    await expectLater(
      bob.directory.preview(RoomLink('#nowhere:localhost')),
      failsBecause(RefusalReason.notFound),
    );
  });

  test('ignoring hides, and what was written meanwhile comes back', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final chat = await alice.directory.startChat(idOf(bob));
    await invited(bob);
    await bob.directory.accept(chat);
    final atAlice = await alice.openTimeline(chat);
    final atBob = await bob.openTimeline(chat);
    final settings = await manage(alice, chat);
    await settled(
      settings,
      (s) => memberOf(s, idOf(bob))?.state == MemberState.joined,
    );
    await atAlice.send('before');
    final before = await atBob.message('before');

    await atBob.report(before.id, reason: 'invented');
    await bob.ignore(idOf(alice));
    await atBob.shows((s) => s.messages.isEmpty);
    await atAlice.send('meanwhile');
    await atAlice.message('meanwhile', Delivery.sent);
    await atBob.send('still here');
    await atBob.message('still here', Delivery.sent);
    expect(atBob.state.messages, hasLength(1));

    await bob.stopIgnoring(idOf(alice));
    expect(bob.ignoredPeople, isEmpty);
    await atBob.message('before');
    final shown = await atBob.message('meanwhile');
    expect(shown.protection, Protection.confirmed);
    expect(atBob.state.messages, hasLength(3));
  });

  test('how loud a chat is, for all devices', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final chat = await alice.directory.startChat(idOf(bob));
    final storage = await Storage.temporary();
    storages.add(storage);
    final phone = await storage.openAccount();
    accounts.add(phone);
    await phone.signInAs(names[alice]!);
    for (final notices in [
      ChatNotices.none,
      ChatNotices.mentions,
      ChatNotices.none,
      ChatNotices.all,
    ]) {
      await alice.setNotices(chat, notices);
      expect((await listed(alice, chat)).notices, notices);
      await listed(phone, chat, (c) => c.notices == notices);
      // The SDK, like other apps, reads it the same way.
      expect(
        phone.sdkClient!.getRoomById(RoomId(chat))!.pushRuleState,
        switch (notices) {
          ChatNotices.all => PushRuleState.notify,
          ChatNotices.mentions => PushRuleState.mentionsOnly,
          ChatNotices.none => PushRuleState.dontNotify,
        },
      );
    }
  });
}
