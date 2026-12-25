// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:record/record.dart';

/// Where a [VoiceRecorder] gets its sound. Tests put their own in its place.
abstract interface class SampleSource {
  /// Whether the microphone may be used. The system asks the user if nobody
  /// has decided yet.
  Future<bool> requestPermission();

  /// Samples of one channel at 48,000 a second, two bytes each, the lower one
  /// first. A piece may end inside a sample. The stream ends when nothing more
  /// can come, for example because the microphone was unplugged.
  Future<Stream<Uint8List>> start();

  /// Something that the system does, such as a call, has paused it.
  Stream<void> get interruptions;

  Future<void> pause();

  Future<void> resume();

  /// Gives the microphone back. Can be called more than once.
  Future<void> stop();
}

/// The microphone, through the package `record`. Only its stream is used: it
/// would write a file otherwise.
final class Microphone implements SampleSource {
  AudioRecorder? _recorder;
  var _isPausedByUser = false;
  final _interruptions = StreamController<void>.broadcast();
  StreamSubscription<RecordState>? _states;

  AudioRecorder get _open => _recorder ??= AudioRecorder();

  @override
  Stream<void> get interruptions => _interruptions.stream;

  @override
  Future<bool> requestPermission() => _open.hasPermission();

  @override
  Future<Stream<Uint8List>> start() async {
    final recorder = _open;
    _states = recorder.onStateChanged().listen((state) {
      if (state == RecordState.pause && !_isPausedByUser) {
        _interruptions.add(null);
      }
    }, onError: (_) {});
    return recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 48000,
        numChannels: 1,
      ),
    );
  }

  @override
  Future<void> pause() async {
    _isPausedByUser = true;
    await _recorder?.pause();
  }

  @override
  Future<void> resume() async {
    _isPausedByUser = false;
    try {
      await _recorder?.resume();
    } on RecordResumeNoDeviceException {
      throw PlatformException(code: 'no device');
    }
  }

  @override
  Future<void> stop() async {
    final recorder = _recorder;
    _recorder = null;
    _isPausedByUser = true;
    await _states?.cancel();
    if (!_interruptions.isClosed) unawaited(_interruptions.close());
    if (recorder == null) return;
    try {
      await recorder.stop();
    } finally {
      await recorder.dispose();
    }
  }
}
