// SPDX-License-Identifier: AGPL-3.0-or-later

/// Prepares and opens pictures with Flutter's own decoder. Apart from the
/// account, because it only runs inside an app.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'src/blurhash.dart';
import 'src/media_types.dart';
import 'src/picture_encoder.dart';

const _refused = AccountException.refused(RefusalReason.invalidInput);
const _maxBytes = 50 * 1000 * 1000;

/// A file with more bytes is never prepared, see [preparedPicture].
const largestPicture = _maxBytes;

/// A small file can claim to be a huge picture.
const _maxPixels = 100 * 1000 * 1000;

/// For pictures that others sent. Each pixel takes four bytes, for a JPEG only
/// after it was made smaller.
const _maxReceivedJpeg = 50 * 1000 * 1000;
const _maxReceived = 25 * 1000 * 1000;

/// Flutter keeps a whole frame of an animation, and never makes it smaller.
const _maxReceivedFrame = 4 * 1000 * 1000;

/// All frames together of an animation that others sent and the user forwards:
/// 76 of 512 by 512. No other picture opens meanwhile, and nobody knows how
/// long a stranger's file takes.
const _maxReceivedAnimation = 20 * 1000 * 1000;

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

  /// Whether a still picture with so many pixels on its longer side gets
  /// smaller.
  bool isSmallerThan(int longest) => _longest < longest;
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
  final result = await _encode(
    file,
    type!,
    longest: size._longest,
    quality: size._quality,
    // Drawings and pictures of a screen, which JPEG blurs.
    isDrawn: type == 'image/png' && size != PictureSize.small,
  );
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
    size: result.bytes.length,
  );
}

/// The longest side of a sticker that is sent.
const _stickerSide = 512;

/// A received sticker, ready to be sent by the user: drawn again as in
/// [preparedPicture], with the limits for what others sent. A still one gets at
/// most 512 pixels wide and high. So neither a mark that its first sender hid in
/// the file goes on, nor the maker that some apps note there.
///
/// Fails as [preparedPicture] does, also for a PNG that moves.
Future<NewSticker> preparedSticker(
  AttachmentFile file, {
  required String name,
}) async {
  if (file.kind != AttachmentKind.picture) throw _refused;
  if (file.size > _maxBytes) {
    throw const AccountException.refused(RefusalReason.tooLong);
  }
  return _inTurn(() async {
    final bytes = await file.readAll();
    final (:kind, :type) = typeOf(bytes, AttachmentKind.picture);
    if (kind != AttachmentKind.picture) throw _refused;
    final result = await _encode(
      bytes,
      type!,
      longest: _stickerSide,
      quality: PictureSize.normal._quality,
      isDrawn: true,
      maxPixels: _maxReceived,
      maxFrame: _maxReceivedFrame,
      maxAnimation: _maxReceivedAnimation,
    );
    return NewSticker(
      name: name,
      picture: NewAttachment(
        kind: AttachmentKind.picture,
        name: '',
        bytes: Stream.value(result.bytes),
        width: result.width,
        height: result.height,
        isCleaned: true,
        size: result.bytes.length,
      ),
    );
  });
}

/// The small picture of a video for the chat, from one that whoever plays it
/// has drawn. [picture] stays with the caller.
Future<({AttachmentPreview preview, String blurhash})> previewOf(
  Image picture,
) async {
  final data = await picture.toByteData(
    format: ImageByteFormat.rawStraightRgba,
  );
  final pixels = (
    bytes: TransferableTypedData.fromList([data!]),
    width: picture.width,
    height: picture.height,
  );
  final result = await Isolate.run(
    () => encodeStill(pixels, quality: 75, isDrawn: false),
  );
  return (
    preview:
        result.preview ??
        AttachmentPreview(
          result.bytes,
          width: result.width,
          height: result.height,
        ),
    blurhash: result.blurhash,
  );
}

Future<EncodedPicture> _encode(
  Uint8List file,
  String type, {
  required int longest,
  required int quality,
  required bool isDrawn,
  int maxPixels = _maxPixels,
  int maxFrame = _maxPixels,
  int maxAnimation = maxAnimationPixels,
}) async {
  Codec? codec;
  Image? image;
  var claimed = 0;
  try {
    codec = await _open(
      file,
      longest,
      maxPixels: maxPixels,
      maxDrawn: _maxDrawnPixels,
      onSize: (width, height) => claimed = width * height,
    );
    if (codec.frameCount > 1) {
      if (claimed > maxFrame) {
        throw const AccountException.refused(RefusalReason.tooLong);
      }
      final sent = TransferableTypedData.fromList([file]);
      final encoded = await Isolate.run(
        () => encodeAnimation(sent, type, mostPixels: maxAnimation),
      );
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

/// Opens a picture that was received, at most [longest] pixels on a side, as is
/// every frame of an animation. The caller has to dispose the result.
/// Fails if [file] is not a picture, or one that is too large to be drawn.
///
/// Whatever is on the screen, only one picture is opened or decoded at a time.
/// A still one has at most [maxPixels], which is four bytes of memory each.
Future<Codec> openPicture(
  AttachmentFile file, {
  required int longest,
  int maxPixels = _maxReceivedJpeg,
}) async {
  if (file.kind != AttachmentKind.picture || file.size > _maxBytes) {
    throw _refused;
  }
  return _inTurn(() async {
    final bytes = await file.readAll();
    final (:type, kind: _) = typeOf(bytes, AttachmentKind.picture);
    final mostClaimed = type == 'image/jpeg' ? _maxReceivedJpeg : _maxReceived;
    var pixels = 0;
    try {
      final codec = await _open(
        bytes,
        longest,
        maxPixels: mostClaimed,
        maxDrawn: maxPixels,
        onSize: (width, height) => pixels = width * height,
      );
      if (codec.frameCount > 1 && pixels > _maxReceivedFrame) {
        codec.dispose();
        throw _refused;
      }
      return _CodecInTurn(codec, longest);
    } catch (_) {
      throw _refused;
    }
  });
}

/// A small version of a picture that the user has chosen, at most [longest]
/// pixels on a side, and whether it moves. It has the limits of
/// [preparedPicture] and not those for strangers, so whatever can be sent
/// clean can be shown before. The caller has to dispose it.
Future<({Image image, bool isMoving})> ownPicture(
  AttachmentFile file, {
  required int longest,
}) async {
  if (file.kind != AttachmentKind.picture || file.size > _maxBytes) {
    throw _refused;
  }
  return _inTurn(() async {
    Codec? codec;
    try {
      codec = await _open(await file.readAll(), longest);
      final isMoving = codec.frameCount > 1;
      final image = (await codec.getNextFrame()).image;
      final largest = max(image.width, image.height);
      if (largest <= longest) return (image: image, isMoving: isMoving);
      // Frames of an animation are never made smaller by the decoder.
      try {
        return (
          image: await _smaller(image, longest / largest),
          isMoving: isMoving,
        );
      } finally {
        image.dispose();
      }
    } catch (_) {
      throw _refused;
    } finally {
      codec?.dispose();
    }
  });
}

Future<Image> _smaller(Image image, double scale) async {
  final width = max(1, (image.width * scale).floor());
  final height = max(1, (image.height * scale).floor());
  final recorder = PictureRecorder();
  Canvas(recorder).drawImageRect(
    image,
    Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
    Offset.zero & Size(width.toDouble(), height.toDouble()),
    Paint()..filterQuality = FilterQuality.medium,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

bool _isBusy = false;
final _waiting = Queue<Completer<void>>();

/// Whether a picture is being opened or decoded.
@visibleForTesting
bool get isOpeningPicture => _isBusy;

Future<T> _inTurn<T>(Future<T> Function() work) async {
  if (_isBusy) {
    final turn = Completer<void>();
    _waiting.add(turn);
    await turn.future;
  }
  _isBusy = true;
  try {
    return await work();
  } finally {
    // Still busy for everybody else until the next one has begun.
    _waiting.isEmpty ? _isBusy = false : _waiting.removeFirst().complete();
  }
}

final class _SmallFrame implements FrameInfo {
  _SmallFrame(this.image, this.duration);

  @override
  final Image image;
  @override
  final Duration duration;
}

/// Flutter decodes a picture only when its frame is asked for, and those of an
/// animation always in their full size.
final class _CodecInTurn implements Codec {
  _CodecInTurn(this._codec, this._longest);

  final Codec _codec;
  final int _longest;
  var _isDisposed = false;
  var _isReading = false;

  @override
  int get frameCount => _codec.frameCount;

  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<FrameInfo> getNextFrame() => _inTurn(() async {
    if (_isDisposed) throw StateError('Disposed');
    _isReading = true;
    try {
      final frame = await _codec.getNextFrame();
      final FrameInfo(:image, :duration) = frame;
      final largest = max(image.width, image.height);
      if (largest <= _longest) return frame;
      try {
        return _SmallFrame(await _smaller(image, _longest / largest), duration);
      } finally {
        image.dispose();
      }
    } finally {
      _isReading = false;
      if (_isDisposed) _codec.dispose();
    }
  });

  /// A frame that is being decoded would never come after this, and nobody else
  /// would get their turn. So it is awaited.
  @override
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    if (!_isReading) _codec.dispose();
  }
}

/// The colours of [AttachmentContent.blurhash] as a small square, to be
/// stretched over the place of the picture. The caller has to dispose it. Fails
/// if it is none.
Future<Image> blurhashPicture(String blurhash) async {
  const side = 32;
  if (!isBlurhash(blurhash)) throw _refused;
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
  int longest, {
  int maxPixels = _maxPixels,
  int maxDrawn = _maxPixels,
  void Function(int width, int height)? onSize,
}) async {
  const tooLarge = AccountException.refused(RefusalReason.tooLong);
  if (file.length > _maxBytes) throw tooLarge;
  return instantiateImageCodecWithSize(
    await ImmutableBuffer.fromUint8List(file),
    getTargetSize: (width, height) {
      if (width * height > maxPixels) throw tooLarge;
      onSize?.call(width, height);
      final scale = min(
        longest / max(width, height),
        sqrt(maxDrawn / (width * height)),
      );
      return scale < 1
          ? TargetImageSize(
              width: (width * scale).ceil(),
              height: (height * scale).ceil(),
            )
          : const TargetImageSize();
    },
  );
}
