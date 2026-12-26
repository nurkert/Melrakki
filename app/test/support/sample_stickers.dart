// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';
import 'package:flutter/painting.dart' show HSLColor;

import 'fake_account.dart';
import 'fake_attachments.dart';
import 'media_chat.dart';

/// Invented stickers, drawn here. Nobody has to be asked for them.
enum Figure { fox, cloud, cup }

/// A PNG with holes. [turn] moves a part of the figure, from -1 to 1.
Future<Uint8List> paintedSticker(
  Figure figure, {
  int width = 320,
  int height = 320,
  double turn = 0,
}) async {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)..scale(width / 100, height / 100);
  switch (figure) {
    case Figure.fox:
      _fox(canvas, turn);
    case Figure.cloud:
      _cloud(canvas, turn);
    case Figure.cup:
      _cup(canvas, turn);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Color _hsl(double hue, double saturation, double lightness) =>
    HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();

Paint _paint(Color color) => Paint()..color = color;

/// With a pale edge, as stickers have it.
void _drawn(Canvas canvas, Path path, Color color) => canvas
  ..drawPath(
    path,
    Paint()
      ..color = _hsl(0, 0.0, 1.0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeJoin = StrokeJoin.round,
  )
  ..drawPath(path, _paint(color));

void _fox(Canvas canvas, double turn) {
  final left = Path()
    ..moveTo(18, 50)
    ..lineTo(20 + 5 * turn, 10)
    ..lineTo(46, 32)
    ..close();
  final right = Path()
    ..moveTo(82, 50)
    ..lineTo(80 + 5 * turn, 10)
    ..lineTo(54, 32)
    ..close();
  final face = Path()
    ..moveTo(14, 46)
    ..quadraticBezierTo(50, 14, 86, 46)
    ..quadraticBezierTo(76, 78, 50, 90)
    ..quadraticBezierTo(24, 78, 14, 46)
    ..close();
  _drawn(canvas, left, _hsl(21, 0.74, 0.45));
  _drawn(canvas, right, _hsl(21, 0.74, 0.45));
  _drawn(canvas, face, _hsl(24, 0.8, 0.55));
  canvas
    ..drawPath(
      Path()
        ..moveTo(18, 54)
        ..quadraticBezierTo(38, 56, 50, 76)
        ..quadraticBezierTo(62, 56, 82, 54)
        ..quadraticBezierTo(74, 78, 50, 90)
        ..quadraticBezierTo(26, 78, 18, 54)
        ..close(),
      _paint(_hsl(31, 1.0, 0.95)),
    )
    ..drawCircle(Offset(36 + turn, 52), 4, _paint(_hsl(22, 0.41, 0.12)))
    ..drawCircle(Offset(64 + turn, 52), 4, _paint(_hsl(22, 0.41, 0.12)))
    ..drawOval(
      const Rect.fromLTWH(44, 74, 12, 8),
      _paint(_hsl(22, 0.41, 0.12)),
    );
}

void _cloud(Canvas canvas, double turn) {
  final cloud = Path()
    ..addOval(const Rect.fromLTWH(8, 34, 40, 36))
    ..addOval(const Rect.fromLTWH(26, 18, 46, 46))
    ..addOval(const Rect.fromLTWH(54, 34, 38, 36))
    ..addRect(const Rect.fromLTWH(28, 44, 46, 26));
  _drawn(canvas, cloud, _hsl(208, 0.62, 0.76));
  for (var i = 0; i < 3; i++) {
    canvas.drawOval(
      Rect.fromLTWH(26 + i * 20, 76 + 6 * turn * (i.isEven ? 1 : -1), 6, 12),
      _paint(_hsl(209, 0.5, 0.48)),
    );
  }
}

void _cup(Canvas canvas, double turn) {
  final cup = Path()
    ..moveTo(20, 40)
    ..lineTo(72, 40)
    ..lineTo(66, 88)
    ..lineTo(26, 88)
    ..close();
  canvas.drawArc(
    const Rect.fromLTWH(60, 46, 28, 26),
    -math.pi / 2,
    math.pi,
    false,
    Paint()
      ..color = _hsl(172, 0.51, 0.37)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6,
  );
  _drawn(canvas, cup, _hsl(172, 0.51, 0.37));
  for (final x in [34.0, 46.0, 58.0]) {
    canvas.drawPath(
      Path()
        ..moveTo(x, 34)
        ..quadraticBezierTo(x + 8 * turn, 24, x, 14),
      Paint()
        ..color = _hsl(219, 0.06, 0.57)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }
}

/// A PNG that moves, each frame for a tenth of a second.
Future<Uint8List> movingSticker(
  Figure figure, {
  int frames = 6,
  int side = 160,
}) async {
  final film = BytesBuilder();
  var number = 0;
  Uint8List numbers(List<int> values) {
    final data = ByteData(values.length * 4);
    for (final (i, value) in values.indexed) {
      data.setUint32(i * 4, value);
    }
    return data.buffer.asUint8List();
  }

  void add(String name, List<int> data) {
    final body = [...name.codeUnits, ...data];
    film
      ..add(numbers([data.length]))
      ..add(body)
      ..add(numbers([_crc(body)]));
  }

  for (var i = 0; i < frames; i++) {
    final still = await paintedSticker(
      figure,
      width: side,
      height: side,
      turn: math.sin(i / frames * 2 * math.pi),
    );
    final parts = _chunks(still);
    if (i == 0) {
      film.add(still.sublist(0, 8));
      add('IHDR', parts.firstWhere((p) => p.$1 == 'IHDR').$2);
      add('acTL', numbers([frames, 0]));
    }
    add('fcTL', [
      ...numbers([number++, side, side, 0, 0]),
      ...[0, 1, 0, 10, 1, 0],
    ]);
    for (final (name, data) in parts) {
      if (name != 'IDAT') continue;
      i == 0
          ? add('IDAT', data)
          : add('fdAT', [
              ...numbers([number++]),
              ...data,
            ]);
    }
  }
  add('IEND', const []);
  return film.takeBytes();
}

List<(String, Uint8List)> _chunks(Uint8List png) {
  final data = ByteData.sublistView(png);
  final found = <(String, Uint8List)>[];
  for (var at = 8; at < png.length;) {
    final length = data.getUint32(at);
    found.add((
      String.fromCharCodes(png, at + 4, at + 8),
      Uint8List.sublistView(png, at + 8, at + 8 + length),
    ));
    at += length + 12;
  }
  return found;
}

int _crc(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = crc.isOdd ? 0xEDB88320 ^ (crc >> 1) : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

/// A message with the sticker in [bytes], which comes when it is asked for.
MediaMessage stickered(
  Uint8List bytes, {
  String name = 'A waving fox',
  String type = 'image/png',
  String sender = mira,
  required DateTime time,
  int? width = 320,
  int? height = 320,
  bool hasSize = true,
  bool isGone = false,
  AttachmentKind kind = AttachmentKind.picture,
  bool cameUnencrypted = false,
  Delivery? delivery,
  Protection protection = Protection.confirmed,
  MessageReference? replyTo,
  List<Reaction> reactions = const [],
  Map<AttachmentPart, AttachmentStatus> states = const {},
}) => (
  message: message(
    '',
    sender: sender,
    time: time,
    delivery: delivery,
    protection: protection,
    replyTo: replyTo,
    reactions: reactions,
    content: StickerContent(
      name: name,
      picture: AttachmentContent(
        kind: AttachmentKind.picture,
        name: name,
        type: type,
        size: hasSize ? bytes.length : null,
        width: width,
        height: height,
        cameUnencrypted: cameUnencrypted,
      ),
    ),
  ),
  files: {
    if (!isGone) AttachmentPart.full: FakeFile(bytes, kind: kind, type: type),
  },
  states: states,
);
