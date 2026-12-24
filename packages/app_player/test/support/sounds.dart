// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

import 'package:app_player/src/opus/ogg_opus.dart';

/// A tone at 48,000 samples a second. [strength] gives its volume at a time.
Int16List tone(
  Duration length, {
  double frequency = 440,
  double Function(double seconds)? strength,
}) {
  final count = length.inMicroseconds * opusRate ~/ 1000000;
  return Int16List.fromList([
    for (var i = 0; i < count; i++)
      (sin(2 * pi * frequency * i / opusRate) *
              16000 *
              (strength?.call(i / opusRate) ?? 1))
          .round(),
  ]);
}

Uint8List voiceFile(Int16List samples) =>
    (OggOpusWriter()..add(samples)).finish();

/// The frequency of one side of [samples], by counting how often it crosses
/// zero.
double frequencyOf(Int16List samples) {
  var crossings = 0;
  for (var i = 2; i < samples.length; i += 2) {
    if (samples[i - 2] < 0 && samples[i] >= 0) crossings++;
  }
  return crossings / (samples.length / 2 / opusRate);
}
