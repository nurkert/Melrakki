// SPDX-License-Identifier: AGPL-3.0-or-later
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
