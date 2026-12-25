// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The real players of the system with generated files, without a sound.
// `sh tool/test_player.sh` also checks that no file is written and no port
// opened; to look at one test alone:
//   cd app && flutter test integration_test/player_test.dart -d macos
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_player/app_player.dart';
import 'package:app_player/src/opus/ogg_opus.dart';
import 'package:app_player/src/voice/voice_file.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/files_with.dart';
import 'support/generated_voice.dart';
import 'support/leading_away.dart';
import 'support/media.g.dart';
import 'support/test_stage.dart';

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
  // Every frame is drawn, as in the real app. Otherwise the binding of the tests
  // skips those that no test waits for, and it can lose the next one: see 'a
  // frame that is waited for comes'.
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final stage = TestStage(binding);
  final test = stage.test;
  late AppPlayer app;
  setUp(() => app = AppPlayer());
  tearDown(() => app.closeAll());

  Future<MediaPlayer> ready(MediaSource source) async {
    final player = app.open(source, isMuted: true);
    await player.opened;
    expect(player.problem, isNull, reason: source.type);
    stage.shows(player);
    return player;
  }

  Future<void> until(
    bool Function() isDone, {
    Duration limit = const Duration(seconds: 10),
    String reason = '',
    MediaPlayer? player,
  }) async {
    final watch = Stopwatch()..start();
    while (!isDone()) {
      if (watch.elapsed > limit) {
        final state = player == null
            ? ''
            : ', ${player.phase.name}, ${player.problem}, plays: '
                  '${player.isPlaying}, waits: ${player.isBuffering}, ended: '
                  '${player.hasEnded}';
        fail('too slow: $reason$state');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// A generated voice message that was paused, heard and continued.
  Future<VoiceRecording> recorded() async {
    final recorder = AppPlayer(microphone: GeneratedVoice.new).record();
    await recorder.start();
    // By what was recorded, because a busy computer lets the voice stumble.
    const piece = Duration(milliseconds: 500);
    await until(() => recorder.duration >= piece, reason: 'the first half');
    await recorder.pause();
    final soFar = await recorder.soFar();
    final player = await ready(source('audio/ogg', soFar!.bytes));
    await player.play();
    await until(() => player.hasEnded);
    await player.close();
    await recorder.resume();
    await until(
      () => recorder.duration >= soFar.duration + piece,
      reason: 'the second half',
    );
    final result = (await recorder.stop())!;
    expect(result.duration, greaterThan(soFar.duration));
    return result;
  }

  test('what is recorded is played, in memory only', () async {
    final spoken = await recorded();
    final player = await ready(source('audio/ogg', spoken.bytes));
    await player.play();
    await until(() => player.hasEnded);
    expect(player.duration, isNotNull);
  });

  test('the sound goes off and on again', () async {
    for (final type in ['audio/mp4', 'video/mp4']) {
      // Off from its beginning, so that nobody hears it.
      final player = app.open(source(type));
      await player.setMuted(isMuted: true);
      await player.opened;
      await player.play();
      await until(() => player.position.value > Duration.zero);
      expect(player.isMuted, isTrue);
      await player.pause();
      await player.setMuted(isMuted: false);
      expect(player.isMuted, isFalse);
      expect(player.problem, isNull);
      await player.close();
    }
  });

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
          player: player,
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

  // Apple's player sometimes does not say that a paused film has arrived. On a
  // slow Mac that was one jump of sixty, so once is not enough to see it.
  test('a paused film jumps many times', () async {
    for (var i = 0; i < 30; i++) {
      final player = await ready(source('video/mp4'));
      for (final to in [2000, 500, 1500]) {
        await player.seek(Duration(milliseconds: to));
        expect(player.problem, isNull, reason: 'film $i at $to');
        await player.play();
        await until(
          () => player.position.value.inMilliseconds != to,
          reason: 'film $i at $to',
          player: player,
        );
        await player.pause();
      }
      await player.close();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  // On a slow Mac the pause arrived after the second play, as if the system had
  // paused it.
  test('goes on when it is paused and played at once', () async {
    final player = await ready(source('video/mp4'));
    for (var i = 0; i < 20; i++) {
      final to = Duration(milliseconds: [2000, 500, 1500][i % 3]);
      unawaited(player.play());
      unawaited(player.pause());
      unawaited(player.seek(to));
      await player.play();
      await until(
        () => player.position.value != to,
        reason: 'round $i',
        player: player,
      );
      expect(player.isPlaying, isTrue, reason: 'round $i');
      await player.pause();
    }
  }, timeout: const Timeout(Duration(minutes: 1)));

  // A busy computer tells places late, and its sound can stand still for a
  // moment. So this does not measure once, but says for every two places how
  // fast it was at least and at most in between, whatever was late.
  test('plays faster', () async {
    const long = Duration(seconds: 16);
    final tone = OggOpusWriter()..add(Int16List(long.inSeconds * 48000));
    final bytes = tone.finish();
    for (final (speed, above, below) in [
      (1.5, 1.25, 1.75),
      (2.0, 1.75, 2.25),
    ]) {
      final player = await ready(source('audio/ogg', bytes));
      await player.setSpeed(speed);
      final watch = Stopwatch()..start();
      // A place is asked for after the one before has come.
      final places = <({int asked, int told, int place})>[];
      var last = 0;
      player.position.addListener(() {
        final now = watch.elapsedMilliseconds;
        final place = player.position.value.inMilliseconds;
        places.add((asked: last, told: now, place: place));
        last = now;
      });
      var least = 0.0;
      var most = double.infinity;
      await player.play();
      await until(() {
        if (places.length < 2) return false;
        final end = places.last;
        for (final start in places) {
          final moved = end.place - start.place;
          if (moved <= 0) continue;
          least = max(least, moved / (end.told - start.asked));
          final shortest = end.asked - start.told;
          if (shortest > 0) most = min(most, moved / shortest);
        }
        return least > above && most < below || player.hasEnded;
      }, limit: const Duration(seconds: 20));
      expect(least, greaterThan(above), reason: 'at least, of $speed');
      expect(most, lessThan(below), reason: 'at most, of $speed');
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

  test('makes the picture small before it hands it over', () async {
    final player = MediaPlayer.create(
      source('video/mp4'),
      isMuted: true,
      longest: 80,
      onPlay: (_) {},
      onClosed: (_) {},
    );
    addTearDown(player.close);
    await player.opened;
    Map<Object?, Object?>? picture;
    final watch = Stopwatch()..start();
    while (picture == null && watch.elapsed < const Duration(seconds: 5)) {
      picture = await player.picture();
    }
    expect((picture!['width'], picture['height']), (80, 60));
  });

  /// [bytes] with every size of 9600 x 9600 replaced by 160 x 160, as far as
  /// the file says it outside of its pictures.
  Uint8List lying(Uint8List bytes) {
    final result = Uint8List.fromList(bytes);
    var changed = 0;
    for (var i = 0; i + 4 <= bytes.length; i++) {
      final isMp4 = listEquals(bytes.sublist(i, i + 4), [37, 128, 37, 128]);
      final isWebm =
          i < 1000 &&
          (bytes[i] == 0xb0 || bytes[i] == 0xba) &&
          listEquals(bytes.sublist(i + 1, i + 4), [0x82, 37, 128]);
      if (isMp4) result.setAll(i, [0, 160, 0, 160]);
      if (isWebm) result.setAll(i + 2, [0, 160]);
      if (isMp4 || isWebm) changed++;
    }
    expect(changed, greaterThan(0));
    return result;
  }

  /// Tells how many MB more than now the app has needed at most since.
  int Function() watchMemory() {
    stage.onlyNames();
    if (Platform.isLinux) {
      // Forgets what earlier tests needed.
      // It may only be written, and the usual mode asks to read it too.
      File('/proc/self/clear_refs')
          .writeAsStringSync('5', mode: FileMode.writeOnly);
    }
    final before = ProcessInfo.maxRss;
    return () => (ProcessInfo.maxRss - before) ~/ 1000000;
  }

  test('refuses a picture that would take gigabytes', () async {
    final grown = watchMemory();
    for (final (name, type, bytes) in [
      ('large mp4', 'video/mp4', largeMp4File),
      ('large webm', 'video/webm', largeWebmFile),
      ('lying webm', 'video/webm', lying(largeWebmFile)),
      ('large mp4 of many pictures', 'video/mp4', manyMp4File),
      ('lying mp4 of many pictures', 'video/mp4', lying(manyMp4File)),
    ]) {
      final player = app.open(source(type, bytes), isMuted: true);
      await player.opened;
      await until(() => player.problem != null, reason: name);
      expect(player.problem, PlayerProblem.unsupported, reason: name);
      expect(player.hasPicture, isFalse, reason: name);
      final watch = Stopwatch()..start();
      await player.close();
      // The system was really done, not given up.
      expect(watch.elapsedMilliseconds, lessThan(1400), reason: name);
      expect(await app.firstPicture(source(type, bytes)), isNull, reason: name);
      debugPrint('$name: at most ${grown()} MB more');
    }
    debugPrint('refused pictures: at most ${grown()} MB more');
    expect(grown(), lessThan(300));
    await ready(source('video/mp4'));
  });

  test('refuses pictures that become large later', () async {
    final grown = watchMemory();
    // Small ones for a second, so it is ready and has a first picture.
    final picture = (await app.firstPicture(
      source('video/mp4', laterMp4File),
    ))!;
    expect((picture.width, picture.height), (160, 120));
    picture.dispose();
    final player = await ready(source('video/mp4', laterMp4File));
    await player.play();
    await until(() => player.problem != null || player.hasEnded);
    if (!isApple) expect(player.problem, PlayerProblem.unsupported);
    await player.close();
    debugPrint('large later: at most ${grown()} MB more');
    expect(grown(), lessThan(300));
  });

  test('many large films at once take no more than two', () async {
    // Each picture has an allowed size, but the decoder must keep sixteen.
    final grown = watchMemory();
    final pictures = await Future.wait([
      for (var i = 0; i < 8; i++)
        app.firstPicture(source('video/mp4', keepingMp4File)),
      for (var i = 0; i < 8; i++)
        app.firstPicture(source('video/mp4', lying(manyMp4File))),
      app.firstPicture(source('video/mp4')),
    ]);
    // An ordinary one among them still gets its picture.
    expect(pictures.last, isNotNull);
    for (final picture in pictures) {
      picture?.dispose();
    }
    debugPrint('films at once: at most ${grown()} MB more');
    expect(grown(), lessThan(1600));
  });

  test('refuses sound at a rate that makes no sense', () async {
    // Apple's player has limits of its own.
    if (isApple) return;
    Uint8List sound(int rate) {
      final data = ByteData(44 + 12000)
        ..setUint32(4, 36 + 12000, Endian.little)
        ..setUint32(16, 16, Endian.little)
        ..setUint16(20, 1, Endian.little)
        ..setUint16(22, 1, Endian.little)
        ..setUint32(24, rate, Endian.little)
        ..setUint32(28, rate * 2, Endian.little)
        ..setUint16(32, 2, Endian.little)
        ..setUint16(34, 16, Endian.little)
        ..setUint32(40, 12000, Endian.little);
      return data.buffer.asUint8List()
        ..setAll(0, 'RIFF'.codeUnits)
        ..setAll(8, 'WAVEfmt '.codeUnits)
        ..setAll(36, 'data'.codeUnits);
    }

    final usual = await ready(source('audio/wav', sound(8000)));
    expect(usual.duration, const Duration(milliseconds: 750));
    for (final rate in [1, 20, 1000000]) {
      final player = app.open(source('audio/wav', sound(rate)), isMuted: true);
      await player.setSpeed(1.5);
      await player.opened;
      await until(() => player.problem != null, reason: '$rate');
      expect(player.problem, PlayerProblem.unsupported, reason: '$rate');
      await player.close();
    }
  });

  test('a file cannot lead to another place', () async {
    final asked = <String>[];
    // Not any free one: tool/check_writes.py has to know it.
    final port = 40000 + Random().nextInt(20000);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    addTearDown(() => server.close(force: true));
    debugPrint('the test listens on port $port');
    server.listen((request) {
      asked.add(request.uri.path);
      request.response.add(mp4File);
      unawaited(request.response.close());
    });
    // The listener works, and whoever watches the connections sees this one.
    final client = HttpClient();
    final own = await client.get('127.0.0.1', port, '/own');
    await (await own.close()).drain<void>();
    client.close(force: true);
    expect(asked, ['/own']);

    final other = File('${Directory.systemTemp.path}/planted-by-test.mp4')
      ..writeAsBytesSync(mp4File);
    addTearDown(other.deleteSync);
    final web = 'http://127.0.0.1:$port/video.mp4';
    for (final MapEntry(key: name, value: bytes) in {
      ...filesLeadingTo(web),
      ...filesLeadingTo('${other.uri}'),
      'itself': referenceMovie('appsrc://'),
    }.entries) {
      for (final type in ['video/mp4', 'video/quicktime', 'audio/mp4']) {
        final player = app.open(source(type, bytes), isMuted: true);
        await player.opened;
        await player.play();
        await until(
          () => player.problem != null || asked.length > 1,
          reason: '$name as $type',
        );
        expect(asked, ['/own'], reason: '$name as $type');
        expect(player.hasPicture, isFalse);
        await player.close();
      }
      expect(await app.firstPicture(source('video/mp4', bytes)), isNull);
    }
    expect(asked, ['/own']);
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

  // Between the two halves of a frame the engine runs what is due. A test that
  // asks for a frame just there got the skipped one, nobody asked the engine
  // for another, and the next pumpWidget waited for ever.
  testWidgets('a frame that is waited for comes', (tester) async {
    // While the window is not to be seen yet, scheduleFrame does nothing.
    tester.binding
      ..ensureFrameCallbacksRegistered()
      ..scheduleFrame();
    final dispatcher = tester.binding.platformDispatcher;
    final begin = dispatcher.onBeginFrame!;
    final between = Completer<void>();
    dispatcher.onBeginFrame = (time) {
      dispatcher.onBeginFrame = begin;
      begin(time);
      scheduleMicrotask(
        () => between.complete(tester.pumpWidget(const Center())),
      );
    };
    await between.future;
    expect(find.byType(Center), findsOneWidget);
    await tester
        .pumpWidget(const SizedBox())
        .timeout(
          const Duration(seconds: 10),
          onTimeout: () => fail('the frame did not come'),
        );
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
      // For tool/test_player.sh, which tells the last one if the app is gone.
      debugPrintSynchronously(
        'CASE damaged file $i: $type, '
        '${['cut', 'random', 'bytes changed at the start', 'bytes changed anywhere'][i % 4]}',
      );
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

  test('many videos that break off, several at a time', () async {
    // Closing while the system's player still works on a damaged file is the
    // hardest moment for it, and a fault there takes the whole app with it.
    final random = Random(7);
    final answers = <String, int>{};
    var next = 0;
    Future<void> playSome() async {
      while (next < 300) {
        final i = next++;
        final type = i.isEven ? 'video/webm' : 'video/mp4';
        final whole = files[type]!;
        final length = 1 + random.nextInt(whole.length - 1);
        debugPrintSynchronously(
          'CASE cut video $i: $type, $length of ${whole.length} bytes',
        );
        final player = app.open(
          source(type, whole.sublist(0, length)),
          isMuted: true,
        );
        await player.opened;
        if (player.phase == PlayerPhase.ready) {
          await player.play();
          await player.seek(const Duration(seconds: 1));
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        final answer = player.problem?.name ?? 'plays';
        answers.update(answer, (n) => n + 1, ifAbsent: () => 1);
        await player.close();
      }
    }

    await Future.wait([for (var i = 0; i < 8; i++) playSome()]);
    debugPrint('cut: $answers');
    await ready(source('video/mp4'));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('leaves nothing on the disk', () async {
    // Only what is left afterwards. Files that are gone again, and ports, are
    // found by tool/test_player.sh.
    for (final type in files.keys) {
      if (type == 'video/webm' && isApple) continue;
      final player = await ready(source(type));
      await player.play();
      await until(() => player.hasEnded);
      await player.close();
    }
    await app.firstPicture(source('video/mp4'));
    await app.waveform(source('audio/ogg'));
    final spoken = await recorded();

    final pieces = [
      Uint8List.sublistView(
        spoken.bytes,
        spoken.bytes.length ~/ 2,
        spoken.bytes.length ~/ 2 + 48,
      ),
      Uint8List.fromList('MARKER-7f3a91c2'.codeUnits),
      for (final bytes in files.values)
        Uint8List.sublistView(bytes, bytes.length ~/ 2, bytes.length ~/ 2 + 48),
    ];
    final folders = writableFolders();
    // The search itself works.
    final planted = File('${Directory.systemTemp.path}/planted-by-test')
      ..writeAsBytesSync([1, 2, 3, ...pieces.last, 4]);
    addTearDown(planted.deleteSync);
    final found = filesWith(pieces, folders);
    expect(found, contains(endsWith('planted-by-test')));
    expect(found.where((path) => !path.endsWith('planted-by-test')), isEmpty);
  });
}
