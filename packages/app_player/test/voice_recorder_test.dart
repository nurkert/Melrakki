// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_player/app_player.dart';
import 'package:app_player/src/opus/ogg_opus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sounds.dart';

/// Gives generated samples.
final class FakeMicrophone implements SampleSource {
  FakeMicrophone({this.isAllowed = true, this.isThere = true, this.starting});

  final bool isAllowed;
  final bool isThere;

  /// Holds [start] back.
  final Future<void>? starting;
  final calls = <String>[];
  StreamController<Uint8List>? samples;
  final _interruptions = StreamController<void>.broadcast(sync: true);
  var resumes = true;

  void speak(Int16List samples, {int piece = 3333}) {
    // What comes after the end is lost, as in the real one.
    bool isOpen() => !this.samples!.isClosed;
    final bytes = samples.buffer.asUint8List();
    for (var at = 0; isOpen() && at < bytes.length; at += piece) {
      this.samples!.add(
        bytes.sublist(at, at + piece < bytes.length ? at + piece : null),
      );
    }
  }

  void interrupt() => _interruptions.add(null);

  @override
  Stream<void> get interruptions => _interruptions.stream;

  @override
  Future<bool> requestPermission() async => isAllowed;

  @override
  Future<Stream<Uint8List>> start() async {
    await starting;
    calls.add('start');
    if (!isThere) throw StateError('no device');
    return (samples = StreamController(sync: true)).stream;
  }

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> resume() async {
    calls.add('resume');
    if (!resumes) throw StateError('no device');
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    // Like the real one, it hands out what is left first.
    unawaited(samples?.close());
  }
}

void main() {
  test('records Ogg/Opus with level and waveform', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(microphone);
    var changes = 0;
    recorder.addListener(() => changes++);
    expect(recorder.phase, RecorderPhase.starting);
    await recorder.start();
    expect(recorder.phase, RecorderPhase.recording);
    microphone.speak(
      tone(const Duration(seconds: 3), strength: (at) => at < 1 ? 0 : 1),
    );
    expect(recorder.levels, hasLength(30));
    expect(recorder.levels.first, 0);
    expect(recorder.levels.last, greaterThan(0.7));
    expect(recorder.duration, const Duration(seconds: 3));
    expect(changes, greaterThan(25));

    final recording = (await recorder.stop())!;
    expect(recorder.phase, RecorderPhase.closed);
    expect(microphone.calls, ['start', 'stop']);
    expect(recording.duration, const Duration(seconds: 3));
    expect(recording.waveform, hasLength(100));
    expect(recording.waveform.first, 0);
    expect(recording.waveform.last, greaterThan(1000));
    expect(String.fromCharCodes(recording.bytes, 0, 4), 'OggS');
    // The second word of the header is the number of channels.
    expect(recording.bytes[28 + 9], 1);
    final reader = OggOpusReader(recording.bytes);
    addTearDown(reader.close);
    expect(reader.length / opusRate, closeTo(3, 0.1));
    expect(frequencyOf(reader.read(72000, 48000)), closeTo(440, 5));
    // Nothing of the maker's versions.
    final text = String.fromCharCodes(recording.bytes);
    expect(text, isNot(contains(RegExp(r'lib\w+ \d'))));
    expect(await recorder.stop(), isNull);
  });

  test('the last samples before the end are kept', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(microphone);
    await recorder.start();
    microphone.speak(tone(const Duration(milliseconds: 250)));
    expect(recorder.levels, hasLength(2));
    final recording = (await recorder.stop())!;
    expect(recording.duration, const Duration(milliseconds: 250));
  });

  test('pauses and goes on, also after an interruption', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(microphone);
    await recorder.start();
    microphone.speak(tone(const Duration(seconds: 1)));
    await recorder.pause();
    expect(recorder.phase, RecorderPhase.paused);
    await recorder.resume();
    expect(recorder.phase, RecorderPhase.recording);
    microphone.interrupt();
    expect(recorder.phase, RecorderPhase.paused);
    await recorder.resume();
    microphone.speak(tone(const Duration(seconds: 1)));
    expect(microphone.calls, ['start', 'pause', 'resume', 'resume']);
    expect((await recorder.stop())!.duration, const Duration(seconds: 2));
  });

  test('stops at the limit and keeps what there is', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(
      microphone,
      limit: const Duration(seconds: 2),
    );
    await recorder.start();
    microphone.speak(tone(const Duration(seconds: 3)));
    expect(recorder.phase, RecorderPhase.full);
    await pumpEventQueue();
    expect(microphone.calls, ['start', 'stop']);
    final recording = (await recorder.stop())!;
    expect(recording.duration, const Duration(seconds: 2));
  });

  test('a microphone that goes away does not cost the recording', () async {
    for (final resumes in [true, false]) {
      final microphone = FakeMicrophone()..resumes = resumes;
      final recorder = VoiceRecorder(microphone);
      await recorder.start();
      microphone.speak(tone(const Duration(seconds: 1)));
      if (resumes) {
        await microphone.samples!.close();
      } else {
        microphone.interrupt();
        await recorder.resume();
      }
      expect(recorder.phase, RecorderPhase.full);
      expect((await recorder.stop())!.duration, const Duration(seconds: 1));
    }
  });

  test('says why it cannot record', () async {
    final refused = VoiceRecorder(FakeMicrophone(isAllowed: false));
    await refused.start();
    expect(refused.phase, RecorderPhase.failed);
    expect(refused.problem, RecorderProblem.notAllowed);
    expect(await refused.stop(), isNull);
    final missing = VoiceRecorder(FakeMicrophone(isThere: false));
    await missing.start();
    expect(missing.problem, RecorderProblem.noMicrophone);
    await missing.cancel();
  });

  test('cancelling leaves nothing and frees the microphone', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(microphone);
    await recorder.start();
    microphone.speak(tone(const Duration(seconds: 1)));
    await recorder.cancel();
    expect(recorder.phase, RecorderPhase.closed);
    expect(recorder.levels, isEmpty);
    expect(microphone.calls, ['start', 'stop']);
    expect(await recorder.stop(), isNull);
    await recorder.cancel();
  });

  test('cancelling while the microphone starts frees it as well', () async {
    final starting = Completer<void>();
    final microphone = FakeMicrophone(starting: starting.future);
    final recorder = VoiceRecorder(microphone);
    final started = recorder.start();
    // Far enough for the encoder to run.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final cancelled = recorder.cancel();
    starting.complete();
    await started;
    await cancelled;
    expect(recorder.phase, RecorderPhase.closed);
    expect(microphone.calls.last, 'stop');
  });

  test('without a sound there is no message', () async {
    final recorder = VoiceRecorder(FakeMicrophone());
    await recorder.start();
    expect(await recorder.stop(), isNull);
  });
}
