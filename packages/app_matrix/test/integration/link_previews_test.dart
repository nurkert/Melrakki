// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/link_preview_event.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/link_previews.dart';
import '../support/own_app.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// Previews of links between two of our own apps over a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('a preview arrives with its picture, and a link without one says '
      'so', () async {
    const link = 'https://example.org/garden';
    final bytes = base64Decode(pictureWithPlace);
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await alice.createChat([bob.identity!.userId]);
    await enter(bob.sdkClient!, RoomId(chat));
    final atAlice = await alice.openTimeline(chat);
    final atBob = await bob.openTimeline(chat);
    await atAlice.shows((state) => state.issues.isEmpty);
    final room = alice.sdkClient!.getRoomById(RoomId(chat))!;

    // Whoever never wrote there is no contact, and loads nothing unasked.
    await atBob.send('Hello');
    await atAlice.shows((state) => state.messages.isNotEmpty);

    final locked = await uploadedPicture(
      alice.sdkClient!,
      bytes,
      isEncrypted: true,
    );
    await room.sendEvent(
      textWithPreview('See $link', link: link, picture: locked),
    );
    LinkPreview? previewIn(TimelineState state) =>
        switch (state.messages.firstOrNull?.content) {
          TextContent(:final preview) => preview,
          _ => null,
        };
    final preview = previewIn(
      await atBob.shows((state) => previewIn(state) != null),
    )!;
    expect(
      (preview.site, preview.title, preview.description),
      ('example.org', 'An invented page', 'All year'),
    );
    final files = atBob.attachments;
    const part = AttachmentPart.linkPicture;
    await files.loadUnasked(preview.source, part);
    final file = (await files.watch(preview.source, part).first).file;
    expect(await file!.readAll(), bytes);

    // The same with a picture that everybody could read is a card without.
    await room.sendEvent(
      textWithPreview(
        'Again $link',
        link: link,
        picture: await uploadedPicture(
          alice.sdkClient!,
          bytes,
          isEncrypted: false,
        ),
      ),
    );
    final open = previewIn(
      await atBob.shows(
        (state) => switch (state.messages.firstOrNull?.content) {
          TextContent(:final text) => text == 'Again $link',
          _ => false,
        },
      ),
    )!;
    expect((open.title, open.picture), ('An invented page', null));

    // What this app sends itself.
    await atAlice.send('And $link/2');
    await atBob.shows(
      (state) => switch (state.messages.firstOrNull?.content) {
        TextContent(:final text) => text == 'And $link/2',
        _ => false,
      },
    );
    final last = bob.sdkClient!.getRoomById(RoomId(chat))!.lastEvent!;
    expect(last.body, 'And $link/2');
    for (final name in previewNames) {
      expect(last.content[name], isEmpty);
      expect(last.content[name], isA<List<Object?>>());
    }
    final page = await alice.sdkClient!.getRoomEvents(
      RoomId(chat),
      Direction.b,
    );
    // The server sees no word of it.
    final seen = '${[for (final event in page.chunk) event.toJson()]}';
    for (final word in ['example.org', 'invented', ...previewNames]) {
      expect(seen, isNot(contains(word)));
    }
  });
}
