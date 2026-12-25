// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_player/app_player.dart';
import 'package:app_player/src/opus/ogg_opus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/microphone.dart';
import 'support/sounds.dart';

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

  test('can be heard while it is paused, and goes on after that', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(microphone);
    await recorder.start();
    expect(await recorder.soFar(), isNull);
    microphone.speak(tone(const Duration(seconds: 1)));
    expect(await recorder.soFar(), isNull, reason: 'it is still recording');
    await recorder.pause();
    final first = (await recorder.soFar())!;
    expect(first.duration, const Duration(seconds: 1));
    expect(first.waveform, hasLength(100));
    final heard = OggOpusReader(first.bytes);
    addTearDown(heard.close);
    expect(heard.length / opusRate, closeTo(1, 0.1));
    expect(frequencyOf(heard.read(9600, 24000)), closeTo(440, 5));

    await recorder.resume();
    microphone.speak(tone(const Duration(seconds: 2)));
    final all = (await recorder.stop())!;
    expect(all.duration, const Duration(seconds: 3));
    final reader = OggOpusReader(all.bytes);
    addTearDown(reader.close);
    expect(reader.length / opusRate, closeTo(3, 0.1));
    expect(frequencyOf(reader.read(24000, 96000)), closeTo(440, 5));
    expect(await recorder.soFar(), isNull);
  });

  test('can be heard although the last samples come after the pause', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(microphone);
    addTearDown(recorder.cancel);
    await recorder.start();
    microphone.speak(tone(const Duration(seconds: 1)));
    await recorder.pause();
    final first = recorder.soFar();
    microphone.speak(tone(const Duration(milliseconds: 200)));
    final heard = (await first)!;
    expect(heard.duration, const Duration(milliseconds: 1200));
    final reader = OggOpusReader(heard.bytes);
    addTearDown(reader.close);
    expect(reader.length / opusRate, closeTo(1.2, 0.1));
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

  test('stopping before it was started ends it', () async {
    final microphone = FakeMicrophone();
    final recorder = VoiceRecorder(microphone);
    expect(await recorder.stop(), isNull);
    expect(recorder.phase, RecorderPhase.closed);
    // The user has let go already.
    await recorder.start();
    expect(recorder.phase, RecorderPhase.closed);
    expect(microphone.calls, ['stop']);
  });

  test('the end does not wait for the answer of the system', () async {
    final asking = Completer<void>();
    final microphone = FakeMicrophone(asking: asking.future);
    final app = AppPlayer(microphone: () => microphone);
    final recorder = app.record();
    final started = recorder.start();
    // As at the lock.
    expect(await app.finishRecording(), isNull);
    await app.closeAll();
    expect(recorder.phase, RecorderPhase.closed);
    asking.complete();
    await started;
    expect(microphone.calls, isNot(contains('start')));
  });

  test('says each time that it is about to listen', () async {
    final microphone = FakeMicrophone();
    final phases = <(RecorderPhase, int)>[];
    late final VoiceRecorder recorder;
    recorder = VoiceRecorder(
      microphone,
      onListening: () => phases.add((recorder.phase, microphone.calls.length)),
    );
    await recorder.start();
    await recorder.pause();
    await recorder.resume();
    // Before the microphone runs, and once more when it does: something can
    // begin to play in between.
    expect(phases, [
      (RecorderPhase.starting, 0),
      (RecorderPhase.recording, 1),
      (RecorderPhase.paused, 2),
      (RecorderPhase.recording, 3),
    ]);
    await recorder.cancel();
  });

  test('without a sound there is no message', () async {
    final recorder = VoiceRecorder(FakeMicrophone());
    await recorder.start();
    expect(await recorder.stop(), isNull);
  });

  test('an unfinished recording outlives the end of everything', () async {
    final microphone = FakeMicrophone();
    final app = AppPlayer(microphone: () => microphone);
    expect(await app.finishRecording(), isNull);
    final recorder = app.record();
    await recorder.start();
    microphone.speak(tone(const Duration(seconds: 1)));
    final kept = app.finishRecording();
    await app.closeAll();
    expect((await kept)!.duration, const Duration(seconds: 1));
    expect(microphone.calls, ['start', 'stop']);
  });
}
