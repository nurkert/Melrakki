// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:blurhash_dart/blurhash_dart.dart';
import 'package:image/image.dart';

/// Pixels of a picture as Flutter gives them: red, green, blue and alpha.
typedef Pixels = ({TransferableTypedData bytes, int width, int height});

typedef EncodedPicture = ({
  Uint8List bytes,
  String type,
  int width,
  int height,
  AttachmentPreview? preview,
  String blurhash,
});

/// The longest side of a small picture for the chat.
const _previewSide = 800;

/// All frames of an animation together, which are in memory at once.
const maxAnimationPixels = 60 * 1000 * 1000;

/// Runs in a helper isolate, as everything here.
EncodedPicture encodeStill(
  Pixels pixels, {
  required int quality,
  required bool isDrawn,
}) {
  final (:bytes, :width, :height) = pixels;
  final data = bytes.materialize().asUint8List();
  final image = Image.fromBytes(
    width: width,
    height: height,
    bytes: data.buffer,
    bytesOffset: data.offsetInBytes,
    numChannels: 4,
  );
  final isTransparent = _isTransparent(data);
  final asPng = isTransparent || isDrawn;
  return _withPreview(
    image,
    asPng ? encodePng(image) : encodeJpg(image, quality: quality),
    asPng ? 'image/png' : 'image/jpeg',
    isTransparent: isTransparent,
  );
}

/// Every frame, how long it stands and how often all are repeated, but nothing
/// else. Null if one cannot be read, or if all together have more than
/// [mostPixels].
EncodedPicture? encodeAnimation(
  TransferableTypedData bytes,
  String type, {
  int mostPixels = maxAnimationPixels,
}) {
  final data = bytes.materialize().asUint8List();
  final Decoder decoder = switch (type) {
    'image/gif' => GifDecoder()..maxPixels = mostPixels,
    'image/webp' => WebPDecoder()..maxPixels = mostPixels,
    _ => throw ArgumentError(),
  };
  final int frames;
  final Image? image;
  try {
    decoder.startDecode(data);
    frames = decoder.numFrames();
    image = decoder.decode(data);
  } on ImageException {
    return null;
  }
  // The library leaves out what it cannot read.
  if (image == null || image.numFrames != frames) return null;
  for (final frame in image.frames) {
    frame
      ..exif = ExifData()
      ..iccProfile = null
      ..textData = null;
    _clearUnseen(frame);
  }
  final first = Image.from(image, noAnimation: true).convert(numChannels: 4);
  return _withPreview(
    first,
    type == 'image/gif'
        ? encodeGif(image)
        : encodeWebP(image, exact: false, lossless: false, quality: 85),
    type,
    isTransparent: _isTransparent(first.toUint8List()),
  );
}

/// Takes away the colours of what is fully transparent, and those of a table
/// that no pixel has.
void _clearUnseen(Image frame) {
  final data = frame.toUint8List();
  if (frame.palette case final shared?) {
    final isUsed = List.filled(256, false);
    for (final index in data) {
      isUsed[index] = true;
    }
    final own = shared.clone(); // other frames can have the same one
    for (var i = 0; i < own.numColors; i++) {
      if (!isUsed[i] || own.getAlpha(i) == 0) own.setRgb(i, 0, 0, 0);
    }
    frame.data!.palette = own;
  } else if (frame.numChannels == 4) {
    for (var i = 0; i < data.length; i += 4) {
      if (data[i + 3] == 0) data.fillRange(i, i + 3, 0);
    }
  }
}

EncodedPicture _withPreview(
  Image image,
  Uint8List bytes,
  String type, {
  required bool isTransparent,
}) {
  final Image(:width, :height) = image;
  final small = _shrink(image, _previewSide);
  return (
    bytes: bytes,
    type: type,
    width: width,
    height: height,
    // A small one is its own preview.
    preview: identical(small, image) && bytes.length < 200 * 1000
        ? null
        : AttachmentPreview(
            isTransparent ? encodePng(small) : encodeJpg(small, quality: 75),
            width: small.width,
            height: small.height,
          ),
    blurhash: BlurHash.encode(_shrink(small, 32)).hash,
  );
}

Image _shrink(Image image, int longest) {
  final Image(:width, :height) = image;
  if (width <= longest && height <= longest) return image;
  int side(int length) {
    final short = length * longest / (width > height ? width : height);
    return short < 1 ? 1 : short.round();
  }

  return copyResize(
    image,
    width: side(width),
    height: side(height),
    interpolation: Interpolation.average,
  );
}

bool _isTransparent(Uint8List rgba) {
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] != 255) return true;
  }
  return false;
}
