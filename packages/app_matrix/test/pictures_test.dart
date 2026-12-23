// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/matchers.dart';
import 'support/pictures.dart';

void main() {
  test('a picture is drawn again without what was hidden in it', () async {
    final file = base64Decode(pictureWithPlace);
    expect(latin1.decode(file), contains(hiddenPlace));
    final drawn = await redrawnPicture(file);
    expect(latin1.decode(drawn), isNot(contains(hiddenPlace)));
    final codec = await instantiateImageCodec(drawn);
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (640, 427));
    final pixels = (await image.toByteData())!;
    expect(pixels.getUint32(0), 0x208040FF);
    image.dispose();
    codec.dispose();
  });

  test('a small one keeps its size', () async {
    final drawn = await redrawnPicture(
      base64Decode(pictureWithPlace),
      longest: 1000,
    );
    final codec = await instantiateImageCodec(drawn);
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (900, 600));
    image.dispose();
    codec.dispose();
  });

  test('neither nonsense nor a picture that is too large', () async {
    for (final file in [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('no picture')),
      base64Decode(hugePicture),
    ]) {
      await expectLater(
        redrawnPicture(file),
        failsBecause(RefusalReason.invalidInput),
      );
    }
  });
}
