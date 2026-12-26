// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:app/src/media/moving_picture.dart';
import 'package:app/src/media/picture_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class _File implements AttachmentFile {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Black and white in turns, until [breaksAt].
final class _Film implements ui.Codec {
  _Film({this.breaksAt});

  final int? breaksAt;
  int read = 0;
  bool isDisposed = false;

  @override
  int get frameCount => 100;

  @override
  int get repetitionCount => -1;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    if (read == breaksAt) throw StateError('broken');
    return _Frame(await _plain(read++ % 2));
  }

  @override
  void dispose() => isDisposed = true;
}

final class _Frame implements ui.FrameInfo {
  _Frame(this.image);

  @override
  final ui.Image image;

  @override
  Duration get duration => const Duration(milliseconds: 40);
}

Future<ui.Image> _plain(int light) {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    const ui.Rect.fromLTWH(0, 0, 64, 64),
    ui.Paint()..color = HSLColor.fromAHSL(1, 0, 0, light.toDouble()).toColor(),
  );
  return recorder.endRecording().toImage(64, 64);
}

void main() {
  /// Plays [film] for [time], and returns when it showed another frame.
  Future<List<int>> play(
    WidgetTester tester,
    _Film film, {
    required int time,
    VoidCallback? onRest,
  }) async {
    final still = (await tester.runAsync(() => _plain(0)))!;
    addTearDown(still.dispose);
    ui.Image? shown;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AppTheme(
          child: Center(
            child: SizedBox.square(
              dimension: 64,
              child: MovingPicture(
                store: PictureStore(
                  openCodec: (_, {required longest, maxPixels = 0}) async =>
                      film,
                ),
                file: _File(),
                still: still,
                pixels: 256,
                onRest: onRest,
                builder: (image) {
                  shown = image;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ),
    );
    final times = <int>[];
    var last = shown;
    for (var at = 0; at < time; at += 20) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 4)),
      );
      await tester.pump(const Duration(milliseconds: 20));
      if (shown != last) times.add(at);
      last = shown;
    }
    return times;
  }

  testWidgets('what flashes is slowed down on the screen', (tester) async {
    // The first frame looks like the still picture.
    final times = (await play(tester, _Film(), time: 5000)).skip(1);
    // What was just read is drawn one step of the clock later than what waited.
    const second = 1000 - 20;
    for (final from in times) {
      final within = times.where((t) => t >= from && t < from + second);
      expect(within.length, lessThanOrEqualTo(6), reason: '$times');
    }
    expect(times.length, greaterThan(12), reason: 'it still plays');
  });

  testWidgets('one that breaks off rests, and holds nothing', (tester) async {
    final film = _Film(breaksAt: 3);
    var rests = 0;
    await play(tester, film, time: 3000, onRest: () => rests++);
    expect(film.read, 3);
    expect(rests, 1);
    expect(film.isDisposed, isTrue);
  });

  test(
    'four have a place, and one that is asked for always gets one',
    () async {
      final places = MovingPlaces();
      final told = <int>[];
      final all = [for (var i = 0; i < 7; i++) () => told.add(i)];
      expect(
        [for (final one in all.take(6)) places.take(one)],
        [
          ...[true, true, true, true],
          ...[false, false],
        ],
      );
      expect(places.take(all[6], isAsked: true), isTrue);
      // Five play, so the first that leaves makes no room yet.
      places.leave(all[0]);
      await Future<void>.delayed(Duration.zero);
      expect(told, isEmpty);
      places.leave(all[1]);
      await Future<void>.delayed(Duration.zero);
      expect(told, [4]);
    },
  );
}
