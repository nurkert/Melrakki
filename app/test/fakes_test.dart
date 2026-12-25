// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account.dart';

/// The screens are tested with these, so they must act like the real ones.
void main() {
  Matcher failsWith(AccountFailure failure, [RefusalReason? reason]) => throwsA(
    isA<AccountException>()
        .having((e) => e.failure, 'failure', failure)
        .having((e) => e.reason, 'reason', reason),
  );
  const refused = AccountFailure.refused;

  group('a conversation', () {
    late Message own;
    late Message other;
    late FakeTimeline timeline;
    late List<TimelineState> seen;
    setUp(() {
      other = message('hello');
      own = message('hi', sender: anna);
      timeline = FakeTimeline([own, other]);
      seen = [];
      final updates = timeline.states.listen(seen.add);
      addTearDown(updates.cancel);
    });
    Message at(int i) => timeline.state.messages[i];

    test('shows an edit at once and keeps every version', () async {
      timeline.answer = FakeAnswer.waits;
      await timeline.edit(own.id, 'first try');
      await timeline.edit(own.id, 'second try');
      expect(at(0).content, const TextContent('second try'));
      expect(at(0).edit, isNotNull);
      expect(at(0).pending.single.delivery, Delivery.sending);
      expect(identical(at(1), other), isTrue);

      timeline.answer = FakeAnswer.refuses;
      expect(at(0).content, own.content);
      expect(at(0).pending.single.text, 'second try');
      timeline.answer = FakeAnswer.accepts;
      expect(at(0).content, own.content, reason: 'only a retry tries again');
      await timeline.retry(at(0).pending.single.id);
      expect(at(0).pending, isEmpty);
      expect(
        [for (final v in timeline.versionsOf(own.id)) v.content],
        const [TextContent('hi'), TextContent('second try')],
      );
      await pumpEventQueue();
      expect(seen.last.messages, timeline.state.messages);
      await expectLater(timeline.edit(other.id, 'x'), failsWith(refused));
    });

    test('keeps the key of a message that is sent', () async {
      timeline.answer = FakeAnswer.waits;
      await timeline.send('answer', target: SendTarget(replyTo: other.id));
      final before = at(0);
      expect(before.delivery, Delivery.sending);
      expect(before.replyTo!.message!.content, other.content);
      await timeline.react(before.id, '👍');
      timeline.answer = FakeAnswer.accepts;
      expect((at(0).key, at(0).delivery), (before.key, Delivery.sent));
      expect(at(0).id, isNot(before.id));
      expect(at(0).reactions.single.isMine, isTrue);
      await timeline.cancel(at(0).id);
      expect(timeline.state.messages, hasLength(3), reason: 'it is sent');
    });

    test('reactions come and go', () async {
      await timeline.react(other.id, '👍');
      await timeline.react(other.id, '👍');
      expect(at(1).reactions.single.count, 1);
      timeline.answer = FakeAnswer.waits;
      await timeline.takeBackReaction(other.id, '👍');
      expect(at(1).reactions, isEmpty);
      timeline.answer = FakeAnswer.refuses;
      expect(at(1).reactions.single.isMine, isTrue);
      await timeline.cancel(at(1).pending.single.id);
      expect(at(1).pending, isEmpty);
      await expectLater(timeline.react(other.id, 'yes'), failsWith(refused));
    });

    test('a deleted message says who and why', () async {
      await timeline.edit(own.id, 'changed');
      await timeline.delete(own.id, reason: 'a mistake');
      final gone = at(0).content as RedactedContent;
      expect((gone.byId, gone.reason), (anna, 'a mistake'));
      expect(at(0).edit, isNull);
      expect(timeline.versionsOf(own.id), isEmpty);
      await expectLater(timeline.react(own.id, '👍'), failsWith(refused));
      timeline.rights = const ChatRights(canSend: true);
      await expectLater(timeline.delete(other.id), failsWith(refused));
    });

    test('pins are fetched only when they are wanted', () async {
      timeline
        ..elsewhere['old'] = message('long ago')
        ..pins = ['gone', 'old', other.id];
      ReferenceState pin(int i) => timeline.state.pins[i].message.state;
      expect(
        [pin(0), pin(1), pin(2)],
        [
          ReferenceState.notLoaded,
          ReferenceState.notLoaded,
          ReferenceState.found,
        ],
      );
      await timeline.loadPins();
      expect([pin(0), pin(1)], [ReferenceState.missing, ReferenceState.found]);
      timeline.answer = FakeAnswer.waits;
      await timeline.unpin(other.id);
      expect(timeline.state.pins, hasLength(2));
      await timeline.pin(own.id);
      expect(timeline.state.pins.last.pending!.kind, ChangeKind.pin);
    });

    test('sends nothing to a changed identity or from outside', () async {
      timeline.issues = const [
        RecipientIssue(ben, RecipientProblem.identityChanged, identity: 'k'),
      ];
      await expectLater(
        timeline.send('x'),
        failsWith(AccountFailure.identityChanged),
      );
      timeline
        ..issues = []
        ..isMember = false;
      expect(timeline.state.rights, const ChatRights());
      await expectLater(
        timeline.send('x'),
        failsWith(refused, RefusalReason.notAllowed),
      );
      await timeline.close();
      await expectLater(
        timeline.send('x'),
        failsWith(AccountFailure.wrongState),
      );
    });
  });

  group('an account', () {
    late FakeAccount account;
    setUp(() {
      account = FakeAccount(
        chats: [chat('a', name: 'Garden', unread: 2, isMarkedUnread: true)],
        messages: {
          'a': [message('new'), message('old'), message('mine', sender: mira)],
        },
      );
      addTearDown(account.close);
    });

    test('reading ends the count and never moves back', () async {
      final [newest, middle, _] = account.timelines['a']!.state.messages;
      await account.markRead('a', messageId: middle.id, tellOthers: false);
      expect(account.chats.single.unread, 1);
      expect(account.chats.single.isMarkedUnread, isFalse);
      await account.markRead('a', tellOthers: false);
      await account.markUnread('a');
      expect(account.chats.single.isMarkedUnread, isTrue);
      expect(account.timelines['a']!.state.readUpTo, newest.id);
    });

    test('drafts end with the account', () async {
      await account.saveDraft('a', const Draft('half', replyTo: 'x'));
      expect(account.draftOf('a')!.replyTo, 'x');
      account.state = AccountState.ended;
      expect(account.draftOf('a'), isNull);
      account
        ..state = AccountState.signedOut
        ..state = AccountState.online;
      expect(account.draftOf('a'), isNull);
    });

    test('hides ignored people everywhere', () async {
      account.directory.entries = Entries(
        invitations: [
          Invitation(
            chatId: '!i:example.org',
            inviter: person(mira),
            name: null,
            topic: null,
            isDirect: true,
            isEncrypted: true,
          ),
        ],
      );
      final timeline = await account.openTimeline('a');
      await account.directory.decline('!i:example.org', ignoreInviter: true);
      expect(account.ignoredPeople, {mira});
      expect(timeline.state.messages, hasLength(2));
      await account.stopIgnoring(mira);
      expect(timeline.state.messages, hasLength(3));
      await expectLater(
        account.ignore(anna),
        failsWith(refused, RefusalReason.invalidInput),
      );
    });

    test('a chat can end from outside', () async {
      final timeline = await account.openTimeline('a');
      final isOver = expectLater(timeline.states, emitsThrough(emitsDone));
      await account.endChat('a', reason: 'too loud');
      await isOver;
      expect(timeline.state.isMember, isFalse);
      expect(account.chats, isEmpty);
      final ending = account.directory.entries.endings.single;
      expect((ending.name, ending.reason), ('Garden', 'too loud'));
      await account.directory.dismissEnding('a');
      expect(account.directory.entries, Entries());
    });

    test('ways into a chat', () async {
      final directory = account.directory;
      final link = directory.readLink('#garden:example.org')! as RoomLink;
      expect(directory.readLink('${directory.writeLink(link)}'), link);
      expect(directory.readLink('nonsense'), isNull);
      await expectLater(
        directory.preview(link),
        failsWith(refused, RefusalReason.notFound),
      );
      directory.previews[link.address] = ChatPreview(
        link: link,
        entry: ChatEntry.ask,
        chatId: '!g:example.org',
        name: 'Garden',
      );
      await expectLater(
        directory.join(link),
        failsWith(refused, RefusalReason.notAllowed),
      );
      await directory.askToJoin(link);
      expect((await directory.preview(link)).entry, ChatEntry.asked);
      await directory.withdraw('!g:example.org');
      expect((await directory.preview(link)).entry, ChatEntry.ask);

      final id = await directory.startChat(ben);
      expect(await directory.startChat(ben), id, reason: 'the same chat');
      final found = await directory.findPeople('@new:example.org');
      expect(found.single.isConfirmed, isFalse);
      directory.notInvited[mira] = const AccountException(refused);
      final group = await directory.createGroup(
        const NewGroup(name: 'Trip', people: [ben, mira]),
      );
      expect(group.notInvited.keys, [mira]);
      expect(account.chats.first.people, ['Ben']);
    });

    test('settings allow only what they say', () async {
      final settings = await account.openSettings('a') as FakeSettings;
      settings.others = [
        FakeSettings.member(mira, state: MemberState.asking, reason: 'please'),
      ];
      await settings.setName('Balcony');
      expect(account.chats.single.name, 'Balcony');
      await settings.loadMembers();
      expect(settings.state.isOnlyAdmin, isTrue);
      await settings.invite(mira);
      expect(settings.state.members.last.state, MemberState.invited);
      await settings.setRole(ben, ChatRole.admin);
      expect(settings.state.isOnlyAdmin, isFalse);
      const notAllowed = RefusalReason.notAllowed;
      await expectLater(settings.ban(ben), failsWith(refused, notAllowed));
      await settings.ban(mira, reason: 'spam');
      await settings.unban(mira);
      expect(settings.state.members, hasLength(2));
      await expectLater(
        settings.turnOnEncryption(),
        failsWith(refused, notAllowed),
      );
      await settings.setPicture(Uint8List(3));
      expect(settings.state.pictureId, isNotNull);
      expect(await settings.loadPicture(), hasLength(3));
      await account.leave('a');
      expect(settings.state.isMember, isFalse);
    });
  });
}
