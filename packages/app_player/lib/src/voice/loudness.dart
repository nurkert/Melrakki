// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

/// The highest value in a waveform, as in Matrix.
const loudest = 1024;

/// Collects the strength of samples in small steps, for a picture of the whole.
final class Loudness {
  Loudness(this.step);

  /// How many samples make one value.
  final int step;
  final _values = <double>[];
  var _sum = 0.0;
  var _count = 0;

  void add(Int16List samples) {
    for (final sample in samples) {
      _sum += sample * sample;
      if (++_count == step) _next();
    }
  }

  void _next() {
    _values.add(sqrt(_sum / _count) / 32768);
    _sum = 0;
    _count = 0;
  }

  /// [bars] values from 0 to [loudest]. The strongest one is always
  /// [loudest], so that a quiet voice is seen as well, unless all is silent.
  List<int> waveform(int bars) {
    final values = [..._values, if (_count > 0) sqrt(_sum / _count) / 32768];
    if (values.isEmpty) return List.filled(bars, 0);
    final result = [
      for (var i = 0; i < bars; i++)
        _mean(
          values,
          values.length * i ~/ bars,
          max(values.length * i ~/ bars + 1, values.length * (i + 1) ~/ bars),
        ),
    ];
    final highest = result.reduce(max);
    const silence = 0.0005;
    return [
      for (final value in result)
        highest < silence ? 0 : (value / highest * loudest).round(),
    ];
  }

  static double _mean(List<double> values, int start, int end) {
    var sum = 0.0;
    for (var i = start; i < end; i++) {
      sum += values[i] * values[i];
    }
    return sqrt(sum / (end - start));
  }
}

/// How loud [samples] seem, from 0 for silence to 1.
double levelOf(Int16List samples) {
  if (samples.isEmpty) return 0;
  var sum = 0.0;
  for (final sample in samples) {
    sum += sample * sample;
  }
  final strength = sqrt(sum / samples.length) / 32768;
  // Ears follow decibels. Below -50 a room is quiet.
  final decibels = 20 * log(max(strength, 1e-6)) / ln10;
  return ((decibels + 50) / 50).clamp(0, 1).toDouble();
}
