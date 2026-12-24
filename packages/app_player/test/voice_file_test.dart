// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_player/src/media_source.dart';
import 'package:app_player/src/opus/ogg_opus.dart';
import 'package:app_player/src/voice/voice_file.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/sounds.dart';

MediaSource source(Uint8List bytes) =>
    MediaSource.memory(bytes, type: 'audio/ogg');

void main() {
  const seconds = 5;
  // Louder with every second.
  final file = voiceFile(
    tone(
      const Duration(seconds: seconds),
      strength: (at) => (at.floor() + 1) / seconds,
    ),
  );

  test('a recording can be read again at any place', () async {
    final voice = await VoiceFile.open(source(file));
    addTearDown(voice.close);
    expect(voice.duration, const Duration(seconds: seconds));
    final random = Random(1);
    for (var i = 0; i < 20; i++) {
      final at = Duration(milliseconds: random.nextInt(4000));
      final part = await voice.samples(at, const Duration(milliseconds: 500));
      expect(part, hasLength(48000));
      expect(frequencyOf(part), closeTo(440, 5));
    }
    // Behind the end there is silence.
    final after = await voice.samples(
      const Duration(seconds: 6),
      const Duration(milliseconds: 10),
    );
    expect(after, everyElement(0));
  });

  test('the same place sounds the same, however it is reached', () {
    final reader = OggOpusReader(file);
    addTearDown(reader.close);
    final all = reader.read(0, reader.length);
    final part = reader.read(100000, 30000);
    var difference = 0;
    for (var i = 0; i < part.length; i++) {
      difference = max(difference, (part[i] - all[200000 + i]).abs());
    }
    expect(difference, lessThan(1000));
  });

  test('the waveform follows the loudness', () async {
    final voice = await VoiceFile.open(source(file));
    addTearDown(voice.close);
    final bars = await voice.waveform(seconds);
    expect(bars.last, 1024);
    for (var i = 0; i < seconds; i++) {
      expect(bars[i], closeTo(1024 * (i + 1) / seconds, 40));
    }
    expect(await voice.waveform(3000), hasLength(3000));
  });

  test('silence stays flat', () async {
    final voice = await VoiceFile.open(source(voiceFile(Int16List(48000))));
    addTearDown(voice.close);
    expect(await voice.waveform(10), everyElement(0));
  });

  test('as WAV it can be read in any pieces', () async {
    final voice = await VoiceFile.open(source(file));
    addTearDown(voice.close);
    final wav = voice.asWav;
    expect(wav.length, 44 + seconds * 48000 * 4);
    final all = await wav.read(0, wav.length);
    final header = ByteData.sublistView(all);
    expect(String.fromCharCodes(all, 0, 4), 'RIFF');
    expect(header.getUint32(4, Endian.little), wav.length - 8);
    expect(header.getUint16(22, Endian.little), 2);
    expect(header.getUint32(24, Endian.little), 48000);
    expect(header.getUint32(40, Endian.little), wav.length - 44);
    final random = Random(2);
    for (final (start, length) in [
      (0, 10),
      (40, 10),
      (43, 1),
      (45, 3),
      (wav.length - 3, 3),
      for (var i = 0; i < 20; i++)
        (random.nextInt(wav.length - 9000), random.nextInt(9000)),
    ]) {
      final part = await wav.read(start, length);
      expect(part, hasLength(length));
      if (start + length <= 44) {
        expect(part, all.sublist(start, start + length));
      }
    }
    expect(await wav.read(wav.length - 2, 100), hasLength(2));
  });

  test('playing goes on while the waveform is made', () async {
    final long = voiceFile(tone(const Duration(seconds: 60)));
    final voice = await VoiceFile.open(source(long));
    addTearDown(voice.close);
    var isDone = false;
    final bars = voice.waveform().whenComplete(() => isDone = true);
    await voice.samples(Duration.zero, const Duration(milliseconds: 100));
    expect(isDone, isFalse);
    expect(await bars, hasLength(100));
  });

  test('closing ends what is still asked for', () async {
    final voice = await VoiceFile.open(source(file));
    final bars = voice.waveform();
    final failed = expectLater(bars, throwsA(isA<SourceFailed>()));
    await voice.close();
    await failed;
    await expectLater(voice.waveform(), throwsA(isA<SourceFailed>()));
    await voice.close();
  });

  test('other files are refused', () async {
    for (final bytes in [
      Uint8List(0),
      Uint8List(5000),
      Uint8List.fromList('OggS and nothing else'.codeUnits),
      file.sublist(0, 60),
    ]) {
      await expectLater(
        VoiceFile.open(source(bytes)),
        throwsA(isA<FormatException>()),
      );
    }
    await expectLater(
      VoiceFile.open(
        MediaSource(
          length: VoiceFile.largest + 1,
          type: 'audio/ogg',
          read: (_, _) => throw StateError('must not be read'),
        ),
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('a source that fails is told apart from a damaged file', () async {
    final failing = MediaSource(
      length: 100,
      type: 'audio/ogg',
      read: (_, _) async => throw StateError('secret'),
    );
    await expectLater(VoiceFile.open(failing), throwsA(isA<SourceFailed>()));
  });

  test('damaged files end in an answer', () {
    final random = Random(11);
    var read = 0;
    final watch = Stopwatch();
    for (var i = 0; i < 400; i++) {
      var bytes = Uint8List.fromList(file);
      switch (i % 4) {
        case 0:
          bytes = bytes.sublist(0, random.nextInt(bytes.length));
        case 1:
          bytes = Uint8List.fromList([
            for (var n = 0; n < random.nextInt(5000); n++) random.nextInt(256),
          ]);
        case final kind:
          // In the headers, or anywhere.
          final range = kind == 2 ? 300 : bytes.length;
          for (var n = 0; n < 1 + random.nextInt(100); n++) {
            bytes[random.nextInt(range)] = random.nextInt(256);
          }
      }
      watch
        ..reset()
        ..start();
      try {
        final reader = OggOpusReader(bytes);
        for (var at = 0; at < min(reader.length, 480000); at += 48000) {
          expect(reader.read(at, 48000), hasLength(96000));
        }
        reader
          ..read(reader.length ~/ 2, 100)
          ..close();
        read++;
      } on FormatException {
        // Said clearly.
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    }
    expect(read, inInclusiveRange(50, 350));
  });

  group('a file whose time stands still', () {
    // Ten minutes of sound that say again and again that they are the first
    // second.
    late final hostile = standingStill(
      voiceFile(tone(const Duration(minutes: 10))),
    );

    test('is not unpacked as a whole for one second', () {
      final watch = Stopwatch()..start();
      final reader = OggOpusReader(hostile);
      addTearDown(reader.close);
      expect(reader.length, closeTo(3600 * opusRate, 1000));
      final opened = watch.elapsedMicroseconds;
      expect(reader.read(0, opusRate), hasLength(2 * opusRate));
      final once = watch.elapsedMicroseconds - opened;
      final honest = OggOpusReader(file);
      addTearDown(honest.close);
      watch.reset();
      honest.read(0, opusRate);
      // It took 600 times as long.
      expect(once, lessThan(60 * watch.elapsedMicroseconds));
    });

    test('is let go within the time of a lock', () async {
      final voice = await VoiceFile.open(source(hostile));
      final waiting = [
        expectLater(voice.waveform(), throwsA(isA<SourceFailed>())),
        // Asked for in one piece, so nothing in between looks at messages.
        expectLater(
          voice.samples(Duration.zero, const Duration(minutes: 20)),
          throwsA(isA<SourceFailed>()),
        ),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final watch = Stopwatch()..start();
      await voice.close();
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 1400)));
      await Future.wait(waiting);
    });
  });

  test('no answer comes after closing, even if it is ready in time', () async {
    final voice = await VoiceFile.open(source(file));
    final answers = [
      for (var i = 0; i < 20; i++)
        expectLater(
          voice.samples(Duration.zero, const Duration(milliseconds: 100)),
          throwsA(isA<SourceFailed>()),
        ),
    ];
    await voice.close();
    await Future.wait(answers);
  });

  test('opening can be called off', () async {
    final cancelled = Completer<void>();
    final opening = VoiceFile.open(source(file), cancelled: cancelled.future);
    cancelled.complete();
    await expectLater(opening, throwsA(isA<SourceFailed>()));
  });

  test('a waveform that takes too long is given up', () async {
    final voice = await VoiceFile.open(
      source(voiceFile(tone(const Duration(minutes: 2)))),
    );
    addTearDown(voice.close);
    await expectLater(
      voice.waveform(100, const Duration(milliseconds: 1)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('ending the isolate by force frees the memory of the library', () async {
    // In parts, so that little is left for Dart to free meanwhile.
    final minute = tone(const Duration(minutes: 1));
    final writer = OggOpusWriter();
    for (var i = 0; i < 30; i++) {
      writer.add(minute);
    }
    final large = writer.finish();
    Future<void> round() async {
      final voice = await VoiceFile.open(source(large));
      final asked = expectLater(
        voice.samples(Duration.zero, const Duration(minutes: 30)),
        throwsA(isA<SourceFailed>()),
      );
      await voice.close(patience: Duration.zero);
      await asked;
    }

    for (var i = 0; i < 5; i++) {
      await round();
    }
    final before = ProcessInfo.currentRss;
    for (var i = 0; i < 20; i++) {
      await round();
    }
    // Each holds the packed file once more.
    expect(large.length, greaterThan(3 * 1000 * 1000));
    expect(ProcessInfo.currentRss - before, lessThan(10 * large.length));
  });

  test('a source may hand out its bytes in small pieces', () async {
    final slow = MediaSource(
      length: file.length,
      type: 'audio/ogg',
      read: (start, length) async =>
          Uint8List.sublistView(file, start, start + min(length, 700)),
    );
    expect(await slow.read(10, 5000), file.sublist(10, 5010));
    expect(await slow.read(file.length - 5, 100), hasLength(5));
    await expectLater(slow.read(-1, 5), throwsA(isA<SourceFailed>()));
    await expectLater(
      slow.read(file.length + 1, 5),
      throwsA(isA<SourceFailed>()),
    );
    final short = MediaSource(
      length: 100,
      type: 'audio/ogg',
      read: (_, _) async => Uint8List(0),
    );
    await expectLater(short.read(0, 5), throwsA(isA<SourceFailed>()));
  });
}
