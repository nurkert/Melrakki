// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The Dart side against a system that is played by the test.
import 'dart:async';

import 'package:app_player/app_player.dart';
import 'package:app_player/src/player_channel.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/microphone.dart';
import 'support/sounds.dart';

/// Answers like the native side of the plugin.
final class FakeSystem {
  FakeSystem({this.readsOgg = true}) {
    PlayerChannel.forget();
    _messenger.setMockMethodCallHandler(_channel, _handle);
  }

  static const _channel = MethodChannel('app/player');
  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final bool readsOgg;
  final calls = <String>[];
  final opened = <Map<Object?, Object?>>[];

  /// By the ID of the player, in milliseconds.
  int position = 0;

  /// Calls that are never answered.
  final hanging = <String>{};

  /// Calls that are answered when the test says so.
  final held = <String, Completer<void>>{};
  Object? picture;

  Future<Object?> _handle(MethodCall call) async {
    final values = call.arguments as Map<Object?, Object?>?;
    final id = values?['id'];
    if (call.method != 'position') {
      calls.add(
        [call.method, ?id, ?values?['ms'], ?values?['value']].join(' '),
      );
    }
    if (hanging.contains(call.method)) return Completer<Object?>().future;
    await held[call.method]?.future;
    switch (call.method) {
      case 'reset':
        return readsOgg;
      case 'open':
        opened.add(values!);
        return 100 + (id! as int);
      case 'position':
        return position;
      case 'picture':
        return picture;
      default:
        return null;
    }
  }

  Future<Object?> tell(
    int id,
    String event, [
    Map<String, Object?> values = const {},
  ]) async {
    final answer = Completer<ByteData?>();
    unawaited(
      _messenger.handlePlatformMessage(
        _channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(event, {'id': id, ...values}),
        ),
        answer.complete,
      ),
    );
    final data = await answer.future;
    return data == null
        ? null
        : const StandardMethodCodec().decodeEnvelope(data);
  }

  Future<void> ready(
    int id, {
    int ms = 10000,
    int width = 0,
    int height = 0,
    int turns = 0,
  }) => tell(id, 'ready', {
    'ms': ms,
    'width': width,
    'height': height,
    'turns': turns,
  });
}

MediaSource memory([String type = 'audio/mpeg', int length = 1000]) =>
    MediaSource.memory(Uint8List(length), type: type);

int idOf(MediaPlayer player) => player.textureId! - 100;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSystem system;
  late AppPlayer app;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    system = FakeSystem();
    app = AppPlayer();
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
  });

  Future<MediaPlayer> opened([MediaSource? source, int? ms]) async {
    final player = app.open(source ?? memory());
    await pumpEventQueue();
    await system.ready(idOf(player), ms: ms ?? 10000);
    return player;
  }

  /// Lets [seconds] pass, also for the channel.
  void pass(FakeAsync async, double seconds) =>
      async.elapse(Duration(milliseconds: (seconds * 1000).round()));

  test('sound can go and come back while it plays', () async {
    final loud = await opened();
    final film = await opened(memory('video/mp4'));
    await loud.play();
    await film.setMuted(isMuted: true);
    await film.play();
    expect(loud.isPlaying, isTrue, reason: 'it hears nothing of the film');
    await film.setMuted(isMuted: false);
    expect(film.isMuted, isFalse);
    expect(loud.isPlaying, isFalse);
    expect(system.calls.where((c) => c.startsWith('mute')), [
      'mute ${idOf(film)} true',
      'mute ${idOf(film)} false',
    ]);
    final preview = app.open(memory('video/mp4'), isMuted: true);
    expect(() => preview.setMuted(isMuted: false), throwsStateError);
  });

  test(
    'is silent from the start if that was said before it was open',
    () async {
      final film = app.open(memory('video/mp4'));
      unawaited(film.setMuted(isMuted: true));
      unawaited(film.play());
      await pumpEventQueue();
      expect(
        system.calls,
        containsAllInOrder(['mute ${idOf(film)} true', 'play ${idOf(film)}']),
      );
    },
  );

  test('opens, plays, pauses and closes', () async {
    final player = app.open(memory());
    expect(player.phase, PlayerPhase.opening);
    await pumpEventQueue();
    expect(system.opened.single, {
      'id': idOf(player),
      'length': 1000,
      'type': 'audio/mpeg',
      'muted': false,
      'largestSide': 8192,
      'mostPixels': 40000000,
    });
    await system.ready(idOf(player));
    await player.opened;
    expect(player.phase, PlayerPhase.ready);
    expect(player.duration, const Duration(seconds: 10));
    await player.play();
    expect(player.isPlaying, isTrue);
    await player.pause();
    expect(player.isPlaying, isFalse);
    final id = idOf(player);
    await player.close();
    expect(player.phase, PlayerPhase.closed);
    expect(player.textureId, isNull);
    expect(system.calls, [
      'reset',
      'open $id',
      'play $id',
      'pause $id',
      'close $id',
    ]);
    await player.close();
    await player.play();
    expect(system.calls, hasLength(5));
  });

  test('what is pressed before it is open counts', () async {
    final player = app.open(memory());
    await player.setSpeed(1.5);
    await player.play();
    await pumpEventQueue();
    final id = idOf(player);
    expect(system.calls, ['reset', 'open $id', 'speed $id 1.5', 'play $id']);
    expect(() => player.setSpeed(3), throwsArgumentError);
    await player.close();
  });

  test('gives exactly the bytes that are asked for', () async {
    final bytes = Uint8List.fromList(List.generate(200, (i) => i));
    final player = app.open(MediaSource.memory(bytes, type: 'audio/mpeg'));
    await pumpEventQueue();
    final id = idOf(player);
    expect(
      await system.tell(id, 'read', {'start': 10, 'length': 20}),
      bytes.sublist(10, 30),
    );
    expect(
      await system.tell(id, 'read', {'start': 190, 'length': 20}),
      hasLength(10),
    );
    await player.close();
    expect(await system.tell(id, 'read', {'start': 0, 'length': 1}), isNull);
  });

  test('a source that fails says so and tells nothing', () async {
    final player = app.open(
      MediaSource(
        length: 10,
        type: 'audio/mpeg',
        read: (_, _) async => throw StateError('the name of a file'),
      ),
    );
    await pumpEventQueue();
    final id = idOf(player);
    expect(await system.tell(id, 'read', {'start': 0, 'length': 5}), isNull);
    expect(player.phase, PlayerPhase.failed);
    expect(player.problem, PlayerProblem.unreadable);
    await pumpEventQueue();
    expect(system.calls.last, 'close $id');
  });

  test('closing while a read is pending drops the answer', () async {
    final answer = Completer<Uint8List>();
    final player = app.open(
      MediaSource(
        length: 10,
        type: 'audio/mpeg',
        read: (_, _) => answer.future,
      ),
    );
    await pumpEventQueue();
    final read = system.tell(idOf(player), 'read', {'start': 0, 'length': 5});
    await player.close();
    answer.complete(Uint8List(5));
    expect(await read, isNull);
    expect(player.phase, PlayerPhase.closed);
    expect(player.problem, isNull);
  });

  test('says why a file does not play', () async {
    Future<PlayerProblem?> after(String type, String? reason) async {
      final player = app.open(memory(type));
      await pumpEventQueue();
      await system.tell(idOf(player), 'failed', {'reason': ?reason});
      expect(player.phase, PlayerPhase.failed);
      return player.problem;
    }

    const unsupported = PlayerProblem.unsupported;
    const damaged = PlayerProblem.damaged;
    expect(await after('video/mp4', 'unsupported'), unsupported);
    expect(await after('video/webm', 'unrecognized'), unsupported);
    expect(await after('video/mp4', 'unrecognized'), damaged);
    expect(await after('video/mp4', 'damaged'), damaged);
    expect(await after('video/mp4', null), damaged);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(await after('video/webm', 'unrecognized'), damaged);
    final empty = app.open(memory('audio/mpeg', 0));
    await empty.opened;
    expect(empty.problem, damaged);
  });

  test('says that Windows is not there yet', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(app.isAvailable, isFalse);
    final player = app.open(memory());
    await player.opened;
    expect(player.problem, PlayerProblem.notAvailable);
    expect(system.calls, isEmpty);
    expect(await app.firstPicture(memory('video/mp4')), isNull);
  });

  test('tells also of a failure that it knows at once', () async {
    for (final (platform, length, problem) in [
      (TargetPlatform.windows, 1000, PlayerProblem.notAvailable),
      (TargetPlatform.macOS, 0, PlayerProblem.damaged),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final heard = <PlayerProblem?>[];
      final player = app.open(memory('audio/mpeg', length));
      player.addListener(() => heard.add(player.problem));
      unawaited(player.play());
      await player.opened;
      expect(heard.last, problem);
      expect(player.isPlaying, isFalse);
    }
  });

  test('gives up on a file that never loads, but not on a slow source', () {
    fakeAsync((async) {
      final slow = Completer<Uint8List>();
      final player = app.open(
        MediaSource(length: 10, type: 'video/mp4', read: (_, _) => slow.future),
      );
      pass(async, 1);
      unawaited(system.tell(idOf(player), 'read', {'start': 0, 'length': 5}));
      pass(async, 60);
      expect(player.phase, PlayerPhase.opening);
      slow.complete(Uint8List(5));
      pass(async, 3.9);
      expect(player.phase, PlayerPhase.opening);
      pass(async, 0.2);
      expect(player.problem, PlayerProblem.gaveUp);
    });
  });

  test('follows the position, and notices when it stands still', () {
    fakeAsync((async) {
      final player = app.open(memory());
      pass(async, 0.1);
      unawaited(system.ready(idOf(player)));
      unawaited(player.play());
      for (var i = 0; i < 10; i++) {
        system.position += 100;
        pass(async, 0.1);
      }
      expect(player.position.value.inMilliseconds, closeTo(1000, 100));
      expect(player.isBuffering, isFalse);
      pass(async, 0.6);
      expect(player.isBuffering, isTrue);
      system.position += 100;
      pass(async, 0.2);
      expect(player.isBuffering, isFalse);
      pass(async, 5);
      expect(player.problem, PlayerProblem.gaveUp);
    });
  });

  test('a player that does not answer is given up as well', () {
    fakeAsync((async) {
      system.hanging.add('position');
      final player = app.open(memory());
      pass(async, 0.1);
      unawaited(system.ready(idOf(player)));
      unawaited(player.play());
      pass(async, 5);
      expect(player.problem, PlayerProblem.gaveUp);
    });
  });

  test('a jump that never arrives is given up', () {
    fakeAsync((async) {
      system.hanging.add('seek');
      final player = app.open(memory());
      pass(async, 0.1);
      unawaited(system.ready(idOf(player)));
      pass(async, 0.1);
      var isDone = false;
      unawaited(
        player.seek(const Duration(seconds: 3)).then((_) => isDone = true),
      );
      pass(async, 5);
      expect(isDone, isTrue);
      expect(player.problem, PlayerProblem.gaveUp);
    });
  });

  test('of many jumps only the last one is carried out', () async {
    final player = await opened();
    final id = idOf(player);
    system.calls.clear();
    final first = system.held['seek'] = Completer<void>();
    final jumps = [
      for (var i = 1; i <= 5; i++) player.seek(Duration(seconds: i)),
    ];
    expect(player.position.value, const Duration(seconds: 5));
    first.complete();
    await Future.wait(jumps);
    expect(system.calls, ['seek $id 1000', 'seek $id 5000']);
    await player.seek(const Duration(seconds: 99));
    expect(system.calls.last, 'seek $id 10000');
    await player.seek(const Duration(seconds: -1));
    expect(system.calls.last, 'seek $id 0');
    await player.close();
  });

  test('begins again after the end', () async {
    final player = await opened();
    final id = idOf(player);
    await player.play();
    await system.tell(id, 'ended');
    expect(player.hasEnded, isTrue);
    expect(player.isPlaying, isFalse);
    expect(player.position.value, player.duration);
    system.calls.clear();
    await player.play();
    expect(player.hasEnded, isFalse);
    expect(system.calls, ['seek $id 0', 'play $id']);
    await player.close();
  });

  test('the system can pause it, and a length can be unknown', () async {
    final player = await opened(null, -1);
    expect(player.duration, isNull);
    await player.play();
    await system.tell(idOf(player), 'paused');
    expect(player.isPlaying, isFalse);
    await player.close();
  });

  test('only one is heard at a time', () async {
    final first = await opened();
    final second = await opened();
    final muted = app.open(memory('video/mp4'), isMuted: true);
    await first.play();
    await muted.play();
    expect(first.isPlaying, isTrue);
    await second.play();
    expect(first.isPlaying, isFalse);
    expect(second.isPlaying, isTrue);
    app.record();
    expect(second.isPlaying, isFalse);
    await app.closeAll();
  });

  test('nothing plays into a recording, in any order', () async {
    final permission = Completer<void>();
    final app = AppPlayer(
      microphone: () => FakeMicrophone(starting: permission.future),
    );
    final player = app.open(memory());
    await pumpEventQueue();
    await system.ready(idOf(player));
    final recorder = app.record();
    final started = recorder.start();
    // While the microphone is not ready yet.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await player.play();
    expect(player.isPlaying, isTrue);
    permission.complete();
    await started;
    expect(recorder.phase, RecorderPhase.recording);
    expect(player.isPlaying, isFalse);

    await player.play();
    expect(recorder.phase, RecorderPhase.paused);
    expect(player.isPlaying, isTrue);
    await recorder.resume();
    expect(recorder.phase, RecorderPhase.recording);
    expect(player.isPlaying, isFalse);
    await app.closeAll();
  });

  test('closeAll ends a hostile voice message as well', () async {
    system = FakeSystem(readsOgg: false);
    final file = standingStill(voiceFile(tone(const Duration(minutes: 5))));
    final voice = MediaSource.memory(file, type: 'audio/ogg');
    final bars = app.waveform(voice);
    final player = app.open(voice);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final watch = Stopwatch()..start();
    await app.closeAll();
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 1500)));
    expect(player.phase, PlayerPhase.closed);
    expect(await bars, isNull);
  });

  test('closeAll ends everything, for good', () async {
    final players = [for (var i = 0; i < 3; i++) await opened()];
    final late = app.open(memory());
    await app.closeAll();
    for (final player in [...players, late]) {
      expect(player.phase, PlayerPhase.closed);
    }
    // The last one had not even begun.
    int count(String call) =>
        system.calls.where((c) => c.startsWith(call)).length;
    expect((count('open'), count('close')), (3, 3));
    expect(() => app.open(memory()), throwsStateError);
    expect(app.record, throwsStateError);
  });

  test('closeAll does not wait for a system that hangs', () {
    fakeAsync((async) {
      system.hanging.add('close');
      app.open(memory());
      app.open(memory());
      pass(async, 0.1);
      var isDone = false;
      unawaited(app.closeAll().then((_) => isDone = true));
      pass(async, 1.8);
      expect(isDone, isTrue);
    });
  });

  test(
    'a voice message plays as samples where the system has no Ogg',
    () async {
      system = FakeSystem(readsOgg: false);
      final file = voiceFile(tone(const Duration(seconds: 2)));
      final player = app.open(MediaSource.memory(file, type: 'audio/ogg'));
      while (system.opened.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await pumpEventQueue();
      expect(system.opened.single['type'], 'audio/wav');
      expect(system.opened.single['length'], 44 + 2 * 48000 * 4);
      final start = await system.tell(idOf(player), 'read', {
        'start': 0,
        'length': 4,
      }) as Uint8List;
      expect(String.fromCharCodes(start), 'RIFF');
      await player.close();

      final broken = app.open(memory('audio/ogg'));
      await broken.opened;
      expect(broken.problem, PlayerProblem.damaged);
    },
  );

  test('gives the waveform of a file, or nothing', () async {
    final file = voiceFile(tone(const Duration(seconds: 1)));
    final bars = await app.waveform(
      MediaSource.memory(file, type: 'audio/ogg'),
      bars: 20,
    );
    expect(bars, hasLength(20));
    expect(await app.waveform(memory('audio/ogg')), isNull);
  });

  test('gives no waveform of what is too long or not wanted', () async {
    final voice = MediaSource.memory(
      voiceFile(tone(const Duration(seconds: 3))),
      type: 'audio/ogg',
    );
    Future<List<int>?> bars(int seconds) =>
        app.waveform(voice, longest: Duration(seconds: seconds));
    expect(await bars(2), isNull);
    expect(await bars(4), isNotNull);
    // This one never ends by itself.
    final still = MediaSource.memory(
      standingStill(voiceFile(tone(const Duration(minutes: 5)))),
      type: 'audio/ogg',
    );
    final gone = Completer<void>();
    final read = app.waveform(still, cancelled: gone.future);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    gone.complete();
    expect(await read.timeout(const Duration(seconds: 3)), isNull);
  });

  testWidgets('the first picture is small and the right way round', (
    tester,
  ) async {
    // 4 x 2, red on the left and blue on the right.
    system.picture = {
      'width': 4,
      'height': 2,
      'row': 16,
      'isBgra': false,
      'pixels': Uint8List.fromList([
        for (var y = 0; y < 2; y++)
          for (var x = 0; x < 4; x++)
            ...(x < 2 ? [255, 0, 0, 255] : [0, 0, 255, 255]),
      ]),
    };
    await tester.runAsync(() async {
      final wanted = app.firstPicture(memory('video/mp4'));
      await pumpEventQueue();
      final id = system.opened.single['id']! as int;
      expect(system.opened.single['muted'], isTrue);
      expect(system.opened.single['longest'], 800);
      await system.ready(id, width: 2, height: 4, turns: 1);
      final image = (await wanted)!;
      expect((image.width, image.height), (2, 4));
      final pixels = (await image.toByteData())!;
      // Turned clockwise, the left side is on top.
      expect(pixels.getUint32(0), 0xFF0000FF);
      expect(pixels.getUint32(4 * 2 * 3), 0x0000FFFF);
      image.dispose();
      expect(system.calls.last, 'close $id');
    });
    debugDefaultTargetPlatformOverride = null;
  });

  test('looks at two files at a time, and the others follow', () async {
    final wanted = [for (var i = 0; i < 4; i++) app.look(memory('video/mp4'))];
    await pumpEventQueue();
    expect(system.opened, hasLength(2));
    // One that is refused makes room as well.
    await system.tell(system.opened.first['id']! as int, 'failed', {
      'reason': 'unsupported',
    });
    expect(await wanted.first, isNull);
    await pumpEventQueue();
    expect(system.opened, hasLength(3));
    // Those that still wait are never opened.
    await app.closeAll();
    expect(await Future.wait(wanted), everyElement(isNull));
    expect(system.opened, hasLength(3));
    expect(() => app.look(memory('video/mp4')), throwsStateError);
  });

  testWidgets('the picture is turned, and sound goes on without it', (
    tester,
  ) async {
    late MediaPlayer player;
    await tester.runAsync(() async {
      player = app.open(memory('video/mp4'));
      await pumpEventQueue();
      await system.ready(idOf(player), width: 100, height: 200, turns: 1);
    });
    await tester.pumpWidget(Center(child: MediaPicture(player)));
    expect(find.byType(Texture), findsNothing);
    await tester.runAsync(() => system.tell(idOf(player), 'picture'));
    await tester.pump();
    expect(find.byType(Texture), findsOneWidget);
    final box = tester.getSize(find.byType(AspectRatio));
    expect(box.aspectRatio, 0.5);
    expect(tester.widget<RotatedBox>(find.byType(RotatedBox)).quarterTurns, 1);
    await tester.runAsync(player.play);
    await tester.pumpWidget(const SizedBox());
    expect(player.isPlaying, isTrue);
    await tester.runAsync(app.closeAll);
    debugDefaultTargetPlatformOverride = null;
  });
}
