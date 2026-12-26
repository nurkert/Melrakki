// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 6))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/meddler.dart';
import '../support/storage.dart';

/// Our app and Element Web in one chat, which somebody else has opened.
final class _Talk {
  _Talk._(
    this.line,
    this.timeline,
    this.element,
    this.host, {
    required this.chat,
    required this.isEncrypted,
    required this.me,
    required this.bob,
  });

  static Future<_Talk> begin({required bool isEncrypted}) async {
    final line = Meddler();
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    final alice = await storage.openAccount(httpClient: line);
    addTearDown(alice.close);
    await alice.signInAs(await register('alice'));
    await alice.reaches(AccountState.online);
    await alice.createIdentity();
    final me = alice.identity!.userId;
    final element = await ElementWeb.start();
    final bobName = await register('bob');
    final bob = '@$bobName:localhost';
    await element.signIn(bobName);
    final host = await RawUser.signUp('host');
    final chat = await host.createRoom(
      name: 'Polls',
      invite: [me, bob],
      isEncrypted: isEncrypted,
    );
    await enter(alice.sdkClient!, RoomId(chat));
    await element.openChat(chat);
    final room = alice.sdkClient!.getRoomById(RoomId(chat))!;
    await eventually(
      'everybody in the chat',
      () async => room.summary.mJoinedMemberCount == 3 ? true : null,
    );
    final timeline = await eventually(
      'the chat',
      () async => alice.chats.any((c) => c.id == chat)
          ? await alice.openTimeline(chat)
          : null,
    );
    return _Talk._(
      line,
      timeline,
      element,
      host,
      chat: chat,
      isEncrypted: isEncrypted,
      me: me,
      bob: bob,
    );
  }

  /// Between our app and the server.
  final Meddler line;
  final ChatTimeline timeline;

  /// Bob uses it.
  final ElementWeb element;
  final RawUser host;
  final String chat, me, bob;
  final bool isEncrypted;

  ChatPolls get polls => timeline.polls;

  Message? messageOf(String id) =>
      timeline.state.messages.where((m) => m.id == id).firstOrNull;
  PollContent poll(String id) => messageOf(id)!.content as PollContent;
  PollTally tally(String id) => poll(id).tally!;
  String option(String id, String text) =>
      poll(id).options.firstWhere((o) => o.text == text).id;
  Future<void> vote(String id, Set<String> texts) =>
      polls.vote(id, {for (final text in texts) option(id, text)});

  /// Starts [poll] here and waits until it is shown there.
  Future<String> start(NewPoll poll) async {
    await timeline.sendNew(poll);
    final sent = await timeline.shows(
      (s) =>
          s.messages.first.content is PollContent &&
          s.messages.first.delivery == Delivery.sent,
    );
    final id = sent.messages.first.id;
    await element.shows('our poll', (m) => m.id == id);
    polls.loadVotes(id);
    return id;
  }

  /// Waits until a poll that was started there is here.
  Future<void> comes(String id) async {
    await timeline.shows((_) => messageOf(id)?.content is PollContent);
    expect(
      messageOf(id)!.protection,
      isEncrypted ? isNot(Protection.none) : Protection.none,
    );
    polls.loadVotes(id);
  }

  Future<void> isSame(String id, Map<String, int> counts) async {
    await timeline.shows(
      (_) =>
          !tally(id).isOwnSending &&
          tally(id).votes == PollVotesState.complete &&
          poll(id).options
              .every((o) => tally(id).countOf(o.id) == counts[o.text]),
    );
    expect((tally(id).unreadable, tally(id).unencrypted), (0, 0));
    await element.shows(
      'the same counts $counts',
      (m) => m.id == id && '${m.counts}' == '$counts',
    );
  }

  Future<ElementMessage> there(String id) =>
      element.shows('the poll', (message) => message.id == id);
}

/// Polls between our app and Element Web, started, voted in, changed and ended
/// on either side. Both have to show the same.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  for (final isEncrypted in [true, false]) {
    final what = isEncrypted ? 'encrypted' : 'open';
    test('polls in both directions, $what', () async {
      final talk = await _Talk.begin(isEncrypted: isEncrypted);

      // Ours, visible: change, take back, end.
      final open = await talk.start(
        NewPoll(question: 'Tea?', options: ['Yes', 'No']),
      );
      expect((await talk.there(open)).choices, hasLength(2));
      await talk.element.vote('Tea?', 'Yes');
      await talk.isSame(open, {'Yes': 1, 'No': 0});
      expect(talk.polls.changeBarrier(open), PollBarrier.voted);
      await talk.vote(open, {'No'});
      await talk.isSame(open, {'Yes': 1, 'No': 1});
      await talk.vote(open, {'Yes'});
      await talk.isSame(open, {'Yes': 2, 'No': 0});
      await talk.element.vote('Tea?', 'No');
      await talk.isSame(open, {'Yes': 1, 'No': 1});
      await talk.vote(open, {});
      await talk.isSame(open, {'Yes': 0, 'No': 1});
      await talk.polls.end(open);
      await talk.timeline.shows((_) => talk.tally(open).isFinal);
      final ended = await talk.element.shows(
        'the result',
        (m) => m.id == open && m.text.contains('Final result'),
      );
      expect(ended.text, contains('1 vote'));
      expect(talk.tally(open).isWinner(talk.option(open, 'No')), isTrue);

      // Theirs, visible, with a vote of ours that comes too late.
      final theirs = await talk.element.startPoll('Cake?', [
        'Apple',
        'Plum',
        'None',
      ]);
      await talk.comes(theirs);
      expect(talk.poll(theirs).results, PollResults.visible);
      expect(talk.poll(theirs).choices, 1);
      expect(talk.poll(theirs).options.map((o) => o.text), [
        'Apple',
        'Plum',
        'None',
      ]);
      expect(talk.timeline.state.canEndPoll(talk.messageOf(theirs)!), isFalse);
      expect(
        talk.timeline.state.canChangePoll(talk.messageOf(theirs)!),
        isFalse,
      );
      await talk.vote(theirs, {'Plum'});
      await talk.element.vote('Cake?', 'Apple');
      await talk.isSame(theirs, {'Apple': 1, 'Plum': 1, 'None': 0});
      talk.line.isCut = true;
      await talk.vote(theirs, {'Apple'});
      await talk.element.endPoll(theirs);
      await talk.element.shows(
        'their result',
        (m) => m.id == theirs && m.text.contains('Final result'),
      );
      talk.line.isCut = false;
      await talk.host.send(talk.chat, 'org.example.wake', <String, Object?>{});
      await talk.timeline.shows(
        (_) =>
            talk.tally(theirs).isEnded &&
            talk.messageOf(theirs)!.pending.isEmpty &&
            talk.tally(theirs).ownProblem == OwnVoteProblem.late,
      );
      expect(talk.tally(theirs).ownOptionIds, {talk.option(theirs, 'Plum')});
      expect(talk.tally(theirs).rejected, 1);
      final late = await talk.element.shows(
        'the late vote',
        (m) => m.id == theirs && m.text.contains('2 votes'),
      );
      expect(late.text, contains('Final result'));
      await expectLater(
        talk.polls.vote(theirs, {talk.option(theirs, 'None')}),
        failsWith(AccountFailure.refused),
      );

      // Ours, hidden, with several choices. Element lets people choose one.
      final hidden = await talk.start(
        NewPoll(
          question: 'Which days?',
          options: ['Friday', 'Saturday', 'Sunday'],
          most: null,
          results: PollResults.hidden,
        ),
      );
      await talk.vote(hidden, {'Friday', 'Sunday'});
      await talk.element.vote('Which days?', 'Sunday');
      await talk.timeline.shows((_) => !talk.tally(hidden).isOwnSending);
      // Neither app tells that somebody has voted, but the server does.
      await eventually('both votes', () async {
        final page = await talk.host.request(
          'GET',
          '/_matrix/client/v1/rooms/${Uri.encodeComponent(talk.chat)}/relations/'
              '${Uri.encodeComponent(hidden)}/m.reference',
        );
        final json = jsonDecode(page.body) as Map<String, Object?>;
        return (json['chunk']! as List).length == 2 ? true : null;
      });
      expect(talk.tally(hidden).isWithheld, isTrue);
      expect(talk.tally(hidden).voters, isEmpty);
      final closed = await talk.there(hidden);
      expect(closed.counts, isEmpty);
      await talk.polls.end(hidden);
      await talk.timeline.shows((_) => talk.tally(hidden).isFinal);
      expect(
        [
          for (final o in talk.poll(hidden).options)
            talk.tally(hidden).countOf(o.id),
        ],
        [1, 0, 2],
      );
      final both = await talk.element.shows(
        'the hidden result',
        (m) => m.id == hidden && m.text.contains('Final result'),
      );
      expect(
        both.text,
        stringContainsInOrder(['Friday', 'Saturday', 'Sunday']),
      );

      // Theirs, hidden.
      final secret = await talk.element.startPoll('Gift?', [
        'Book',
        'Game',
      ], isHidden: true);
      await talk.comes(secret);
      expect(talk.poll(secret).results, PollResults.hidden);
      await talk.element.vote('Gift?', 'Book');
      await talk.vote(secret, {'Game'});
      await talk.timeline.shows((_) => !talk.tally(secret).isOwnSending);
      expect(talk.tally(secret).isWithheld, isTrue);
      expect(talk.tally(secret).ownOptionIds, {talk.option(secret, 'Game')});
      await talk.element.endPoll(secret);
      await talk.timeline.shows((_) => talk.tally(secret).isFinal);
      expect(talk.tally(secret).voters, {
        talk.option(secret, 'Book'): [talk.bob],
        talk.option(secret, 'Game'): [talk.me],
      });
    });

    // What Element 1.12.36 makes of a corrected poll is the same for its own and
    // for ours: it says at once that it was edited, but goes on showing the
    // words from before, and votes for those.
    test('corrected polls in both directions, $what', () async {
      final talk = await _Talk.begin(isEncrypted: isEncrypted);

      // Theirs. Element gives every answer a new ID.
      final changed = await talk.element.startPoll('Film?', ['Old', 'New']);
      await talk.comes(changed);
      await talk.element.changePoll(changed, 'Which film?');
      await talk.timeline.shows(
        (_) => talk.poll(changed).question == 'Which film?',
      );
      await talk.vote(changed, {'New'});
      await talk.timeline.shows((_) => talk.tally(changed).voterCount == 1);

      // Ours. An answer that stays keeps its ID, so votes for it count.
      final corrected = await talk.start(
        NewPoll(question: 'Walk?', options: ['Forrest', 'Lake']),
      );
      await talk.polls.edit(
        corrected,
        NewPoll(question: 'Walk?', options: ['Forest', 'Lake']),
      );
      await talk.element.shows(
        'that it was changed',
        (m) => m.id == corrected && m.text.contains('(edited)'),
      );
      await talk.element.vote('Walk?', 'Lake');
      await talk.timeline.shows((_) => talk.tally(corrected).voterCount == 1);
      // A vote for words that are gone counts for no others.
      await talk.element.vote('Walk?', 'Forrest');
      await talk.timeline.shows((_) => talk.tally(corrected).rejected == 1);
      expect(talk.tally(corrected).voterCount, 0);

      await talk.element.reload();
      if (isEncrypted) {
        // It reads the change before it has opened it.
        const lost = "Can't load this message";
        await eventually(
          'what Element cannot load',
          () async => (await talk.element.notices(lost)).contains('shows $lost')
              ? true
              : null,
        );
        return;
      }
      await talk.element.shows(
        'the corrected answer',
        (m) => m.id == corrected && m.choices.any((c) => c.contains('Forest')),
      );
      // The first vote after that shows only when the page is loaded again.
      await talk.element.vote('Walk?', 'Forest');
      await talk.element.vote('Which film?', 'Old');
      await talk.timeline.shows(
        (_) =>
            talk.tally(corrected).voterCount == 1 &&
            talk.tally(changed).voterCount == 2,
      );
      await talk.element.reload();
      await talk.isSame(corrected, {'Forest': 1, 'Lake': 0});
      await talk.isSame(changed, {'Old': 1, 'New': 1});
    });
  }
}
