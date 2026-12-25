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
List<int> _times(Iterable<FrameLook> looks, {required int frame}) {
  final guard = FlashGuard();
  var at = Duration.zero;
  final times = <int>[];
  for (final look in looks) {
    at += guard.waitFor(look, at: at);
    guard.show(look, at: at);
    times.add(at.inMilliseconds);
    at += Duration(milliseconds: frame);
  }
  return times;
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

  test('sees through the holes of a picture', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const ui.Rect.fromLTWH(0, 0, 100, 200),
      ui.Paint()..color = const HSLColor.fromAHSL(1, 0, 1, .5).toColor(),
    );
    final image = await recorder.endRecording().toImage(200, 200);
    final light = await lookOf(
      image,
      const HSLColor.fromAHSL(1, 0, 0, 1).toColor(),
    );
    final dark = await lookOf(
      image,
      const HSLColor.fromAHSL(1, 0, 0, 0).toColor(),
    );
    image.dispose();
    expect(light.red.first, closeTo(1, .1));
    expect(dark.red.first, closeTo(1, .1));
    expect(light.light.last, closeTo(1, .01));
    expect(dark.light.last, closeTo(0, .01));
  });
}
