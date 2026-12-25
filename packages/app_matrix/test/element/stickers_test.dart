// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/pictures.dart';
import '../support/storage.dart';

/// Element shows a sticker that has nothing but its encrypted file. It sends
/// none itself without a service of others, so its form is sent by hand.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('Element shows our stickers, and we show and pass on those in its '
      'form', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final chat = await alice.createChat(['@$dan:localhost']);
    final timeline = await alice.openTimeline(chat);
    await element.openChat(chat);
    await timeline.shows((s) => s.issues.isEmpty && s.rights.canSendStickers);
    final painted = base64Decode(pictureWithPlace);

    // In the form of Element, with a preview of its own beside the file.
    final client = alice.sdkClient!;
    final room = client.getRoomById(RoomId(chat))!;
    Future<Map<String, Object?>> file() async {
      final file = await MatrixFile(bytes: painted, name: 'p').encrypt();
      return {
        'url': '${await client.uploadContent(file.data)}',
        'v': 'v2',
        'key': {
          'alg': 'A256CTR',
          'ext': true,
          'k': file.k,
          'key_ops': ['encrypt', 'decrypt'],
          'kty': 'oct',
        },
        'iv': file.iv,
        'hashes': {'sha256': file.sha256},
      };
    }

    final id = await room.sendEvent({
      'body': 'theirs',
      'file': await file(),
      'info': {
        'mimetype': 'image/png',
        'w': 900,
        'h': 600,
        'size': painted.length,
        'thumbnail_file': await file(),
        'thumbnail_info': {'mimetype': 'image/png', 'w': 900, 'h': 600},
      },
    }, type: 'm.sticker');
    final here = (await timeline.shows(
      (s) => s.messages.any((m) => m.id == '$id'),
    )).messages.firstWhere((m) => m.id == '$id');
    expect((here.content as StickerContent).name, 'theirs');
    final files = timeline.attachments;
    await files.load('$id', AttachmentPart.full);
    final status = await files
        .watch('$id', AttachmentPart.full)
        .firstWhere((s) => s.file != null || s.problem != null)
        .timeout(const Duration(seconds: 30));

    // And the same one from us, drawn again.
    await timeline.sendNew(await preparedSticker(status.file!, name: 'ours'));
    for (final (name, width, height) in [
      ('theirs', 900, 600),
      ('ours', 512, 341),
    ]) {
      final shown = await element.shows(
        name,
        (message) => message.pictures.any((p) => p['name'] == name),
      );
      expect(shown.pictures.single, {
        'name': name,
        'width': width,
        'height': height,
        'source': 'blob',
      });
    }
    await element.look('stickers');
  });
}
