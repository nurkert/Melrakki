// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/link_previews.dart';
import '../support/own_app.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// A link that this app sends makes nobody ask for a preview, also not where
/// the homeserver offers it and Element asks by default. Only Element's own
/// link is asked for, which shows that the counting works.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('Element asks for no preview of our links', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    await element.offerPreviews();
    await element.reload();
    final bytes = base64Decode(pictureWithPlace);
    final client = alice.sdkClient!;
    final carol = await RawUser.signUp('carol');

    for (final isEncrypted in [false, true]) {
      final where = isEncrypted ? 'locked' : 'open';
      // This app makes only encrypted chats, so the other one is Carol's.
      final RoomId id;
      if (isEncrypted) {
        id = RoomId(await alice.createChat(['@$dan:localhost']));
      } else {
        final open = await carol.createRoom(
          name: where,
          invite: [alice.identity!.userId, '@$dan:localhost'],
        );
        await enter(client, id = RoomId(open));
      }
      final room = client.getRoomById(id)!;
      final timeline = await alice.openTimeline('$id');
      await element.openChat('$id');
      // Nobody listens there, and the homeserver refuses to ask.
      String link(String name) => 'http://127.0.0.1:9/$where-$name';

      // None: ours, new, as an answer and after an edit.
      await timeline.send('ours ${link('ours')}');
      final ours = await element.shows(
        'our link',
        (message) => message.text.contains(link('ours')),
      );
      await timeline.send(
        'answer ${link('answer')}',
        target: SendTarget(replyTo: ours.id),
      );
      await element.shows(
        'our answer',
        (message) => message.text.contains(link('answer')),
      );
      await timeline.edit(ours.id, 'edited ${link('edited')}');
      await element.shows(
        'our edit',
        (message) => message.text.contains(link('edited')),
      );

      // With a picture, in the form that the bridges write.
      final given = 'https://example.org/$where';
      final event = await room.sendEvent(
        textWithPreview(
          'given $given',
          link: given,
          picture: await uploadedPicture(
            client,
            bytes,
            isEncrypted: isEncrypted,
          ),
        ),
      );
      await element.shows(
        'the text of a link with a preview',
        (message) => message.id == '$event' && message.text.contains(given),
      );
      final here = await timeline.shows(
        (state) => state.messages.any((m) => m.id == '$event'),
      );
      final content =
          here.messages.firstWhere((m) => m.id == '$event').content
              as TextContent;
      expect(content.preview!.title, 'An invented page');
      expect(content.preview!.picture, isNotNull);

      // Element's own link has no list of its own, and here is no card.
      await element.sendText('theirs ${link('theirs')}');
      final theirs = await timeline.shows(
        (state) => state.messages.any(
          (m) => switch (m.content) {
            TextContent(:final text) => text.contains(link('theirs')),
            _ => false,
          },
        ),
      );
      expect((theirs.messages.first.content as TextContent).preview, isNull);

      // Also what must not come has had its time.
      await Future<void>.delayed(const Duration(seconds: 4));
      for (final name in ['ours', 'answer', 'edited']) {
        expect(await element.calls('$where-$name'), 0, reason: '$where $name');
      }
      expect(
        await element.calls('$where-theirs'),
        isEncrypted ? 0 : greaterThan(0),
      );
    }
    await element.look('link-previews');
  });
}
