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

  // What is taken off the number of the server has to be what it counts.
  test('an encrypted event counts unless it is an edit or deleted', () async {
    final bob = await RawUser.signUp('bob');
    final watcher = await RawUser.signUp('watcher');
    final alice = await signedIn(await register('alice'));
    final chat = await bob.createRoom(
      invite: [watcher.id, alice.identity!.userId],
      isEncrypted: true,
    );
    await watcher.join(chat);
    await enter(alice.sdkClient!, RoomId(chat));
    await inside(alice.sdkClient!, RoomId(chat));
    // Every 30 seconds Synapse sums up what it has counted, and from then on the
    // invitation counts as well, until something was read.
    final first = await bob.send(chat, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'start',
    });
    await watcher.call(
      'POST',
      '/rooms/${Uri.encodeComponent(chat)}/receipt/m.read.private/'
          '${Uri.encodeComponent(first)}',
      {},
    );
    await alice.sdkClient!.postReceipt(
      RoomId(chat),
      ReceiptType.mReadPrivate,
      EventId(first),
    );
    // Synapse remembers its answer to the same request for a while.
    var since = '';
    Future<Object?> counted() async {
      final sync = await watcher.call('GET', '/sync?timeout=0$since');
      since = '&since=${sync['next_batch']}';
      final joined = (sync['rooms']! as Map)['join']! as Map;
      final counts = (joined[chat]! as Map)['unread_notifications']! as Map;
      return counts['notification_count'];
    }

    // The server sees nothing but the relation, and nobody has the key.
    Future<String> hide([String? type, String? about]) => bob.send(
      chat,
      'm.room.encrypted',
      {
        'algorithm': 'm.megolm.v1.aes-sha2',
        'ciphertext': 'invented',
        'session_id': 'invented',
        if (type != null) 'm.relates_to': {'rel_type': type, 'event_id': about},
      },
    );
    final messages = [for (var i = 0; i < 150; i++) await hide()];
    expect(await counted(), 150);
    final votes = [
      for (var i = 0; i < 30; i++) await hide('m.reference', messages.first),
    ];
    expect(await counted(), 180);
    for (var i = 0; i < 40; i++) {
      await hide('m.replace', messages.last);
    }
    expect(await counted(), 180);
    Future<void> isListed(int unread) => until<List<Chat>>(
      alice.chatUpdates,
      () => alice.chats,
      (chats) => chats.any((c) => c.id == chat && c.unread == unread),
    );
    await isListed(150);
    for (var i = 0; i < 5; i++) {
      await bob.redact(chat, votes[i]);
      await bob.redact(chat, messages[i]);
    }
    // What was summed up before stays in the number of Synapse. Either way only
    // the 25 votes that are left are taken off it, so nothing is missing.
    final left = (await counted())! as int;
    expect(left, inInclusiveRange(170, 180));
    await isListed(left - 25);
  });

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
      await enter(alice.sdkClient!, id);
      await inside(alice.sdkClient!, id);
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
