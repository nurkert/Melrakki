// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The real players of the system with generated files, without a sound:
//   cd app && flutter test integration_test/player_test.dart -d macos
// On Linux without a screen, put xvfb-run before it.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_player/app_player.dart';
import 'package:app_player/src/opus/ogg_opus.dart';
import 'package:app_player/src/voice/voice_file.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/media.g.dart';
import 'support/open_files.dart';

const length = Duration(seconds: 3);
final isApple = Platform.isMacOS || Platform.isIOS;

/// A voice message of [length], made by our own recorder's library.
final voice = () {
  final samples = Int16List.fromList([
    for (var i = 0; i < length.inSeconds * 48000; i++)
      (sin(2 * pi * 440 * i / 48000) * 16000).round(),
  ]);
  return (OggOpusWriter()..add(samples)).finish();
}();

final files = {
  'audio/ogg': voice,
  'audio/mpeg': mp3File,
  'audio/mp4': m4aFile,
  'video/mp4': mp4File,
  'video/webm': webmFile,
};

MediaSource source(String type, [Uint8List? bytes]) =>
    MediaSource.memory(bytes ?? files[type]!, type: type);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late AppPlayer app;
  setUp(() => app = AppPlayer());
  tearDown(() => app.closeAll());

  Future<MediaPlayer> ready(MediaSource source) async {
    final player = app.open(source, isMuted: true);
    await player.opened;
    expect(player.problem, isNull, reason: source.type);
    return player;
  }

  Future<void> until(
    bool Function() isDone, {
    Duration limit = const Duration(seconds: 10),
    String? reason,
  }) async {
    final watch = Stopwatch()..start();
    while (!isDone()) {
      if (watch.elapsed > limit) fail('too slow: ${reason ?? ''}');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  for (final type in files.keys) {
    test('plays $type to its end', () async {
      if (type == 'video/webm' && isApple) {
        final player = app.open(source(type), isMuted: true);
        await player.opened;
        expect(player.problem, PlayerProblem.unsupported);
        return;
      }
      final player = await ready(source(type));
      expect(player.duration!.inMilliseconds, closeTo(3000, 120));
      final isVideo = type.startsWith('video/');
      expect(player.size, isVideo ? const Size(160, 120) : Size.zero);
      final watch = Stopwatch()..start();
      await player.play();
      await until(() => player.hasEnded || player.problem != null);
      expect(player.problem, isNull);
      expect(watch.elapsedMilliseconds, inInclusiveRange(2500, 5500));
      expect(player.hasPicture, isVideo);
      expect(player.isPlaying, isFalse);
      // Once more from the start.
      await player.play();
      await until(() => player.position.value > Duration.zero);
      expect(player.position.value, lessThan(const Duration(seconds: 2)));
    });
  }

  test('jumps to the right place', () async {
    for (final type in ['audio/ogg', 'audio/mpeg', 'audio/mp4', 'video/mp4']) {
      final player = await ready(source(type));
      for (final to in [2000, 500, 1500]) {
        await player.seek(Duration(milliseconds: to));
        await player.play();
        await until(
          () => player.position.value.inMilliseconds != to,
          reason: '$type at $to',
        );
        await player.pause();
        expect(
          player.position.value.inMilliseconds,
          inInclusiveRange(to - 110, to + 700),
          reason: type,
        );
      }
      await player.close();
    }
  });

  test('plays faster', () async {
    for (final speed in [1.5, 2.0]) {
      final player = await ready(source('audio/ogg'));
      await player.setSpeed(speed);
      await player.play();
      await until(() => player.position.value > Duration.zero);
      final start = player.position.value;
      final watch = Stopwatch()..start();
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      final moved = player.position.value - start;
      expect(
        moved.inMilliseconds / watch.elapsedMilliseconds,
        closeTo(speed, 0.4),
      );
      await player.close();
    }
  });

  test('finds the first picture, also of a turned video', () async {
    // Red on the left and blue on the right; turned, blue is on top.
    final straight = (await app.firstPicture(source('video/mp4')))!;
    expect((straight.width, straight.height), (160, 120));
    final pixels = (await straight.toByteData())!;
    void isRed(int color) {
      expect(color >> 24 & 255, greaterThan(200));
      expect(color >> 8 & 255, lessThan(60));
    }

    void isBlue(int color) {
      expect(color >> 24 & 255, lessThan(60));
      expect(color >> 8 & 255, greaterThan(200));
    }

    isRed(pixels.getUint32(0));
    isBlue(pixels.getUint32(4 * 159));
    straight.dispose();

    final player = await ready(source('video/mp4', turnedFile));
    expect(player.size, const Size(120, 160));
    final turned = (await app.firstPicture(
      source('video/mp4', turnedFile),
      longest: 80,
    ))!;
    expect((turned.width, turned.height), (60, 80));
    final small = (await turned.toByteData())!;
    isBlue(small.getUint32(0));
    isRed(small.getUint32(4 * 60 * 79));
    turned.dispose();
    expect(await app.firstPicture(source('audio/mpeg')), isNull);
  });

  test('plays samples where the system has no Ogg', () async {
    final file = await VoiceFile.open(source('audio/ogg'));
    addTearDown(file.close);
    final player = await ready(file.asWav);
    expect(player.duration, length);
    await player.seek(const Duration(seconds: 2));
    await player.play();
    await until(() => player.hasEnded);
  });

  testWidgets('sound goes on without its widget', (tester) async {
    final player = await ready(source('video/mp4'));
    await tester.pumpWidget(Center(child: MediaPicture(player)));
    await player.play();
    await until(() => player.position.value > Duration.zero);
    await tester.pumpWidget(const SizedBox());
    final before = player.position.value;
    await until(
      () => player.position.value > before + const Duration(seconds: 1),
    );
  });

  test('waits for a slow source', () async {
    for (final type in ['audio/ogg', 'video/mp4']) {
      final bytes = files[type]!;
      final player = await ready(
        MediaSource(
          length: bytes.length,
          type: type,
          read: (start, length) async {
            await Future<void>.delayed(const Duration(milliseconds: 500));
            return Uint8List.sublistView(bytes, start, start + length);
          },
        ),
      );
      await player.play();
      await until(
        () => player.hasEnded,
        limit: const Duration(seconds: 20),
        reason: type,
      );
    }
  });

  test('says that a source fails', () async {
    final player = app.open(
      MediaSource(
        length: 50000,
        type: 'video/mp4',
        read: (_, _) async => throw const FileSystemException('gone'),
      ),
      isMuted: true,
    );
    await player.opened;
    expect(player.problem, PlayerProblem.unreadable);
  });

  test('closes at once while reads are pending', () async {
    var reads = 0;
    final players = [
      for (var i = 0; i < 5; i++)
        app.open(
          MediaSource(
            length: 50000,
            type: i.isEven ? 'video/mp4' : 'audio/ogg',
            read: (_, _) {
              reads++;
              return Completer<Uint8List>().future;
            },
          ),
          isMuted: true,
        ),
    ];
    await until(() => reads >= players.length);
    final watch = Stopwatch()..start();
    await app.closeAll();
    // Below the limit at which it stops waiting for the system.
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 1400)));
    expect(players.map((p) => p.phase), everyElement(PlayerPhase.closed));
  });

  test('opens and closes many times', () async {
    final types = ['audio/ogg', 'video/mp4', 'audio/mp4', 'audio/mpeg'];
    Future<void> round(int i) async {
      final player = app.open(source(types[i % 4]), isMuted: true);
      // Some are closed before they are ready, some while they play.
      if (i % 3 > 0) await player.opened;
      expect(player.problem, isNull);
      if (i % 3 > 1) await player.play();
      await player.close();
    }

    for (var i = 0; i < 40; i++) {
      await round(i);
    }
    final before = ProcessInfo.currentRss;
    for (var i = 0; i < 160; i++) {
      await round(i);
    }
    final grown = (ProcessInfo.currentRss - before) / 1000000;
    debugPrint('200 players, memory grew by ${grown.round()} MB');
    expect(grown, lessThan(100));
  });

  test('damaged files end in an answer', () async {
    final random = Random(5);
    final types = files.keys.toList();
    final answers = <String, int>{};
    var slowest = Duration.zero;
    for (var i = 0; i < 80; i++) {
      final type = types[i % types.length];
      var bytes = Uint8List.fromList(files[type]!);
      switch (i % 4) {
        case 0:
          bytes = bytes.sublist(0, 1 + random.nextInt(bytes.length - 1));
        case 1:
          bytes = Uint8List.fromList(
            List.generate(1 + random.nextInt(9000), (_) => random.nextInt(256)),
          );
        case final kind:
          final range = kind == 2 ? 600 : bytes.length;
          for (var n = 0; n < 1 + random.nextInt(60); n++) {
            bytes[random.nextInt(range)] = random.nextInt(256);
          }
      }
      final watch = Stopwatch()..start();
      final player = app.open(source(type, bytes), isMuted: true);
      await player.opened;
      if (watch.elapsed > slowest) slowest = watch.elapsed;
      if (player.phase == PlayerPhase.ready) {
        await player.play();
        await player.seek(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final answer = player.problem?.name ?? 'plays';
      answers.update(answer, (n) => n + 1, ifAbsent: () => 1);
      await player.close();
    }
    debugPrint('damaged: $answers, slowest ${slowest.inMilliseconds} ms');
    expect(slowest, lessThan(const Duration(seconds: 7)));
    // Still in order afterwards.
    await ready(source('video/mp4'));
  });

  test('writes no file and opens no port', () async {
    // The watch itself works.
    final check = OpenFiles();
    final written = File('${Directory.systemTemp.path}/written-by-test');
    final open = written.openSync(mode: FileMode.write);
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    check.stop();
    open.closeSync();
    written.deleteSync();
    final port = server.port;
    await server.close();
    expect(check.found, contains(endsWith('written-by-test')));
    expect(check.found, contains('port $port'));

    // What the first start of a player leaves, such as compiled shaders.
    await (await ready(source('video/mp4'))).close();
    final watched = OpenFiles();
    for (final type in files.keys) {
      if (type == 'video/webm' && isApple) continue;
      final player = await ready(source(type));
      await player.play();
      await until(() => player.hasEnded);
      await player.close();
    }
    await app.firstPicture(source('video/mp4'));
    await app.waveform(source('audio/ogg'));
    watched.stop();
    debugPrint('looked ${watched.looks} times, opened: ${watched.found}');
    expect(watched.looks, greaterThan(200));
    expect(watched.found.where((name) => name.startsWith('port')), isEmpty);

    final pieces = [
      Uint8List.fromList('MARKER-7f3a91c2'.codeUnits),
      for (final bytes in files.values)
        Uint8List.sublistView(bytes, bytes.length ~/ 2, bytes.length ~/ 2 + 48),
    ];
    final home = Platform.environment['HOME'];
    final folders = [
      Directory.systemTemp,
      if (Platform.isLinux) ...[
        Directory('/tmp'),
        Directory('/dev/shm'),
        Directory('$home/.cache'),
        Directory('$home/.local'),
      ] else ...[
        // The container of the app, as it has no other place.
        Directory('$home/Library/Caches'),
        Directory('$home/Library/Application Support'),
        Directory('$home/Library/Saved Application State'),
        Directory('$home/tmp'),
      ],
    ];
    // The search itself works.
    final planted = File('${Directory.systemTemp.path}/planted-by-test')
      ..writeAsBytesSync([1, 2, 3, ...pieces.last, 4]);
    addTearDown(planted.deleteSync);
    final found = filesWith(pieces, folders);
    expect(found, contains(endsWith('planted-by-test')));
    expect(found.where((path) => !path.endsWith('planted-by-test')), isEmpty);
    // And none of those that were open and are still there.
    for (final name in watched.found) {
      final file = File(name.substring('file '.length));
      if (!file.existsSync()) continue;
      expect(filesWith(pieces, [file.parent]), everyElement(endsWith('test')));
    }
  });
}
