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

/// [file] with other times: it claims to last [seconds], but every page before
/// the last one stays at the time of the first. The checksums are right.
Uint8List standingStill(Uint8List file, {int seconds = 3600}) {
  final result = Uint8List.fromList(file);
  final data = ByteData.sublistView(result);
  int? first;
  for (var at = 0, page = 0; at < result.length; page++) {
    final segments = result[at + 26];
    var end = at + 27 + segments;
    for (var i = 0; i < segments; i++) {
      end += result[at + 27 + i];
    }
    // The first two are headers.
    if (page >= 2) {
      first ??= data.getInt64(at + 6, Endian.little);
      final time = end == result.length ? seconds * opusRate : first;
      data
        ..setInt64(at + 6, time, Endian.little)
        ..setUint32(at + 22, 0, Endian.little)
        ..setUint32(at + 22, _checksum(result, at, end), Endian.little);
    }
    at = end;
  }
  return result;
}

/// As Ogg wants it.
int _checksum(Uint8List bytes, int start, int end) {
  var sum = 0;
  for (var i = start; i < end; i++) {
    sum ^= bytes[i] << 24;
    for (var bit = 0; bit < 8; bit++) {
      sum = (sum << 1 ^ (sum & 0x80000000 == 0 ? 0 : 0x04c11db7)) & 0xffffffff;
    }
  }
  return sum;
}
