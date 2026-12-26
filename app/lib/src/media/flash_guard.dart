// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// How bright a frame is in each of many small fields, and how much of it is a
/// deep red. Both from 0 to 1, line by line, with as many fields in a line as
/// there are lines.
typedef FrameLook = ({Float32List light, Float32List red});

/// What [image] looks like on [ground], which shows through its holes, in
/// [side] by [side] fields.
Future<FrameLook> lookOf(
  ui.Image image,
  ui.Color ground, {
  required int side,
}) async {
  final recorder = ui.PictureRecorder();
  final small = ui.Rect.fromLTWH(0, 0, side.toDouble(), side.toDouble());
  ui.Canvas(recorder)
    ..drawRect(small, ui.Paint()..color = ground.withValues(alpha: 1))
    ..drawImageRect(
      image,
      ui.Offset.zero & ui.Size(image.width.toDouble(), image.height.toDouble()),
      small,
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  final picture = recorder.endRecording();
  final drawn = await picture.toImage(side, side);
  picture.dispose();
  try {
    return lookOfPixels((await drawn.toByteData())!.buffer.asUint8List());
  } finally {
    drawn.dispose();
  }
}

/// [pixels] has red, green, blue and alpha of each field.
FrameLook lookOfPixels(Uint8List pixels) {
  final fields = pixels.length ~/ 4;
  final light = Float32List(fields);
  final red = Float32List(fields);
  for (var i = 0; i < fields; i++) {
    final r = _linear[pixels[i * 4]];
    final g = _linear[pixels[i * 4 + 1]];
    final b = _linear[pixels[i * 4 + 2]];
    light[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (r > 0 && r / (r + g + b) >= 0.8) red[i] = math.max(0, r - g - b);
  }
  return (light: light, red: red);
}

final _linear = [
  for (var i = 0; i < 256; i++)
    i / 255 <= 0.04045
        ? i / 255 / 12.92
        : math.pow((i / 255 + 0.055) / 1.055, 2.4).toDouble(),
];

/// Holds back the frames of an animation that would flash more than three times
/// within a second, because that can cause a seizure.
///
/// A flash is a change of the brightness and back, or of a deep red, as in
/// WCAG 2.3.1. It counts from a quarter of what somebody sees sharply at once:
/// 341 by 256 pixels, or the whole picture if it is smaller. What flashes in
/// turns, here and there, counts together. Stripes that are finer than a field
/// are even for the eye as well.
final class FlashGuard {
  /// In [side] by [side] fields, see [sideFor].
  FlashGuard({required this.side})
    : _light = _Fields(side * side, step: 0.1, below: 0.8),
      _red = _Fields(side * side, step: 0.0625, below: 1);

  final int side;
  final _Fields _light, _red;

  /// Fields of about three pixels in a picture of the size [shown], where that
  /// does not take too long.
  static int sideFor(ui.Size shown) => shown.longestSide > 200 ? 128 : 64;

  static const _second = 1000;

  /// Two changes are one flash.
  static const _mostChanges = 6;

  /// What is seen at once.
  static const _view = ui.Size(341, 256);

  /// When it had to hold something back, and when much of it changed. Then the
  /// next changes come evenly, instead of six at once and a pause.
  int? _heldAt, _changedAt;

  /// How long the frame has to wait that is to be shown at the time [at], in a
  /// picture that is as large as [shown] on the screen. Null counts as small.
  Duration waitFor(FrameLook look, {required Duration at, ui.Size? shown}) {
    final now = at.inMilliseconds;
    final waits = Int32List(side * side);
    var changes = 0;
    for (var i = 0; i < waits.length; i++) {
      final light = _light.next(i, look.light[i]);
      final red = _red.next(i, look.red[i]);
      if (light != 0 || red != 0) changes++;
      waits[i] = math.max(
        _light.waitFor(i, now, changes: light != 0),
        _red.waitFor(i, now, changes: red != 0),
      );
    }
    var wait = _waitOf(waits, shown);
    if (wait > 0) {
      _heldAt = now;
    } else if ((_heldAt, _changedAt) case (final held?, final changed?)
        when now - held < 2 * _second && changes >= waits.length ~/ 16) {
      wait = changed + (_second / _mostChanges).ceil() - now;
      if (wait > 0) _heldAt = now;
    }
    return Duration(milliseconds: math.max(0, wait));
  }

  /// Notes what is shown at the time [at].
  void show(FrameLook look, {required Duration at}) {
    final now = at.inMilliseconds;
    var changes = 0;
    for (var i = 0; i < side * side; i++) {
      final light = _light.show(i, look.light[i], now);
      final red = _red.show(i, look.red[i], now);
      if (light || red) changes++;
    }
    if (changes >= side * side ~/ 16) _changedAt = now;
  }

  /// Until in no part that is seen at once a quarter flashes too often.
  int _waitOf(Int32List waits, ui.Size? shown) {
    int fields(double pixels, double? all) => all == null || all <= pixels
        ? side
        : (side * pixels / all).round().clamp(1, side);
    final width = fields(_view.width, shown?.width);
    final height = fields(_view.height, shown?.height);
    final few = math.max(1, width * height ~/ 4);
    final all = [
      for (final wait in waits)
        if (wait > 0) wait,
    ];
    if (all.length < few) return 0;
    all.sort();
    if (width == side && height == side) return all[all.length - few];

    /// Whether too many still have to wait after [time].
    bool isTooMuch(int time) {
      // How many there are above and before each place.
      final line = side + 1;
      final sums = Int32List(line * line);
      for (var y = 0; y < side; y++) {
        for (var x = 0, before = 0; x < side; x++) {
          if (waits[y * side + x] > time) before++;
          sums[(y + 1) * line + x + 1] = sums[y * line + x + 1] + before;
        }
      }
      for (var y = height; y <= side; y++) {
        for (var x = width; x <= side; x++) {
          final count =
              sums[y * line + x] -
              sums[(y - height) * line + x] -
              sums[y * line + x - width] +
              sums[(y - height) * line + x - width];
          if (count >= few) return true;
        }
      }
      return false;
    }

    if (!isTooMuch(0)) return 0;
    var (low, high) = (0, all.length - 1);
    while (low < high) {
      final middle = (low + high) ~/ 2;
      isTooMuch(all[middle]) ? low = middle + 1 : high = middle;
    }
    return all[low];
  }
}

final class _Fields {
  _Fields(int count, {required this.step, required this.below})
    : _low = Float32List(count)..fillRange(0, count, double.infinity),
      _high = Float32List(count)..fillRange(0, count, double.negativeInfinity),
      _direction = Int8List(count),
      _times = Int32List(count * _kept)
        ..fillRange(0, count * _kept, -FlashGuard._second);

  /// The one that would be too many is among them.
  static const _kept = FlashGuard._mostChanges + 1;

  /// Smaller changes do not count.
  final double step;

  /// Nor those between two values that are both above this.
  final double below;

  /// Since the last change.
  final Float32List _low, _high;

  /// 1 after it became brighter, -1 after it became darker.
  final Int8List _direction;

  /// Of the last changes of each field, the newest first.
  final Int32List _times;

  int next(int field, double value) {
    final direction = _direction[field];
    final low = _low[field];
    if (direction >= 0 && _high[field] - value >= step && value < below) {
      return -1;
    }
    if (direction <= 0 && value - low >= step && low < below) return 1;
    return 0;
  }

  /// How long until this field has not changed too often, if it [changes] now.
  int waitFor(int field, int now, {required bool changes}) {
    final first = _times[field * _kept + _kept - (changes ? 2 : 1)];
    return math.max(0, first + FlashGuard._second - now);
  }

  bool show(int field, double value, int now) {
    final direction = next(field, value);
    if (direction == 0) {
      _low[field] = math.min(_low[field], value);
      _high[field] = math.max(_high[field], value);
      return false;
    }
    _direction[field] = direction;
    _low[field] = _high[field] = value;
    final from = field * _kept;
    for (var i = from + _kept - 1; i > from; i--) {
      _times[i] = _times[i - 1];
    }
    _times[from] = now;
    return true;
  }
}
