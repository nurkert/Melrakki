// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter/painting.dart' show HSLColor;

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

Color _hsl(double hue, double saturation, double lightness) =>
    HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();

void _paint(Canvas canvas, Size size, Scene scene) {
  final (sky, sun, hills) = switch (scene) {
    Scene.lake => (
      [_hsl(202, 0.56, 0.75), _hsl(174, 0.29, 0.93)],
      _hsl(45, 1.0, 0.93),
      [_hsl(194, 0.22, 0.59), _hsl(188, 0.26, 0.42), _hsl(190, 0.38, 0.28)],
    ),
    Scene.dunes => (
      [_hsl(38, 0.81, 0.81), _hsl(38, 0.84, 0.9)],
      _hsl(45, 1.0, 0.97),
      [_hsl(33, 0.65, 0.68), _hsl(31, 0.56, 0.58), _hsl(26, 0.48, 0.45)],
    ),
    Scene.forest => (
      [_hsl(136, 0.25, 0.85), _hsl(74, 0.42, 0.94)],
      _hsl(60, 1.0, 0.97),
      [_hsl(130, 0.17, 0.59), _hsl(137, 0.22, 0.4), _hsl(150, 0.32, 0.22)],
    ),
    Scene.evening => (
      [_hsl(244, 0.26, 0.34), _hsl(20, 0.81, 0.71)],
      _hsl(37, 1.0, 0.85),
      [_hsl(307, 0.17, 0.41), _hsl(268, 0.24, 0.3), _hsl(252, 0.32, 0.18)],
    ),
    Scene.snow => (
      [_hsl(211, 0.53, 0.83), _hsl(210, 0.57, 0.97)],
      _hsl(0, 0.0, 1.0),
      [_hsl(209, 0.43, 0.9), _hsl(210, 0.35, 0.8), _hsl(211, 0.28, 0.64)],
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
    for (var x = 0.0; x <= size.width * 1.02; x += size.width / 60) {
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
