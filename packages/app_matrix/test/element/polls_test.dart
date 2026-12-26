// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

const _poll = 'org.matrix.msc3381.poll';
const _text = 'org.matrix.msc1767.text';

/// Votes that are given in Element are read here, and both show the same.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  for (final isEncrypted in [true, false]) {
    test('votes of Element count here, '
        '${isEncrypted ? 'encrypted' : 'open'}', () async {
      final alice = await signedIn(await register('alice'));
      final carol = await otherDevice(await register('carol'));
      addTearDown(carol.dispose);
      await carol.initCryptoIdentity();
      final bobName = await register('bob');
      final bob = '@$bobName:localhost';
      final element = await ElementWeb.start();
      await element.signIn(bobName);
      final id = await carol.createRoom(
        name: 'Polls',
        invite: [UserId(alice.identity!.userId), UserId(bob)],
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
      await inside(carol, id);
      await enter(alice.sdkClient!, id);
      await element.openChat('$id');
      final room = carol.getRoomById(id)!;
      await eventually(
        'everybody in the chat',
        () async => room.summary.mJoinedMemberCount == 3 ? true : null,
      );
      final poll =
          '${await room.sendEvent({
            _text: 'Tea?',
            '$_poll.start': {
              'question': {_text: 'Tea?'},
              'answers': [
                {'id': 'y', _text: 'Yes'},
                {'id': 'n', _text: 'No'},
              ],
              'max_selections': 1,
              'kind': '$_poll.disclosed',
            },
          }, type: '$_poll.start')}';
      final timeline = await eventually(
        'the chat',
        () async => alice.chats.any((c) => c.id == '$id')
            ? await alice.openTimeline('$id')
            : null,
      );
      PollContent? shown() => timeline.state.messages
          .where((m) => m.id == poll)
          .map((m) => m.content)
          .whereType<PollContent>()
          .firstOrNull;
      await timeline.shows((_) => shown() != null);
      timeline.polls.loadVotes(poll);

      Future<void> isSame(Map<String, int> counts) async {
        await timeline.shows(
          (_) =>
              shown()!.tally!.votes == PollVotesState.complete &&
              shown()!.options.every(
                (o) => shown()!.tally!.countOf(o.id) == counts[o.text],
              ),
        );
        final there = await element.shows(
          'the same counts',
          (message) => message.id == poll && '${message.counts}' == '$counts',
        );
        expect(there.counts, counts);
      }

      await element.shows('the poll', (message) => message.id == poll);
      await element.vote('Tea?', 'Yes');
      await isSame({'Yes': 1, 'No': 0});
      expect(shown()!.tally!.voters['y'], [bob]);
      await room.sendEvent({
        'm.relates_to': {'rel_type': 'm.reference', 'event_id': poll},
        '$_poll.response': {
          'answers': ['n'],
        },
      }, type: '$_poll.response');
      await isSame({'Yes': 1, 'No': 1});
      await element.vote('Tea?', 'No');
      await isSame({'Yes': 0, 'No': 2});
      expect(shown()!.tally!.unreadable, 0);
      expect(shown()!.tally!.unencrypted, 0);
    });
  }
}
