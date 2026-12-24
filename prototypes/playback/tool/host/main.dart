// SPDX-License-Identifier: AGPL-3.0-or-later

/// Measures `package:playback_prototype` in a real app and ends by itself.
/// Results are lines that start with RESULT.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:playback_prototype/playback.dart';

/// Without this the marker would stand in the program's own files. The mask
/// hides nothing from anybody; in the app the vault's database does this job.
const mask = 0x5a;

final class MaskedAsset implements MediaSource {
  MaskedAsset(String name, this.mimeType) : _file = _path(name).openSync();

  final RandomAccessFile _file;
  @override
  final String mimeType;
  @override
  int get length => _file.lengthSync();

  static File _path(String name) {
    final program = File(Platform.resolvedExecutable).parent;
    const assets = 'flutter_assets/media';
    return File(
      Platform.isMacOS
          ? '${program.parent.path}/Frameworks/App.framework/Resources/$assets/$name'
          : '${program.path}/data/$assets/$name',
    );
  }

  @override
  Future<Uint8List> read(int offset, int length) async {
    _file.setPositionSync(offset);
    final bytes = _file.readSync(length);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] ^= mask;
    }
    return bytes;
  }

  Future<MemorySource> inMemory() async =>
      MemorySource(await read(0, length), mimeType);
}

const formats = {
  'voice.ogg': 'audio/ogg',
  'voice16k.ogg': 'audio/ogg',
  'voice.m4a': 'audio/mp4',
  'voice.aac': 'audio/aac',
  'voice.mp3': 'audio/mpeg',
  'h264_end.mp4': 'video/mp4',
  'h264_front.mp4': 'video/mp4',
  'hevc.mp4': 'video/mp4',
  'vp9.webm': 'video/webm',
};

final shown = ValueNotifier<MediaPlayer?>(null);

void result(String text) => stdout.writeln('RESULT $text');

Future<void> pause(int milliseconds) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

/// Whether [test] came true before the time was over.
Future<bool> until(FutureOr<bool> Function() test, {int seconds = 5}) async {
  final watch = Stopwatch()..start();
  while (!await test()) {
    if (watch.elapsed.inSeconds >= seconds) return false;
    await pause(2);
  }
  return true;
}

Future<MediaPlayer> open(MediaSource source) async {
  final player = await MediaPlayer.open(source, silent: true);
  shown.value = player;
  return player;
}

Future<void> close(MediaPlayer player) async {
  shown.value = null;
  await player.close();
}

bool settled(MediaPlayer player) => player.state != MediaState.loading;

Future<void> formatsRun() async {
  for (final MapEntry(key: name, value: type) in formats.entries) {
    final source = await MaskedAsset(name, type).inMemory();
    final video = type.startsWith('video');
    final starts = <double>[], seeks = <double>[], errors = <int>[];
    var state = MediaState.loading;
    Duration? duration;
    var size = Size.zero;
    for (var round = 0; round < 7; round++) {
      final watch = Stopwatch()..start();
      final player = await open(source);
      await player.play();
      await until(
        () async =>
            player.state == MediaState.failed ||
            (video
                ? player.frames > 0
                : await player.position() > Duration.zero),
      );
      starts.add(watch.elapsedMicroseconds / 1000);
      await until(() => settled(player));
      state = player.state;
      duration = player.duration;
      size = player.size;
      if (state != MediaState.ready) {
        await close(player);
        break;
      }
      final to = Duration(seconds: 5 + round);
      watch.reset();
      await player.seek(to);
      await until(() async {
        final now = await player.position();
        return now > to && now < to + const Duration(seconds: 2);
      });
      seeks.add(watch.elapsedMicroseconds / 1000);
      errors.add((await player.position() - to).inMilliseconds);
      await close(player);
    }
    starts.sort();
    seeks.sort();
    String median(List<double> x) =>
        x.isEmpty ? '-' : x[x.length ~/ 2].toStringAsFixed(0);
    result(
      '$name ${state.name} duration=${duration?.inMilliseconds} '
      'size=${size.width.toInt()}x${size.height.toInt()} '
      'start=${median(starts)}/${starts.last.toStringAsFixed(0)}ms '
      'seek=${median(seeks)}/${seeks.isEmpty ? '-' : seeks.last.toStringAsFixed(0)}ms '
      'position-after-seek=$errors',
    );
  }
}

/// Opens the voice files again and again and names every slow start.
Future<void> startsRun(int rounds) async {
  final all = <int>[];
  for (var round = 0; round < rounds; round++) {
    for (final name in ['voice.ogg', 'voice.m4a', 'voice.mp3']) {
      final source = await MaskedAsset(name, formats[name]!).inMemory();
      final watch = Stopwatch()..start();
      final player = await open(source);
      final opened = watch.elapsedMilliseconds;
      await player.play();
      final asked = watch.elapsedMilliseconds;
      var ready = 0;
      await until(() async {
        if (ready == 0 && settled(player)) ready = watch.elapsedMilliseconds;
        return await player.position() > Duration.zero;
      }, seconds: 30);
      final time = watch.elapsedMilliseconds;
      all.add(time);
      if (time > 500) {
        result(
          'slow: round $round $name ${player.state.name} read=${player.bytesRead} of ${source.length} opened=$opened asked=$asked ready=$ready playing=$time restarts=${player.restarts}',
        );
      }
      await close(player);
    }
  }
  all.sort();
  result(
    '${all.length} starts: median ${all[all.length ~/ 2]} ms, '
    '99 % ${all[all.length * 99 ~/ 100]} ms, slowest ${all.last} ms',
  );
}

/// How far the position moves in five seconds of real time, per speed.
Future<void> ratesRun() async {
  for (final name in [
    'voice.ogg',
    'voice.m4a',
    'voice.mp3',
    'h264_front.mp4',
  ]) {
    final player = await open(
      await MaskedAsset(name, formats[name]!).inMemory(),
    );
    for (final rate in [1.0, 1.5, 2.0]) {
      await player.setRate(rate);
      await player.seek(const Duration(seconds: 1));
      await player.play();
      await pause(1000);
      final watch = Stopwatch()..start();
      final from = await player.position();
      await pause(5000);
      final to = await player.position();
      final real = (to - from).inMicroseconds / watch.elapsedMicroseconds;
      result('$name rate=$rate measured=${real.toStringAsFixed(3)}');
      await player.pause();
    }
    await close(player);
  }
}

/// Damaged files: cut, with flipped bytes, random and empty.
Future<void> brokenRun(int perFile) async {
  final random = Random(7);
  final counts = <String, int>{};
  var hangs = 0, all = 0;
  var slowest = Duration.zero;
  for (final MapEntry(key: name, value: type) in formats.entries) {
    final good = (await MaskedAsset(name, type).inMemory()).bytes;
    for (var i = 0; i < perFile; i++) {
      final Uint8List bytes;
      switch (i % 5) {
        case 0:
          bytes = Uint8List.sublistView(good, 0, random.nextInt(good.length));
        case 1 || 2:
          bytes = Uint8List.fromList(good);
          for (var n = 0; n < 200; n++) {
            bytes[random.nextInt(good.length)] = random.nextInt(256);
          }
        case 3:
          // The head, where the parsers work.
          bytes = Uint8List.fromList(good);
          for (var n = 0; n < 30; n++) {
            bytes[random.nextInt(4096)] = random.nextInt(256);
          }
        default:
          bytes = Uint8List.fromList([
            ...good.take(i % 2 == 0 ? 0 : 64),
            for (var n = 0; n < (i == 4 ? 0 : 20000); n++) random.nextInt(256),
          ]);
      }
      all++;
      final watch = Stopwatch()..start();
      final player = await open(MemorySource(bytes, type));
      await player.play();
      await pause(60);
      final answered = await until(() => settled(player));
      if (answered && player.state == MediaState.ready) {
        await player.seek((player.duration ?? Duration.zero) ~/ 2);
        await pause(60);
      }
      if (!answered) hangs++;
      if (watch.elapsed > slowest) slowest = watch.elapsed;
      final key = answered ? player.state.name : 'no answer in 5 s';
      if (watch.elapsedMilliseconds > 3500)
        result('slow $name damage=${i % 5}');
      counts[key] = (counts[key] ?? 0) + 1;
      await close(player);
    }
  }
  result(
    'broken files=$all $counts hangs=$hangs slowest=${slowest.inMilliseconds}ms, still running',
  );
}

/// One file for a while, for the tools that watch from outside.
Future<void> playRun(String name, int seconds) async {
  final source = MaskedAsset(name, formats[name] ?? 'video/mp4');
  result('playing pid=$pid');
  await pause(4000);
  result('begin rss=${ProcessInfo.currentRss ~/ 1048576}MB');
  final player = await open(source);
  await player.play();
  // The chat that started it goes away, the sound goes on.
  if (name.startsWith('voice')) shown.value = null;
  for (var i = 0; i < seconds; i += 5) {
    await pause(5000);
    result(
      'at=${(await player.position()).inMilliseconds}ms '
      'read=${player.bytesRead ~/ 1048576}MB frames=${player.frames} '
      'rss=${ProcessInfo.currentRss ~/ 1048576}MB',
    );
  }
  result('end');
  await close(player);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ColoredBox(
      color: const Color(0xff202020),
      child: ValueListenableBuilder(
        valueListenable: shown,
        builder: (context, player, _) => player?.textureId == null
            ? const SizedBox.expand()
            : Texture(textureId: player!.textureId!),
      ),
    ),
  );
  const run = String.fromEnvironment('RUN', defaultValue: 'formats');
  final arguments = (Platform.environment['PLAYBACK_RUN'] ?? run).split(',');
  try {
    switch (arguments[0]) {
      case 'formats':
        await formatsRun();
      case 'starts':
        await startsRun(int.parse(arguments[1]));
      case 'rates':
        await ratesRun();
      case 'broken':
        await brokenRun(int.parse(arguments[1]));
      case 'play':
        await playRun(arguments[1], int.parse(arguments[2]));
      case 'idle':
        await pause(1000 * int.parse(arguments[1]));
    }
  } on Object catch (error) {
    result('error $error');
  }
  result('done');
  exit(0);
}
