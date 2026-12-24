// SPDX-License-Identifier: AGPL-3.0-or-later

/// dart run tool/opus_check.dart LIBRARY VOICE_FILE RECORDING_OUT
/// Records generated samples, reads them back and damages files. The recording
/// is written out only so that another program can judge it.
library;

import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:playback_prototype/opus.dart';

Uint8List record(String path, int seconds, int rate) {
  final recorder = OpusRecorder(OpusLibrary(path), rate: rate);
  const chunk = 20;
  final perChunk = rate * chunk ~/ 1000;
  for (var i = 0; i < seconds * 1000 ~/ chunk; i++) {
    recorder.add(
      Int16List.fromList([
        for (var n = 0; n < perChunk; n++)
          (sin(2 * pi * 440 * (i * perChunk + n) / rate) * 16000).round(),
      ]),
    );
  }
  return recorder.finish();
}

Future<void> main(List<String> arguments) async {
  final [path, voicePath, out] = arguments;
  for (final rate in [48000, 24000]) {
    final watch = Stopwatch()..start();
    final file = await Isolate.run(() => record(path, 60, rate));
    print(
      'recorded 60 s at $rate Hz: ${file.length} bytes, ${watch.elapsedMilliseconds} ms',
    );
    File('$out-$rate.ogg').writeAsBytesSync(file);
    final samples = OpusLibrary(path).decode(file);
    print('read back: ${samples.length / 2 / 48000} s');
  }
  final voice = File(voicePath).readAsBytesSync();
  File('$out.wav').writeAsBytesSync(wav(OpusLibrary(path).decode(voice)));
  final times = <int>[];
  for (var i = 0; i < 9; i++) {
    final watch = Stopwatch()..start();
    final bars = await Isolate.run(
      () => waveform(OpusLibrary(path).decode(voice), 100),
    );
    times.add(watch.elapsedMilliseconds);
    if (i == 0) print('waveform starts ${bars.take(3).toList()}');
  }
  times.sort();
  print(
    'waveform of a minute: ${times[4]} ms median, ${times.last} ms at most',
  );

  final random = Random(11), library = OpusLibrary(path);
  var read = 0, refused = 0, slowest = 0;
  for (var i = 0; i < 3000; i++) {
    final bytes = switch (i % 4) {
      0 => voice.sublist(0, random.nextInt(voice.length)),
      1 => Uint8List.fromList([
        for (var n = 0; n < random.nextInt(5000); n++) random.nextInt(256),
      ]),
      _ => Uint8List.fromList(voice),
    };
    if (i % 4 > 1) {
      for (var n = 0; n < 1 + random.nextInt(100); n++) {
        final range = i % 4 == 2 ? bytes.length : 300;
        bytes[random.nextInt(range)] = random.nextInt(256);
      }
    }
    final watch = Stopwatch()..start();
    try {
      library.decode(bytes);
      read++;
    } on FormatException {
      refused++;
    }
    slowest = max(slowest, watch.elapsedMilliseconds);
  }
  print('damaged: $read read, $refused refused, slowest $slowest ms');
}
