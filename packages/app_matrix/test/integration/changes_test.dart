// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/storage.dart';

/// What can be done with a message, between three encrypted accounts:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];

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
  });

  Future<MatrixAccount> signIn(String name) async {
    final storage = await Storage.temporary();
    storages.add(storage);
    final account = await storage.openAccount();
    accounts.add(account);
    await account.signInAs(await register(name));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    return account;
  }

  String idOf(MatrixAccount account) => account.identity!.userId;

  /// A chat that the first one creates, and everybody's view of it.
  Future<(String, List<ChatTimeline>)> chatOf(
    List<MatrixAccount> people,
  ) async {
    final id = await people.first.createChat([
      for (final other in people.skip(1)) idOf(other),
    ], name: people.length > 2 ? 'Invented' : null);
    for (final other in people.skip(1)) {
      await enter(other.sdkClient!, RoomId(id));
    }
    // Everybody has to know everybody, or a message lacks a key.
    for (final account in people) {
      final room = account.sdkClient!.getRoomById(RoomId(id))!;
      await eventually('the members', () async {
        await room.requestParticipants([Membership.join], true);
        return room.getParticipants([Membership.join]).length == people.length
            ? true
            : null;
      });
    }
    return (id, [for (final a in people) await a.openTimeline(id)]);
  }

  Future<Message> shown(
    ChatTimeline timeline,
    String id,
    bool Function(Message m) test,
  ) async => (await timeline.shows(
    (s) => s.messages.any((m) => m.id == id && test(m)),
  )).messages.firstWhere((m) => m.id == id);

  Future<Chat> listed(
    MatrixAccount account,
    bool Function(Chat chat) test,
  ) async => (await until(
    account.chatUpdates,
    () => account.chats,
    (chats) => chats.any(test),
    describe: (chats) => [
      for (final c in chats)
        '${c.unread} unread, ${c.mentions} mentions, marked: '
            '${c.isMarkedUnread}, last ${c.lastMessage?.content}',
    ].join('; '),
  )).firstWhere(test);

  /// All that the server has of a chat.
  Future<List<MatrixEvent>> onServer(MatrixAccount account, String chat) async {
    final page = await account.sdkClient!.getRoomEvents(
      RoomId(chat),
      Direction.b,
      limit: 100,
    );
    return page.chunk;
  }

  test('answer, edit and delete among three', () async {
    final people = [
      await signIn('alice'),
      await signIn('bob'),
      await signIn('carol'),
    ];
    final [alice, bob, _] = people;
    final (chat, [atAlice, atBob, atCarol]) = await chatOf(people);
    await atAlice.send('when?');
    final question = await atBob.message('when?');
    await atBob.send('at noom', target: SendTarget(replyTo: question.id));
    final answer = await atCarol.message('at noom');
    expect(answer.protection, Protection.confirmed);
    expect(answer.replyTo!.message!.content, const TextContent('when?'));
    final atAuthor = await atAlice.message('at noom');
    expect(atAuthor.mentionsMe, isTrue);
    expect(answer.mentionsMe, isFalse);

    await atBob.message('at noom', Delivery.sent);
    await atBob.edit(answer.id, 'at noon');
    for (final timeline in [atAlice, atCarol]) {
      final message = await shown(timeline, answer.id, (m) => m.edit != null);
      expect(message.content, const TextContent('at noon'));
      expect(message.edit!.hidesNewer, isFalse);
      expect(message.protection, Protection.confirmed);
      expect(message.replyTo!.id, question.id);
      expect(timeline.versionsOf(answer.id).map((v) => v.content), const [
        TextContent('at noom'),
        TextContent('at noon'),
      ]);
    }
    await expectLater(
      atCarol.edit(answer.id, 'never'),
      failsWith(AccountFailure.refused),
    );

    // Everything but the relations is unreadable for the server.
    final events = await onServer(alice, chat);
    expect(events.where((e) => e.type == EventTypes.Encrypted), hasLength(3));
    expect(events.where((e) => e.type == EventTypes.Message), isEmpty);

    // Bob may delete his own message, not Alice's; she created the chat and
    // may delete all.
    expect(atBob.state.rights.canDeleteOthers, isFalse);
    await expectLater(
      atBob.delete(question.id),
      failsWith(AccountFailure.refused),
    );
    await shown(atBob, answer.id, (m) => m.pending.isEmpty);
    await atBob.delete(answer.id, reason: 'wrong day');
    for (final timeline in [atAlice, atBob, atCarol]) {
      final message = await shown(
        timeline,
        answer.id,
        (m) => m.content is RedactedContent && m.pending.isEmpty,
      );
      final content = message.content as RedactedContent;
      expect((content.byId, content.reason), (idOf(bob), 'wrong day'));
    }
    // Also the edit, which would keep the text.
    final left = await onServer(alice, chat);
    expect(
      left.where(
        (e) =>
            e.type == EventTypes.Encrypted && e.content['ciphertext'] != null,
      ),
      hasLength(1),
    );

    await atCarol.send('spam');
    final spam = await atAlice.message('spam');
    await atAlice.delete(spam.id);
    final gone = await shown(
      atCarol,
      spam.id,
      (m) => m.content is RedactedContent,
    );
    expect((gone.content as RedactedContent).byId, idOf(alice));
    expect((gone.content as RedactedContent).reason, isNull);
  });

  test('reactions and pinned messages among three', () async {
    final people = [
      await signIn('alice'),
      await signIn('bob'),
      await signIn('carol'),
    ];
    final [_, bob, carol] = people;
    final (_, [atAlice, atBob, atCarol]) = await chatOf(people);
    await atAlice.send('lunch?');
    final id = (await atBob.message('lunch?')).id;
    await atCarol.message('lunch?');
    await atBob.react(id, '👍');
    await shown(atCarol, id, (m) => m.reactions.length == 1);
    await atCarol.react(id, '🎉');
    await shown(atBob, id, (m) => m.reactions.length == 2);
    await atCarol.react(id, '👍');
    for (final timeline in [atAlice, atBob, atCarol]) {
      final message = await shown(
        timeline,
        id,
        (m) => m.reactions.firstOrNull?.count == 2 && m.pending.isEmpty,
      );
      expect(message.reactions.map((r) => (r.symbol, r.count)), [
        ('👍', 2),
        ('🎉', 1),
      ]);
      expect(message.reactions.first.people.map((p) => p.id), [
        idOf(bob),
        idOf(carol),
      ]);
      expect(message.reactions.first.isMine, timeline != atAlice);
    }
    await atBob.takeBackReaction(id, '👍');
    await shown(atAlice, id, (m) => m.reactions.first.count == 1);

    // Pinning needs a right that Bob does not have.
    expect(atBob.state.rights.canPin, isFalse);
    await shown(atAlice, id, (m) => m.delivery == Delivery.sent);
    await atAlice.pin(id);
    final state = await atBob.shows((s) => s.pins.isNotEmpty);
    expect(
      state.pins.single.message.message!.content,
      const TextContent('lunch?'),
    );
    await atAlice.shows((s) => s.pins.singleOrNull?.pending == null);
    await atAlice.unpin(id);
    await atBob.shows((s) => s.pins.isEmpty);
  });

  test('a reaction taken back and given again stays', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final (_, [atAlice, atBob]) = await chatOf([alice, bob]);
    await atAlice.send('lunch?');
    final id = (await atBob.message('lunch?')).id;
    bool isSettled(Message m) =>
        m.pending.isEmpty && (m.reactions.singleOrNull?.isMine ?? false);
    await atBob.react(id, '👍');
    await shown(atBob, id, isSettled);
    for (var i = 0; i < 10; i++) {
      await atBob.takeBackReaction(id, '👍');
      if (i.isEven) await Future<void>.delayed(Duration(milliseconds: i));
      await atBob.react(id, '👍');
      await shown(atBob, id, isSettled);
    }
    await atBob.send('done');
    await atAlice.message('done');
    final reactions = atAlice.state.messages.last.reactions;
    expect(reactions.map((r) => (r.symbol, r.count)), [('👍', 1)]);
  });

  test('a member cannot delete by a hidden deletion', () async {
    final alice = await signIn('alice');
    final mallory = await otherDevice(await register('mallory'));
    addTearDown(mallory.dispose);
    final created = await alice.directory.createGroup(
      NewGroup(name: 'Invented', people: [mallory.userID!]),
    );
    final room = await eventually(
      'the invitation',
      () async => mallory.getRoomById(RoomId(created.chatId)),
    );
    await room.join();
    await eventually(
      'the chat',
      () async =>
          room.encrypted && room.membership == Membership.join ? true : null,
    );
    final timeline = await alice.openTimeline(created.chatId);
    await timeline.send('my own words');
    final own = await timeline.message('my own words', Delivery.sent);
    expect(room.canRedact, isFalse);
    final id = await room.sendEvent({
      'redacts': own.id,
      'reason': 'gone',
    }, type: EventTypes.Redaction);
    final arrived = await timeline.shows(
      (s) => s.messages.any((m) => m.id == id),
    );
    expect(arrived.messages.first.content, isA<UndecryptableContent>());
    await timeline.message('my own words', Delivery.sent);
    final storage = storages[accounts.indexOf(alice)];
    await alice.close();
    expect(await storage.dump(), contains('my own words'));
  });

  test('reading and writing, public and private', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final (chat, [atAlice, atBob]) = await chatOf([alice, bob]);
    await atAlice.send('one');
    await atAlice.send('two');
    final one = await atBob.message('one');
    final two = await atBob.message('two');
    expect((await listed(bob, (c) => c.unread == 2)).mentions, 0);

    await bob.markRead(chat, messageId: one.id, tellOthers: true);
    final read = await shown(atAlice, one.id, (m) => m.readBy.isNotEmpty);
    expect(read.readBy.single.person.id, idOf(bob));
    await listed(bob, (c) => c.unread == 1);
    await atBob.shows((s) => s.readUpTo == one.id);

    // In private: Bob's list knows, Alice's does not.
    await bob.markRead(chat, tellOthers: false);
    await atBob.shows((s) => s.readUpTo == two.id);
    await listed(bob, (c) => c.unread == 0);
    await eventually('the private receipt on the server', () async {
      final room = bob.sdkClient!.getRoomById(RoomId(chat))!;
      return room.receiptState.global.ownPrivate?.eventId == two.id
          ? true
          : null;
    });
    await atBob.setTyping(true);
    final typing = await atAlice.shows((s) => s.typing.isNotEmpty);
    expect(typing.typing.single.id, idOf(bob));
    expect(typing.messages.firstWhere((m) => m.id == two.id).readBy, isEmpty);
    await atBob.setTyping(false);
    await atAlice.shows((s) => s.typing.isEmpty);

    // An edit is nothing new to read; an answer to Bob names him.
    await atBob.send('three');
    final three = await atAlice.message('three');
    await atAlice.edit(two.id, 'two!');
    await shown(atBob, two.id, (m) => m.edit != null);
    await atAlice.send('four', target: SendTarget(replyTo: three.id));
    final counted = await listed(bob, (c) => c.unread > 0 && c.mentions > 0);
    expect((counted.unread, counted.mentions), (1, 1));

    await bob.markRead(chat, tellOthers: false);
    await bob.markUnread(chat);
    await listed(bob, (c) => c.isMarkedUnread && c.unread == 0);
    await eventually('the mark on the server', () async {
      final content = await bob.sdkClient!
          .getAccountDataPerRoom(
            bob.sdkClient!.userID!,
            RoomId(chat),
            'm.marked_unread',
          )
          .onError<MatrixException>((_, _) => {});
      return content['unread'] == true ? true : null;
    });
  });

  test('drafts stay on the device', () async {
    final alice = await signIn('alice');
    final bob = await signIn('bob');
    final (chat, [atAlice, _]) = await chatOf([alice, bob]);
    await alice.saveDraft(chat, const Draft('marker-of-a-draft'));
    await atAlice.send('something else');
    await atAlice.message('something else', Delivery.sent);
    final client = alice.sdkClient!;
    final all = await client.sync(fullState: true);
    expect('${all.toJson()}', isNot(contains('marker-of-a-draft')));
    expect('${all.toJson()}', contains(chat)); // the search looks at something
    expect(alice.draftOf(chat), const Draft('marker-of-a-draft'));
  });
}
