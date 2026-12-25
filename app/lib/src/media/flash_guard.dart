// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// How bright a frame is in each of a few large fields, and how much of it is a
/// deep red. Both from 0 to 1.
typedef FrameLook = ({List<double> light, List<double> red});

const _side = 8;
const _fields = _side * _side;

/// What [image] looks like on [ground], which shows through its holes.
Future<FrameLook> lookOf(ui.Image image, ui.Color ground) async {
  final recorder = ui.PictureRecorder();
  final small = ui.Rect.fromLTWH(0, 0, _side.toDouble(), _side.toDouble());
  ui.Canvas(recorder)
    ..drawRect(small, ui.Paint()..color = ground.withValues(alpha: 1))
    ..drawImageRect(
      image,
      ui.Offset.zero & ui.Size(image.width.toDouble(), image.height.toDouble()),
      small,
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
  final picture = recorder.endRecording();
  final drawn = await picture.toImage(_side, _side);
  picture.dispose();
  try {
    return lookOfPixels((await drawn.toByteData())!.buffer.asUint8List());
  } finally {
    drawn.dispose();
  }
}

/// [pixels] has red, green, blue and alpha of each field.
FrameLook lookOfPixels(Uint8List pixels) {
  final light = List.filled(_fields, 0.0);
  final red = List.filled(_fields, 0.0);
  for (var i = 0; i < _fields; i++) {
    final [r, g, b] = [
      for (var part = 0; part < 3; part++) _linear(pixels[i * 4 + part] / 255),
    ];
    light[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    if (r > 0 && r / (r + g + b) >= 0.8) red[i] = math.max(0, r - g - b);
  }
  return (light: light, red: red);
}

double _linear(double value) => value <= 0.04045
    ? value / 12.92
    : math.pow((value + 0.055) / 1.055, 2.4).toDouble();

/// Holds back the frames of an animation that would flash more than three times
/// within a second, because that can cause a seizure.
///
/// A flash is a change of the brightness and back, or of a deep red, as in
/// WCAG 2.3.1. It counts here from a quarter of the picture on, however small
/// the picture is on the screen: nobody knows how close somebody sits.
final class FlashGuard {
  static const _window = Duration(seconds: 1);

  /// Two changes are one flash.
  static const _mostChanges = 6;

  final _light = [for (var i = 0; i < _fields; i++) _Field(0.1, below: 0.8)];
  final _red = [for (var i = 0; i < _fields; i++) _Field(0.0625, below: 1)];

  /// How long the frame has to wait that is to be shown at the time [at].
  Duration waitFor(FrameLook look, {required Duration at}) {
    final waits = [
      for (var i = 0; i < _fields; i++)
        if (math.max(
              _light[i].waitFor(look.light[i], at),
              _red[i].waitFor(look.red[i], at),
            )
            case final wait when wait > 0)
          wait,
    ]..sort();
    const few = _fields ~/ 4;
    return waits.length < few
        ? Duration.zero
        // Until fewer than a quarter would change.
        : Duration(microseconds: waits[waits.length - few]);
  }

  /// Notes what is shown at the time [at].
  void show(FrameLook look, {required Duration at}) {
    for (var i = 0; i < _fields; i++) {
      _light[i].show(look.light[i], at);
      _red[i].show(look.red[i], at);
    }
  }
}

final class _Field {
  _Field(this._step, {required this.below});

  /// Smaller changes do not count.
  final double _step;

  /// Nor those between two values that are both above this.
  final double below;

  /// Since the last change.
  double? _low, _high;

  /// 1 after it became brighter, -1 after it became darker.
  int _direction = 0;
  final _changes = <int>[];

  int _next(double value) {
    final (low, high) = (_low ?? value, _high ?? value);
    if (_direction >= 0 && high - value >= _step && value < below) return -1;
    if (_direction <= 0 && value - low >= _step && low < below) return 1;
    return 0;
  }

  int waitFor(double value, Duration at) =>
      _next(value) == 0 || _changes.length < FlashGuard._mostChanges
      ? 0
      : _changes.first + FlashGuard._window.inMicroseconds - at.inMicroseconds;

  void show(double value, Duration at) {
    final next = _next(value);
    if (next == 0) {
      _low = math.min(_low ?? value, value);
      _high = math.max(_high ?? value, value);
      return;
    }
    _direction = next;
    _low = _high = value;
    _changes.add(at.inMicroseconds);
    if (_changes.length > FlashGuard._mostChanges) _changes.removeAt(0);
  }
}
