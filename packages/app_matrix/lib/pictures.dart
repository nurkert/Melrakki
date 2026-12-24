// SPDX-License-Identifier: AGPL-3.0-or-later

/// Prepares and opens pictures with Flutter's own decoder. Apart from the
/// account, because it only runs inside an app.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';

import 'src/media_types.dart';
import 'src/picture_encoder.dart';

const _refused = AccountException.refused(RefusalReason.invalidInput);
const _maxBytes = 50 * 1000 * 1000;

/// A small file can claim to be a huge picture.
const _maxPixels = 100 * 1000 * 1000;

/// Four bytes for each are in memory while one is prepared.
const _maxDrawnPixels = 50 * 1000 * 1000;

/// How much of a picture is sent.
enum PictureSize {
  small(1280, 75),
  normal(2560, 85),

  /// All of its pixels, but drawn again as well: not the same file.
  original(1 << 20, 95);

  const PictureSize(this._longest, this._quality);

  final int _longest;
  final int _quality;
}

/// Draws the picture in [file] again, at most [longest] pixels on a side. The
/// result has nothing of the file but what can be seen: no place, no device,
/// no smaller version of an earlier picture.
Future<Uint8List> redrawnPicture(Uint8List file, {int longest = 640}) async {
  Codec? codec;
  Image? image;
  try {
    codec = await _open(file, longest);
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } catch (_) {
    throw _refused;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

/// Makes a picture ready to be sent: drawn again as in [redrawnPicture], with a
/// preview. Animated GIF and WebP pictures keep all frames, and their size
/// whatever [size] says.
///
/// Fails, and never lets anything through that was not cleaned, with
/// - [RefusalReason.invalidInput] if [file] is not a picture,
/// - [RefusalReason.tooLong] if it has too many bytes or pixels,
/// - [RefusalReason.notSupported] if this system or this version cannot read
///   it, such as HEIC on Linux. It can still be sent as a file, unchanged.
Future<NewAttachment> preparedPicture(
  Uint8List file, {
  required String name,
  String caption = '',
  PictureSize size = PictureSize.normal,
}) async {
  final (:kind, :type) = typeOf(file, AttachmentKind.picture);
  if (kind != AttachmentKind.picture) throw _refused;
  final result = await _encode(file, type!, size);
  return NewAttachment(
    kind: AttachmentKind.picture,
    name: _withExtension(cleanFileName(name), result.type),
    bytes: Stream.value(result.bytes),
    caption: caption,
    width: result.width,
    height: result.height,
    blurhash: result.blurhash,
    preview: result.preview,
    isCleaned: true,
  );
}

Future<EncodedPicture> _encode(
  Uint8List file,
  String type,
  PictureSize size,
) async {
  Codec? codec;
  Image? image;
  try {
    codec = await _open(file, size._longest, _maxDrawnPixels);
    if (codec.frameCount > 1) {
      final sent = TransferableTypedData.fromList([file]);
      final encoded = await Isolate.run(() => encodeAnimation(sent, type));
      return encoded ?? (throw const FormatException());
    }
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(
      format: ImageByteFormat.rawStraightRgba,
    );
    final pixels = (
      bytes: TransferableTypedData.fromList([data!]),
      width: image.width,
      height: image.height,
    );
    final quality = size._quality;
    // Drawings and pictures of a screen, which JPEG blurs.
    final isDrawn = type == 'image/png' && size != PictureSize.small;
    return await Isolate.run(
      () => encodeStill(pixels, quality: quality, isDrawn: isDrawn),
    );
  } on AccountException {
    rethrow;
  } catch (_) {
    throw const AccountException.refused(RefusalReason.notSupported);
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

String _withExtension(String name, String type) {
  final extensions = switch (type) {
    'image/jpeg' => const ['.jpg', '.jpeg'],
    'image/png' => const ['.png'],
    'image/gif' => const ['.gif'],
    _ => const ['.webp'],
  };
  if (extensions.any(name.toLowerCase().endsWith)) return name;
  final dot = name.lastIndexOf('.');
  final start = dot > 0 ? name.substring(0, dot) : name;
  return '${start.isEmpty ? 'picture' : start}${extensions.first}';
}

/// Opens a picture that was received, at most [longest] pixels on a side. The
/// caller has to dispose the result. Fails if [file] is not a picture, or one
/// that is too large to be drawn.
Future<Codec> openPicture(AttachmentFile file, {required int longest}) async {
  if (file.kind != AttachmentKind.picture || file.size > _maxBytes) {
    throw _refused;
  }
  final bytes = await file.readAll();
  try {
    return await _open(bytes, longest);
  } catch (_) {
    throw _refused;
  }
}

/// The colours of [AttachmentContent.blurhash] as a small square, to be
/// stretched over the place of the picture. The caller has to dispose it.
Future<Image> blurhashPicture(String blurhash) {
  const side = 32;
  final result = Completer<Image>();
  decodeImageFromPixels(
    decodeBlurhash(blurhash, side),
    side,
    side,
    PixelFormat.rgba8888,
    result.complete,
  );
  return result.future;
}

/// Looks at the size before anything is decoded.
Future<Codec> _open(
  Uint8List file,
  int longest, [
  int maxDrawn = _maxPixels,
]) async {
  const tooLarge = AccountException.refused(RefusalReason.tooLong);
  if (file.length > _maxBytes) throw tooLarge;
  ImmutableBuffer? buffer;
  ImageDescriptor? descriptor;
  try {
    buffer = await ImmutableBuffer.fromUint8List(file);
    descriptor = await ImageDescriptor.encoded(buffer);
    final ImageDescriptor(:width, :height) = descriptor;
    if (width * height > _maxPixels) throw tooLarge;
    final scale = min(
      longest / max(width, height),
      sqrt(maxDrawn / (width * height)),
    );
    return await descriptor.instantiateCodec(
      targetWidth: scale < 1 ? (width * scale).ceil() : width,
      targetHeight: scale < 1 ? (height * scale).ceil() : height,
    );
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}
