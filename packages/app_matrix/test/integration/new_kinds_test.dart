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

/// Polls, stickers and places of another app over a real server, which counts
/// each encrypted vote as unread:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  for (final isEncrypted in [true, false]) {
    final what = isEncrypted ? 'an encrypted' : 'an open';
    test('votes are nothing new in $what chat', () async {
      final alice = await signedIn(await register('alice'));
      final bob = await otherDevice(await register('bob'));
      addTearDown(bob.dispose);
      final id = await bob.createRoom(
        invite: [UserId(alice.identity!.userId)],
        preset: CreateRoomPreset.trustedPrivateChat,
        initialState: [
          if (isEncrypted)
            StateEvent(
              type: EventTypes.Encryption,
              content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
            ),
        ],
      );
      await alice.sdkClient!.joinRoom(id);
      final room = await eventually('both in the chat', () async {
        final room = bob.getRoomById(id);
        return room?.summary.mJoinedMemberCount == 2 &&
                room!.encrypted == isEncrypted
            ? room
            : null;
      });
      final timeline = await eventually(
        'the chat',
        () async => alice.chats.any((c) => c.id == '$id')
            ? await alice.openTimeline('$id')
            : null,
      );
      Chat chat() => alice.chats.firstWhere((c) => c.id == '$id');
      Future<void> isListed(bool Function(Chat chat) test) => until<List<Chat>>(
        alice.chatUpdates,
        () => alice.chats,
        (_) => test(chat()),
      );

      await room.sendTextEvent('before');
      await timeline.message('before');
      await alice.markRead('$id', tellOthers: false);
      await isListed((c) => c.unread == 0);

      final poll = await room.sendEvent({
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
      }, type: '$_poll.start');
      final about = {'rel_type': 'm.reference', 'event_id': poll};
      for (var i = 0; i < 12; i++) {
        await room.sendEvent({
          'm.relates_to': about,
          '$_poll.response': {
            'answers': [if (i.isEven) 'a' else 'b'],
          },
        }, type: '$_poll.response');
      }
      await room.sendEvent({
        'm.relates_to': about,
        '$_poll.end': <String, Object?>{},
        _text: 'The poll has ended',
      }, type: '$_poll.end');
      await timeline.shows((s) => s.messages.first.content is PollEndedContent);
      // An open poll is no notice by the rules of the server, an encrypted one
      // is, because the server cannot tell what it is.
      await isListed(
        (c) =>
            c.lastMessage?.content is PollContent &&
            c.unread == (isEncrypted ? 1 : 0),
      );
      expect(
        timeline.state.messages.first.content,
        PollEndedContent(
          pollId: '$poll',
          question: 'Lunch?',
          isConfirmed: true,
        ),
      );

      await room.sendEvent({
        'body': 'A waving fox',
        'info': {'mimetype': 'image/png', 'w': 256, 'h': 256},
        'url': 'mxc://localhost/invented',
      }, type: EventTypes.Sticker);
      await room.sendEvent({
        'msgtype': 'm.location',
        'body': 'geo:12.3456,-98.7654',
        'geo_uri': 'geo:12.3456,-98.7654',
      });
      await isListed((c) => c.lastMessage?.content is PlaceContent);
      final state = await timeline.shows(
        (s) => s.messages.first.content is PlaceContent,
      );
      expect(state.messages.take(4).map((m) => m.content), [
        const PlaceContent(
          point: GeoPoint(12.3456, -98.7654),
          isOwnPlace: true,
        ),
        isA<StickerContent>().having((s) => s.name, 'name', 'A waving fox'),
        isA<PollEndedContent>(),
        isA<PollContent>().having((p) => p.options, 'options', hasLength(2)),
      ]);
      await alice.markRead('$id', tellOthers: false);
      await isListed((c) => c.unread == 0);
    });
  }
}
