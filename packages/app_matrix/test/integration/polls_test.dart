// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

const _poll = 'org.matrix.msc3381.poll';
const _text = 'org.matrix.msc1767.text';

/// Votes of another app over a real server, on more than one page of it.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  for (final isEncrypted in [true, false]) {
    test('votes far from their poll are counted, '
        '${isEncrypted ? 'encrypted' : 'open'}', () async {
      final alice = await signedIn(await register('alice'));
      final bob = await otherDevice(await register('bob'));
      addTearDown(bob.dispose);
      final carol = await RawUser.signUp('carol');
      final id = await bob.createRoom(
        name: 'Polls',
        invite: [UserId(alice.identity!.userId), UserId(carol.id)],
        preset: CreateRoomPreset.privateChat,
        initialState: [
          if (isEncrypted)
            StateEvent(
              type: EventTypes.Encryption,
              stateKey: '',
              content: {'algorithm': 'm.megolm.v1.aes-sha2'},
            ),
        ],
      );
      await inside(bob, id);
      await enter(alice.sdkClient!, id);
      await carol.join('$id');
      final room = bob.getRoomById(id)!;
      await eventually(
        'everybody in the chat',
        () async => room.summary.mJoinedMemberCount == 3 ? true : null,
      );

      final poll =
          '${await room.sendEvent({
            _text: 'Lunch?',
            '$_poll.start': {
              'question': {_text: 'Lunch?'},
              'answers': [
                {'id': 'a', _text: 'Soup'},
                {'id': 'b', _text: 'Bread'},
              ],
              'max_selections': 1,
              'kind': '$_poll.disclosed',
            },
          }, type: '$_poll.start')}';
      final about = {'rel_type': 'm.reference', 'event_id': poll};
      Map<String, Object?> vote(String answer) => {
        'm.relates_to': about,
        '$_poll.response': {
          'answers': [answer],
        },
      };
      Future<String> send(Room from, String answer) async =>
          '${await from.sendEvent(vote(answer), type: '$_poll.response')}';

      await send(room, 'a');
      for (var i = 0; i < 110; i++) {
        await send(room, i.isEven ? 'a' : 'b');
      }
      // Never encrypted. In an encrypted chat it does not count.
      await carol.send('$id', '$_poll.response', vote('b'));

      final timeline = await eventually(
        'the chat',
        () async => alice.chats.any((c) => c.id == '$id')
            ? await alice.openTimeline('$id')
            : null,
      );
      PollTally? tally() => timeline.state.messages
          .where((m) => m.id == poll)
          .map((m) => m.content)
          .whereType<PollContent>()
          .firstOrNull
          ?.tally;
      Future<void> goTo(ChatTimeline timeline, bool Function() isHere) async {
        while (!isHere() && timeline.state.hasOlder) {
          await timeline.loadOlder();
        }
      }

      await goTo(timeline, () => tally() != null);
      timeline.polls.loadVotes(poll);
      await timeline.shows((_) => tally()?.votes == PollVotesState.complete);
      final bobs = '${bob.userID}';
      expect(tally()!.voters, {
        'b': [bobs, if (!isEncrypted) carol.id],
      });
      expect(tally()!.unencrypted, isEncrypted ? 1 : 0);
      expect(tally()!.unreadable, 0);

      final own = alice.sdkClient!.getRoomById(id)!;
      final mine = await send(own, 'a');
      await timeline.shows((_) => tally()!.ownOptionIds.contains('a'));
      await own.redactEvent(EventId(mine));
      await timeline.shows((_) => tally()!.ownOptionIds.isEmpty);
      await carol.send('$id', '$_poll.end', {
        'm.relates_to': about,
        '$_poll.end': <String, Object?>{},
      });
      await timeline.shows((_) => tally()!.hasFalseEnd);
      await room.sendEvent({
        'm.relates_to': about,
        '$_poll.end': <String, Object?>{},
        _text: 'The poll has ended',
      }, type: '$_poll.end');
      await timeline.shows((_) => tally()!.isFinal);
      await send(room, 'a');
      await timeline.shows((_) => tally()!.rejected == 1);
      expect(tally()!.isWinner('b'), isTrue);

      // What was open comes back the same when it is opened again.
      final before = tally();
      await timeline.close();
      final again = await alice.openTimeline('$id');
      await goTo(again, () => again.state.messages.any((m) => m.id == poll));
      again.polls.loadVotes(poll);
      PollTally now() =>
          (again.state.messages.firstWhere((m) => m.id == poll).content
                  as PollContent)
              .tally!;
      await again.shows((_) => now().votes == PollVotesState.complete);
      expect(now(), before);
    });
  }
}
