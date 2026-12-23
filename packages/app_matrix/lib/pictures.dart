// SPDX-License-Identifier: AGPL-3.0-or-later

/// Prepares pictures with Flutter's own decoder. Apart from the account,
/// because it only runs inside an app.
library;

import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';

const _refused = AccountException.refused(RefusalReason.invalidInput);

/// Draws the picture in [file] again, at most [longest] pixels on a side. The
/// result has nothing of the file but what can be seen: no place, no device,
/// no smaller version of an earlier picture.
Future<Uint8List> redrawnPicture(Uint8List file, {int longest = 640}) async {
  ImmutableBuffer? buffer;
  ImageDescriptor? descriptor;
  Codec? codec;
  Image? image;
  try {
    if (file.length > 50 * 1000 * 1000) throw _refused;
    buffer = await ImmutableBuffer.fromUint8List(file);
    descriptor = await ImageDescriptor.encoded(buffer);
    final ImageDescriptor(:width, :height) = descriptor;
    // A small file can claim to be a huge picture.
    if (width * height > 100 * 1000 * 1000) throw _refused;
    final scale = longest / (width > height ? width : height);
    codec = await descriptor.instantiateCodec(
      targetWidth: scale < 1 ? (width * scale).ceil() : width,
      targetHeight: scale < 1 ? (height * scale).ceil() : height,
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } catch (_) {
    throw _refused;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
