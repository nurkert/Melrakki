// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// A sticker that goes on from chat to chat over a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  bool isSticker(Message m) => m.content is StickerContent;

  Future<AttachmentFile> load(ChatTimeline timeline, Message message) async {
    final files = timeline.attachments;
    await files.load(message.id, AttachmentPart.full);
    return (await files
            .watch(message.id, AttachmentPart.full)
            .firstWhere((status) => status.file != null)
            .timeout(const Duration(seconds: 30)))
        .file!;
  }

  test('one is forwarded, encrypted anew, and nobody sees it', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final carol = await signedIn(await register('carol'));
    await carol.createIdentity();
    final first = await alice.createChat([bob.identity!.userId]);
    await enter(bob.sdkClient!, RoomId(first));
    final second = await bob.createChat([carol.identity!.userId]);
    await enter(carol.sdkClient!, RoomId(second));

    final atAlice = await alice.openTimeline(first);
    await atAlice.shows((s) => s.issues.isEmpty && s.rights.canSendStickers);
    final painted = base64Decode(pictureWithPlace);
    await atAlice.sendNew(
      NewSticker(
        name: 'An invented field',
        picture: NewAttachment(
          kind: AttachmentKind.picture,
          name: '',
          bytes: Stream.value(painted),
          size: painted.length,
          width: 900,
          height: 600,
          isCleaned: true,
        ),
      ),
    );

    final atBob = await bob.openTimeline(first);
    final got = (await atBob.shows((s) => s.messages.any(isSticker))).messages
        .firstWhere(isSticker);
    final file = await load(atBob, got);
    expect(await file.readAll(), painted);

    final onward = await bob.openTimeline(second);
    await onward.shows((s) => s.issues.isEmpty && s.rights.canSendStickers);
    await onward.sendNew(
      await preparedSticker(file, name: (got.content as StickerContent).name),
    );
    final atCarol = await carol.openTimeline(second);
    final there = (await atCarol.shows((s) => s.messages.any(isSticker)))
        .messages
        .firstWhere(isSticker);
    final StickerContent(:name, :picture) = there.content as StickerContent;
    expect(name, 'An invented field');
    expect((picture.width, picture.height), (512, 342));
    expect(there.senderId, bob.identity!.userId);
    final again = await (await load(atCarol, there)).readAll();
    expect(latin1.decode(again), isNot(contains(hiddenPlace)));

    // What the server has: no kind, no name, and a file of its own each time.
    final addresses = <Object?>{}, keys = <Object?>{};
    for (final (account, chat) in [(bob, first), (carol, second)]) {
      final client = account.sdkClient!;
      final page = await client.getRoomEvents(RoomId(chat), Direction.b);
      expect(page.chunk.where((e) => e.type == 'm.sticker'), isEmpty);
      expect(
        '${[for (final e in page.chunk) e.toJson()]}',
        allOf(isNot(contains('invented')), isNot(contains('mxc:'))),
      );
      final room = client.getRoomById(RoomId(chat))!;
      final id = (chat == first ? got : there).id;
      final event = (await room.getEventById(EventId(id)))!;
      final content = event.content;
      expect(content, isNot(contains('url')));
      final described = content['file']! as Map<String, Object?>;
      addresses.add(described['url']);
      keys.add((described['key']! as Map<String, Object?>)['k']);
      final stored = await client.getContent(
        (Uri.parse(described['url']! as String)).host,
        (Uri.parse(described['url']! as String)).pathSegments.single,
      );
      expect(stored.data.take(4), isNot(painted.take(4)));
      if (chat == second) expect('$content', isNot(contains(first)));
    }
    expect(addresses, hasLength(2));
    expect(keys, hasLength(2));
  });
}
