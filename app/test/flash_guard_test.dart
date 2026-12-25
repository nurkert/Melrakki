// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/src/media/flash_guard.dart';
import 'package:flutter/painting.dart' show HSLColor;
import 'package:flutter_test/flutter_test.dart';

const _black = [0, 0, 0];
const _white = [255, 255, 255];

/// A frame whose first [fields] of 64 have the colour [a], the others [b].
FrameLook _look(List<int> a, {List<int> b = _black, int fields = 64}) =>
    lookOfPixels(
      Uint8List.fromList([
        for (var i = 0; i < 64; i++) ...[...i < fields ? a : b, 255],
      ]),
    );

/// When each of [looks] is shown, if each is to stand for [frame].
List<int> _times(
  Iterable<FrameLook> looks, {
  required int frame,
  int side = 8,
  ui.Size? shown,
}) {
  final guard = FlashGuard(side: side);
  var at = Duration.zero;
  final times = <int>[];
  for (final look in looks) {
    at += guard.waitFor(look, at: at, shown: shown);
    guard.show(look, at: at);
    times.add(at.inMilliseconds);
    at += Duration(milliseconds: frame);
  }
  return times;
}

/// What a film of [frames] looks like, each drawn by [paint] on 160 by 160.
Future<List<FrameLook>> _film(
  void Function(ui.Canvas canvas, int frame) paint, {
  int frames = 40,
  int scale = 3,
}) async {
  final looks = <FrameLook>[];
  for (var i = 0; i < frames; i++) {
    final recorder = ui.PictureRecorder();
    paint(ui.Canvas(recorder)..scale(scale.toDouble()), i);
    final picture = recorder.endRecording();
    final image = await picture.toImage(160 * scale, 160 * scale);
    looks.add(await lookOf(image, _hsl(0, 0, 1), side: 64));
    image.dispose();
    picture.dispose();
  }
  return looks;
}

ui.Color _hsl(double hue, double saturation, double lightness) =>
    HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();

/// The largest part of the film that changes more than six times within the same
/// second. Written apart from the guard, from the turning points of each field.
double _tooOften(List<FrameLook> looks, List<int> times) {
  List<int> turns(List<double> curve, double step) {
    final found = <int>[];
    var low = curve.first;
    var high = curve.first;
    var way = 0;
    for (final (i, value) in curve.indexed) {
      final isTurn = way >= 0 && high - value >= step
          ? -1
          : way <= 0 && value - low >= step
          ? 1
          : 0;
      if (isTurn != 0) {
        found.add(times[i]);
        way = isTurn;
        low = high = value;
      }
      if (value > high) high = value;
      if (value < low) low = value;
    }
    return found;
  }

  final fields = looks.first.light.length;
  final all = [
    for (var i = 0; i < fields; i++)
      [
        turns([for (final l in looks) l.light[i]], .1),
        turns([for (final l in looks) l.red[i]], .0625),
      ],
  ];
  var most = 0;
  for (final from in times) {
    bool isTooOften(List<int> turns) =>
        turns.where((t) => t >= from && t < from + 1000).length > 6;
    final here = all.where((kinds) => kinds.any(isTooOften)).length;
    if (here > most) most = here;
  }
  return most / fields;
}

/// The most changes within any second, where every frame is one.
int _most(List<int> times) => [
  for (final from in times.skip(1))
    times.skip(1).where((t) => t >= from && t < from + 1000).length,
].reduce((a, b) => a > b ? a : b);

void main() {
  List<FrameLook> strobe(
    List<int> a,
    List<int> b, {
    int fields = 64,
    int count = 60,
  }) => [
    for (var i = 0; i < count; i++) _look(i.isEven ? a : b, fields: fields),
  ];

  for (final (name, a, b) in [
    ('black and white', _black, _white),
    ('a little darker and brighter', [120, 120, 120], [150, 150, 150]),
    ('red and black', [255, 0, 0], _black),
    // Hardly another brightness.
    ('red and grey', [255, 0, 0], [127, 127, 127]),
  ]) {
    test('$name: three flashes a second at most', () {
      for (final frame in [10, 20, 40, 80, 100]) {
        final times = _times(strobe(a, b), frame: frame);
        expect(_most(times), lessThanOrEqualTo(6), reason: '$frame ms');
        expect(_most(times), greaterThan(4), reason: 'but no less');
      }
    });
  }

  test('a slow one keeps its time', () {
    final times = _times(strobe(_black, _white), frame: 200);
    expect(times, [for (var i = 0; i < 60; i++) i * 200]);
  });

  test('nor is held back what does not flash', () {
    final frames = {
      'small changes': strobe([200, 200, 200], [205, 205, 205]),
      'a small part': strobe(_black, _white, fields: 15),
      'between two bright ones': strobe(_white, [235, 235, 235]),
      'a slow rise': [
        for (var i = 0; i < 60; i++) _look([i * 4, i * 4, i * 4]),
      ],
    };
    for (final MapEntry(:key, :value) in frames.entries) {
      final times = _times(value, frame: 40);
      expect(times, [for (var i = 0; i < 60; i++) i * 40], reason: key);
    }
  });

  test('a quarter of it is enough', () {
    final quarter = [
      for (var i = 0; i < 60; i++)
        _look(i.isEven ? _black : _white, fields: 16),
    ];
    expect(_most(_times(quarter, frame: 40)), lessThanOrEqualTo(6));
  });

  test('stripes and squares that change places flash as well', () async {
    for (final width in [5.0, 8.0, 10.0, 20.0, 40.0]) {
      for (final (dark, bright) in [
        (_hsl(0, 0, 0), _hsl(0, 0, 1)),
        (_hsl(0, 0, .5), _hsl(0, 1, .5)),
      ]) {
        final looks = await _film((canvas, i) {
          for (var y = 0; y * width < 160; y++) {
            for (var x = 0; x * width < 160; x++) {
              canvas.drawRect(
                ui.Rect.fromLTWH(x * width, y * width, width, width),
                ui.Paint()..color = (x + y + i).isEven ? dark : bright,
              );
            }
          }
        }, frames: 24);
        final times = _times(looks, frame: 50, side: 64);
        expect(_tooOften(looks, times), lessThan(.25), reason: '$width');
        expect(times.last, greaterThan(2500), reason: '$width');
      }
    }
  });

  test('the fields are as fine as the size on the screen needs', () {
    double field(double size) => size / FlashGuard.sideFor(ui.Size(size, 90));
    for (final size in [64.0, 160.0, 200.0, 341.0]) {
      expect(field(size), lessThan(3.2), reason: '$size');
    }
    expect(field(1200), lessThan(10));
  });

  test('five parts that flash in turns count together', () {
    // Each is a fifth and has a time of its own, five times a second.
    final looks = [
      for (var i = 0; i < 100; i++)
        lookOfPixels(
          Uint8List.fromList([
            for (var y = 0; y < 10; y++)
              for (var x = 0; x < 10; x++) ...[
                for (var c = 0; c < 3; c++)
                  ((i + y ~/ 2) ~/ 5).isEven ? 0 : 255,
                255,
              ],
          ]),
        ),
    ];
    final times = _times(looks, frame: 20, side: 10);
    expect(_tooOften(looks, times), lessThan(.25));
    // Without the guard all of it would.
    final free = [for (var i = 0; i < 100; i++) i * 20];
    expect(_tooOften(looks, free), 1);
  });

  test('a corner of a large picture is enough', () {
    // A sixteenth of it, but as much as somebody sees at once.
    List<FrameLook> corner(int fields) => [
      for (var i = 0; i < 40; i++)
        lookOfPixels(
          Uint8List.fromList([
            for (var y = 0; y < 32; y++)
              for (var x = 0; x < 32; x++) ...[
                for (var c = 0; c < 3; c++)
                  i.isEven && x < fields && y >= 32 - fields ? 255 : 0,
                255,
              ],
          ]),
        ),
    ];
    int last(int fields, ui.Size? shown) =>
        _times(corner(fields), frame: 40, side: 32, shown: shown).last;
    const small = ui.Size(160, 160);
    const large = ui.Size(1200, 900);
    expect(last(8, null), 39 * 40);
    expect(last(8, small), 39 * 40);
    expect(last(8, large), greaterThan(5000));
    // 75 by 57 pixels: hardly anything, however large the rest is.
    expect(last(2, large), 39 * 40);
  });

  test('one that is held back goes on evenly', () {
    final times = _times(strobe(_black, _white), frame: 40);
    final steps = [
      for (var i = 10; i < times.length; i++) times[i] - times[i - 1],
    ];
    expect(steps.reduce((a, b) => a > b ? a : b), lessThan(250));
  });

  test('usual stickers keep their pace', () async {
    final black = ui.Paint()..color = _hsl(20, .9, .3);
    void figure(ui.Canvas canvas, ui.Offset at) => canvas
      ..drawCircle(at, 50, black)
      ..drawCircle(at, 40, ui.Paint()..color = _hsl(40, .9, .6))
      ..drawCircle(at + const ui.Offset(-15, -10), 6, black)
      ..drawCircle(at + const ui.Offset(15, -10), 6, black);
    final films = {
      'one that trembles': await _film(
        (canvas, i) => figure(canvas, ui.Offset(i.isEven ? 78 : 82, 80)),
      ),
      'one that hops': await _film(
        (canvas, i) => figure(canvas, ui.Offset(80, 60.0 + (i % 10) * 4)),
      ),
      'a wink': await _film((canvas, i) {
        figure(canvas, const ui.Offset(80, 80));
        if (i.isEven) canvas.drawCircle(const ui.Offset(65, 70), 9, black);
      }),
    };
    for (final MapEntry(:key, :value) in films.entries) {
      for (final frame in [50, 100]) {
        expect(_times(value, frame: frame, side: 64), [
          for (var i = 0; i < value.length; i++) i * frame,
        ], reason: '$key, $frame ms');
      }
    }
  });

  test('sees through the holes of a picture', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const ui.Rect.fromLTWH(0, 0, 100, 200),
      ui.Paint()..color = const HSLColor.fromAHSL(1, 0, 1, .5).toColor(),
    );
    final image = await recorder.endRecording().toImage(200, 200);
    final light = await lookOf(image, _hsl(0, 0, 1), side: 8);
    final dark = await lookOf(image, _hsl(0, 0, 0), side: 8);
    image.dispose();
    expect(light.red.first, closeTo(1, .1));
    expect(dark.red.first, closeTo(1, .1));
    expect(light.light.last, closeTo(1, .01));
    expect(dark.light.last, closeTo(0, .01));
  });
}
