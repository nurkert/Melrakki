// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_player/app_player.dart';

/// In place of the microphone: somebody who hums, as long as it is on. The
/// real one is never used by a test.
final class GeneratedVoice implements SampleSource {
  static const _rate = 48000;

  StreamController<Uint8List>? _samples;
  Timer? _timer;
  int _count = 0;

  void _hum() {
    final piece = Int16List(_rate ~/ 20);
    for (var i = 0; i < piece.length; i++) {
      final t = (_count + i) / _rate;
      piece[i] =
          (sin(2 * pi * 220 * t) * (0.2 + 0.8 * pow(sin(t * 3), 2)) * 12000)
              .round();
    }
    _count += piece.length;
    _samples!.add(piece.buffer.asUint8List());
  }

  @override
  Stream<void> get interruptions => const Stream.empty();

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<Stream<Uint8List>> start() async {
    _samples = StreamController();
    await resume();
    return _samples!.stream;
  }

  @override
  Future<void> pause() async => _timer?.cancel();

  @override
  Future<void> resume() async {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) => _hum());
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    unawaited(_samples?.close());
  }
}
