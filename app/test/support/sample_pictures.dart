// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';

/// Invented landscapes, painted here. Nobody has to be asked for them.
enum Scene { lake, dunes, forest, evening, snow }

Future<Uint8List> paintedPng(Scene scene, int width, int height) async {
  final recorder = PictureRecorder();
  _paint(Canvas(recorder), Size(width.toDouble(), height.toDouble()), scene);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// A picture as it is sent, with its preview and its colours.
typedef Sample = ({
  int width,
  int height,
  String? blurhash,
  Uint8List full,
  Uint8List? preview,
});

final _made = <(Scene, int, int), Sample>{};

/// Only with real time, see `WidgetTester.runAsync`.
Future<Sample> sample(Scene scene, int width, int height) async {
  final known = _made[(scene, width, height)];
  if (known != null) return known;
  final ready = await preparedPicture(
    await paintedPng(scene, width, height),
    name: 'sample.png',
  );
  final full = BytesBuilder();
  await ready.bytes.forEach(full.add);
  return _made[(scene, width, height)] = (
    width: ready.width!,
    height: ready.height!,
    blurhash: ready.blurhash,
    full: full.takeBytes(),
    preview: ready.preview?.bytes,
  );
}

/// How a message with [picture] describes it.
AttachmentContent described(
  Sample picture, {
  String name = 'picture.jpg',
  String caption = '',
  AttachmentKind kind = AttachmentKind.picture,
  Duration? duration,
  bool cameUnencrypted = false,
  int? size,
  bool? hasPreview,
}) => AttachmentContent(
  kind: kind,
  name: name,
  caption: caption,
  type: kind == AttachmentKind.picture ? 'image/jpeg' : 'video/mp4',
  size: size ?? picture.full.length,
  width: picture.width,
  height: picture.height,
  duration: duration,
  blurhash: picture.blurhash,
  hasPreview: hasPreview ?? picture.preview != null,
  cameUnencrypted: cameUnencrypted,
);

/// Two frames, black and white, each for 0.1 seconds.
Uint8List movingGif({int side = 16}) {
  final bytes = BytesBuilder()
    ..add('GIF89a'.codeUnits)
    ..add([side, 0, side, 0, 0x80, 0, 0])
    ..add([0x2F, 0x5D, 0x62, 0xF4, 0xC9, 0x8B]);
  for (final colour in [0, 1]) {
    bytes
      ..add([0x21, 0xF9, 4, 0, 10, 0, 0, 0])
      ..add([0x2C, 0, 0, 0, 0, side, 0, side, 0, 0, 2]);
    // Codes of three bits, begun anew after every second pixel so that they
    // never grow: clear, pixel, pixel.
    final codes = [
      for (var i = 0; i < side * side; i++) ...[if (i.isEven) 4, colour],
      5,
    ];
    final data = <int>[];
    var held = 0;
    var bits = 0;
    for (final code in codes) {
      held |= code << bits;
      bits += 3;
      while (bits >= 8) {
        data.add(held & 0xFF);
        held >>= 8;
        bits -= 8;
      }
    }
    if (bits > 0) data.add(held);
    for (var at = 0; at < data.length; at += 255) {
      final part = data.sublist(at, math.min(at + 255, data.length));
      bytes
        ..addByte(part.length)
        ..add(part);
    }
    bytes.addByte(0);
  }
  bytes.addByte(0x3B);
  return bytes.takeBytes();
}

void _paint(Canvas canvas, Size size, Scene scene) {
  final (sky, sun, hills) = switch (scene) {
    Scene.lake => (
      const [Color(0xFF9CC9E3), Color(0xFFE9F3F2)],
      const Color(0xFFFFF6DA),
      const [Color(0xFF7FA3AE), Color(0xFF4F7F86), Color(0xFF2C5A63)],
    ),
    Scene.dunes => (
      const [Color(0xFFF6D9A8), Color(0xFFFBEBD0)],
      const Color(0xFFFFFBEF),
      const [Color(0xFFE3B47A), Color(0xFFCF9457), Color(0xFFA96B3C)],
    ),
    Scene.forest => (
      const [Color(0xFFCFE2D4), Color(0xFFF3F6E9)],
      const Color(0xFFFFFFF2),
      const [Color(0xFF86A98C), Color(0xFF4F7C5C), Color(0xFF274B39)],
    ),
    Scene.evening => (
      const [Color(0xFF43406E), Color(0xFFF1A27A)],
      const Color(0xFFFFE1B0),
      const [Color(0xFF7A5676), Color(0xFF4B3A5E), Color(0xFF251F3C)],
    ),
    Scene.snow => (
      const [Color(0xFFBBD2EA), Color(0xFFF4F8FC)],
      const Color(0xFFFFFFFF),
      const [Color(0xFFDCE7F1), Color(0xFFB9CBDD), Color(0xFF8AA3BD)],
    ),
  };
  final all = Offset.zero & size;
  canvas
    ..drawRect(
      all,
      Paint()
        ..shader = Gradient.linear(
          all.topCenter,
          Offset(size.width / 2, size.height * 0.7),
          sky,
        ),
    )
    ..drawCircle(
      Offset(size.width * 0.68, size.height * 0.3),
      size.shortestSide * 0.09,
      Paint()..color = sun,
    );
  for (final (i, color) in hills.indexed) {
    final base = size.height * (0.5 + i * 0.16);
    final path = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width; x += size.width / 60) {
      final wave =
          math.sin(x / size.width * (3 + i * 2) + scene.index * 1.3 + i * 2) *
              size.height *
              0.07 +
          math.sin(x / size.width * 11 + i) * size.height * 0.015;
      path.lineTo(x, base + wave);
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }
}
