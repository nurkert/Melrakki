// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/meddler.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Polls between two of our apps over a real server, one of which loses its
/// connection now and then:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  /// The connection is back. Something new ends the question for news that was
  /// asked before, which nobody would answer for half a minute.
  Future<void> mend(Meddler line, RawUser watcher, String chat) async {
    line.isCut = false;
    await watcher.send(chat, 'org.example.wake', <String, Object?>{});
  }

  for (final isEncrypted in [true, false]) {
    final what = isEncrypted ? 'an encrypted' : 'an open';

    /// Alice and Bob in one chat. Bob is behind [line].
    Future<
      ({
        MatrixAccount alice,
        MatrixAccount bob,
        ChatTimeline atAlice,
        ChatTimeline atBob,
        RawUser watcher,
        String chat,
      })
    >
    talk(Meddler line, Storage storage) async {
      final alice = await signedIn(await register('alice'));
      final bob = await storage.openAccount(httpClient: line);
      addTearDown(bob.close);
      await bob.signInAs(await register('bob'));
      await bob.reaches(AccountState.online);
      // Devices that nobody confirmed get no keys.
      for (final account in [alice, bob]) {
        await account.createIdentity();
      }
      final watcher = await RawUser.signUp('watcher');
      final id = RoomId(
        await watcher.createRoom(
          name: 'Polls',
          invite: [alice.identity!.userId, bob.identity!.userId],
          isEncrypted: isEncrypted,
        ),
      );
      await enter(alice.sdkClient!, id);
      await enter(bob.sdkClient!, id);
      final room = alice.sdkClient!.getRoomById(id)!;
      await eventually(
        'everybody in the chat',
        () async => room.summary.mJoinedMemberCount == 3 ? true : null,
      );
      Future<ChatTimeline> open(MatrixAccount account) => eventually(
        'the chat',
        () async => account.chats.any((c) => c.id == '$id')
            ? await account.openTimeline('$id')
            : null,
      );
      return (
        alice: alice,
        bob: bob,
        atAlice: await open(alice),
        atBob: await open(bob),
        watcher: watcher,
        chat: '$id',
      );
    }

    test('two apps end with the same poll in $what chat', () async {
      final line = Meddler();
      final storage = await Storage.temporary();
      addTearDown(storage.delete);
      final (:alice, :bob, :atAlice, :atBob, :watcher, :chat) = await talk(
        line,
        storage,
      );
      final (a, b) = (alice.identity!.userId, bob.identity!.userId);

      Message? pollIn(ChatTimeline timeline) => timeline.state.messages
          .where((m) => m.content is PollContent)
          .firstOrNull;
      PollContent? poll(ChatTimeline timeline) =>
          pollIn(timeline)?.content as PollContent?;
      PollTally tally(ChatTimeline timeline) => poll(timeline)!.tally!;

      await atAlice.sendNew(
        NewPoll(
          question: 'Lunch?',
          options: ['Soup', 'Bread', 'Salad'],
          results: PollResults.visible,
        ),
      );
      await atAlice.shows((_) => pollIn(atAlice)?.delivery == Delivery.sent);
      final id = pollIn(atAlice)!.id;
      await atBob.shows((_) => pollIn(atBob)?.id == id);
      expect(
        pollIn(atBob)!.protection,
        isEncrypted ? isNot(Protection.none) : Protection.none,
      );
      for (final timeline in [atAlice, atBob]) {
        timeline.polls.loadVotes(id);
        await timeline.shows(
          (_) => tally(timeline).votes == PollVotesState.complete,
        );
      }

      /// How many events are about the poll. The server sees that in every chat.
      Future<int> count() async {
        final page = await watcher.request(
          'GET',
          '/_matrix/client/v1/rooms/${Uri.encodeComponent(chat)}/relations/'
              '${Uri.encodeComponent(id)}/m.reference?limit=100',
        );
        final json = jsonDecode(page.body) as Map<String, Object?>;
        return (json['chunk']! as List).length;
      }

      Future<void> both(Map<String, List<String>> voters) async {
        for (final timeline in [atAlice, atBob]) {
          await timeline.shows(
            (_) =>
                !tally(timeline).isOwnSending &&
                {
                      for (final option in poll(timeline)!.options)
                        option.text: tally(timeline).voters[option.id] ?? [],
                    }.toString() ==
                    voters.toString(),
          );
          expect(tally(timeline).unencrypted, 0);
          expect(tally(timeline).unreadable, 0);
        }
      }

      String option(String text) =>
          poll(atBob)!.options.firstWhere((o) => o.text == text).id;

      // A correction, as long as nobody has voted.
      expect(atAlice.polls.changeBarrier(id), isNull);
      await atAlice.polls.edit(
        id,
        NewPoll(
          question: 'Lunch?',
          options: ['Soup', 'Bread', 'Pasta'],
          results: PollResults.visible,
        ),
      );
      for (final timeline in [atAlice, atBob]) {
        await timeline.shows((_) => poll(timeline)!.options[2].text == 'Pasta');
      }
      expect(poll(atBob)!.options, poll(atAlice)!.options);

      // Several presses within a second are one vote.
      final presses = [
        for (final text in ['Soup', 'Bread', 'Pasta', 'Soup'])
          atBob.polls.vote(id, {option(text)}),
      ];
      expect(tally(atBob).ownOptionIds, {option('Soup')});
      await Future.wait(presses);
      await both({
        'Soup': [b],
        'Bread': [],
        'Pasta': [],
      });
      expect(await count(), 1);
      await expectLater(
        atAlice.polls.edit(id, NewPoll(question: 'No?', options: ['a', 'b'])),
        failsWith(AccountFailure.refused),
      );

      await atAlice.polls.vote(id, {option('Bread')});
      await both({
        'Soup': [b],
        'Bread': [a],
        'Pasta': [],
      });
      // Changed, and taken back.
      await atBob.polls.vote(id, {option('Bread')});
      await both({
        'Soup': [],
        'Bread': [a, b],
        'Pasta': [],
      });
      await atAlice.polls.vote(id, {});
      await both({
        'Soup': [],
        'Bread': [b],
        'Pasta': [],
      });

      // Without a connection it waits, and only the last choice leaves.
      final before = await count();
      line.isCut = true;
      await atBob.polls.vote(id, {option('Soup')});
      await atBob.polls.vote(id, {option('Pasta')});
      expect(tally(atBob).isOwnSending, isTrue);
      expect(tally(atBob).ownOptionIds, {option('Pasta')});
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await count(), before);
      await mend(line, watcher, chat);
      await both({
        'Soup': [],
        'Bread': [],
        'Pasta': [b],
      });
      expect(await count(), before + 1);

      // Bob may not end it. He votes without a connection while it ends.
      await expectLater(atBob.polls.end(id), failsWith(AccountFailure.refused));
      line.isCut = true;
      await atBob.polls.vote(id, {option('Soup')});
      await atAlice.polls.end(id);
      await atAlice.shows((_) => tally(atAlice).isFinal);
      await mend(line, watcher, chat);
      await atBob.shows(
        (_) =>
            tally(atBob).isFinal &&
            tally(atBob).ownProblem == OwnVoteProblem.late &&
            pollIn(atBob)!.pending.isEmpty,
      );
      await atAlice.shows((_) => tally(atAlice).rejected == 1);
      await both({
        'Soup': [],
        'Bread': [],
        'Pasta': [b],
      });
      for (final timeline in [atAlice, atBob]) {
        expect(tally(timeline).isWinner(option('Pasta')), isTrue);
        expect(tally(timeline).rejected, 1);
        expect(timeline.state.canVote(pollIn(timeline)!), isFalse);
        final line = timeline.state.messages.firstWhere(
          (m) => m.content is PollEndedContent,
        );
        expect(
          line.content,
          PollEndedContent(pollId: id, question: 'Lunch?', isConfirmed: true),
        );
      }
      expect(tally(atAlice).endedAt, tally(atBob).endedAt);
      final names = await atAlice.polls.votersOf(id);
      expect(names.keys, [b]);
    });

    test('several choices and a hidden result in $what chat', () async {
      final line = Meddler();
      final storage = await Storage.temporary();
      addTearDown(storage.delete);
      final (alice: _, :bob, :atAlice, :atBob, :watcher, :chat) = await talk(
        line,
        storage,
      );
      PollContent? poll(ChatTimeline timeline) => timeline.state.messages
          .map((m) => m.content)
          .whereType<PollContent>()
          .firstOrNull;
      // The poll, a vote and the end of somebody without a connection.
      line.isCut = true;
      await atBob.sendNew(
        NewPoll(
          question: 'Which days?',
          options: ['Friday', 'Saturday', 'Sunday'],
          most: null,
          results: PollResults.hidden,
        ),
      );
      await atBob.shows((_) => poll(atBob) != null);
      final early = atBob.state.messages.first.id;
      final ids = [for (final o in poll(atBob)!.options) o.id];
      await atBob.polls.vote(early, {ids[0], ids[2]});
      await mend(line, watcher, chat);
      await atAlice.shows((_) => poll(atAlice) != null);
      final id = atAlice.state.messages
          .firstWhere((m) => m.content is PollContent)
          .id;
      atAlice.polls.loadVotes(id);
      await atAlice.shows(
        (_) => poll(atAlice)!.tally!.votes == PollVotesState.complete,
      );
      expect(poll(atAlice)!.choices, 3);
      expect(poll(atAlice)!.tally!.isWithheld, isTrue);
      expect(poll(atAlice)!.tally!.voters, isEmpty);
      await atAlice.polls.vote(id, {ids[1], ids[2]});
      await atAlice.shows((_) => !poll(atAlice)!.tally!.isOwnSending);
      await atBob.shows(
        (s) => s.messages.any((m) => m.id == id && m.pending.isEmpty),
      );
      await atBob.polls.end(id);
      for (final timeline in [atAlice, atBob]) {
        timeline.polls.loadVotes(id);
        await timeline.shows((_) => poll(timeline)!.tally!.isFinal);
        final tally = poll(timeline)!.tally!;
        expect([for (final id in ids) tally.countOf(id)], [1, 1, 2]);
        expect(tally.isWinner(ids[2]), isTrue);
      }
      expect(poll(atAlice)!.tally!.voters, poll(atBob)!.tally!.voters);
      expect(poll(atBob)!.tally!.voters[ids[0]], [bob.identity!.userId]);
    });
  }

  test('two devices of one person end with one vote, the last one', () async {
    final name = await register('alice');
    final line = Meddler();
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    final home = await signedIn(name);
    final phone = await storage.openAccount(httpClient: line);
    addTearDown(phone.close);
    await phone.signInAs(name);
    await phone.reaches(AccountState.online);
    final watcher = await RawUser.signUp('watcher');
    final id = RoomId(
      await watcher.createRoom(
        name: 'Polls',
        invite: [home.identity!.userId],
        isEncrypted: false,
      ),
    );
    await enter(home.sdkClient!, id);
    await inside(phone.sdkClient!, id);
    Future<ChatTimeline> open(MatrixAccount account) => eventually(
      'the chat',
      () async => account.chats.any((c) => c.id == '$id')
          ? await account.openTimeline('$id')
          : null,
    );
    final (atHome, atPhone) = (await open(home), await open(phone));
    await atHome.sendNew(NewPoll(question: 'Lunch?', options: ['Yes', 'No']));
    PollContent? poll(ChatTimeline timeline) => timeline.state.messages
        .where((m) => m.delivery != Delivery.sending)
        .map((m) => m.content)
        .whereType<PollContent>()
        .firstOrNull;
    await atHome.shows((_) => poll(atHome) != null);
    await atPhone.shows((_) => poll(atPhone) != null);
    final start = atPhone.state.messages
        .firstWhere((m) => m.content is PollContent)
        .id;
    final [yes, no] = [for (final o in poll(atHome)!.options) o.id];
    Future<Set<String>> settled() => eventually('one result', () async {
      final tallies = [
        for (final timeline in [atHome, atPhone]) poll(timeline)!.tally!,
      ];
      final [a, b] = tallies;
      final isDone =
          tallies.every((t) => !t.isOwnSending && t.voterCount == 1) &&
          a.ownOptionIds.single == b.ownOptionIds.single;
      return isDone ? a.ownOptionIds : null;
    });

    // At once, again and again: whoever is last, both say the same.
    for (var round = 0; round < 5; round++) {
      await Future.wait([
        atHome.polls.vote(start, {round.isEven ? yes : no}),
        atPhone.polls.vote(start, {round.isEven ? no : yes}),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(await settled(), hasLength(1));
    }
    // One without a connection is the last one once it is back.
    await atHome.polls.vote(start, {yes});
    await atPhone.shows(
      (_) => poll(atPhone)!.tally!.ownOptionIds.contains(yes),
    );
    line.isCut = true;
    await atPhone.polls.vote(start, {no});
    await atHome.polls.vote(start, const {});
    await atHome.shows((_) {
      final tally = poll(atHome)!.tally!;
      return tally.voterCount == 0 && !tally.isOwnSending;
    });
    await mend(line, watcher, '$id');
    await eventually(
      'the vote of the phone',
      () async => poll(atHome)!.tally!.ownOptionIds.contains(no) ? true : null,
    );
    expect(await settled(), {no});
  });
}
