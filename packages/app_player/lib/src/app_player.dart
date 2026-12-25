// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'media_player.dart';
import 'media_source.dart';
import 'voice/sample_source.dart';
import 'voice/voice_file.dart';
import 'voice/voice_recorder.dart';

/// What [AppPlayer.look] finds. Whoever gets it disposes the picture.
typedef MediaLook = ({Duration? duration, ui.Size size, ui.Image? picture});

/// Everything that plays and records. There is one while the vault is open,
/// and [closeAll] ends it with the lock.
final class AppPlayer {
  AppPlayer({this._microphone = Microphone.new, this._isSilent = false});

  final SampleSource Function() _microphone;

  /// Everything plays without a sound, for tests on a computer that somebody
  /// works at.
  final bool _isSilent;
  final _players = <MediaPlayer>{};
  final _voices = <VoiceFile>{};
  static const _mostLooks = 2;
  var _looks = 0;
  final _waiting = Queue<Completer<void>>();
  VoiceRecorder? _recorder;
  Future<void>? _closing;
  final _closed = Completer<void>();

  /// Whether this version can play here at all. If not, a player fails with
  /// [PlayerProblem.notAvailable].
  bool get isAvailable => MediaPlayer.isAvailable;

  /// Opens a file. It never throws for what is wrong with the file: see
  /// [MediaPlayer.problem]. The caller closes the player.
  ///
  /// Of several that are not [isMuted] only one plays at a time.
  MediaPlayer open(MediaSource source, {bool isMuted = false}) =>
      _open(source, isMuted: isMuted);

  MediaPlayer _open(MediaSource source, {required bool isMuted, int? longest}) {
    _checkOpen();
    final player = MediaPlayer.create(
      source,
      isMuted: isMuted || _isSilent,
      longest: longest,
      onPlay: _pauseOthers,
      onClosed: _players.remove,
    );
    _players.add(player);
    return player;
  }

  void _checkOpen() {
    if (_closing != null) throw StateError('closed');
  }

  void _pauseOthers(MediaPlayer? playing) {
    // Otherwise the message would have it in the background.
    if (playing != null) unawaited(_recorder?.pause());
    for (final other in _players) {
      if (other != playing) unawaited(other.pause());
    }
  }

  /// A new voice message. What plays is paused, and an unfinished recording is
  /// thrown away. The caller has to [VoiceRecorder.start] it.
  VoiceRecorder record({Duration limit = const Duration(minutes: 15)}) {
    _checkOpen();
    _pauseOthers(null);
    unawaited(_recorder?.cancel());
    return _recorder = VoiceRecorder(
      _microphone(),
      limit: limit,
      // Also something that was started since.
      onListening: () => _pauseOthers(null),
    );
  }

  /// Ends the recording that is not finished yet and hands it out, whoever
  /// has begun it. The microphone is free at once, and [closeAll] does not
  /// take it away. Null if there is none.
  Future<VoiceRecording?> finishRecording() async {
    final recorder = _recorder;
    _recorder = null;
    return recorder?.stop();
  }

  /// Reads an Ogg/Opus file without playing it, and returns [bars] values from
  /// 0 to [loudest]. Null if it cannot be read, if it lasts more than
  /// [longest], or once [cancelled] completes.
  Future<List<int>?> waveform(
    MediaSource source, {
    int bars = 100,
    Duration? longest,
    Future<void>? cancelled,
  }) async {
    _checkOpen();
    final end = Future.any([_closed.future, ?cancelled]);
    VoiceFile? voice;
    try {
      voice = await VoiceFile.open(source, cancelled: end);
      if (_closing != null) return null;
      _voices.add(voice);
      if (longest != null && voice.duration > longest) return null;
      return await Future.any([voice.waveform(bars), end.then((_) => null)]);
    } on Exception {
      return null;
    } finally {
      _voices.remove(voice);
      await voice?.close();
    }
  }

  /// The first picture of a video, at most [longest] pixels on a side and the
  /// right way round. Null if there is none. The caller disposes it.
  Future<ui.Image?> firstPicture(
    MediaSource source, {
    int longest = 800,
  }) async => (await look(source, longest: longest))?.picture;

  /// What can be said about a file without playing it: how long it is, how
  /// large its picture is shown, and that picture as in [firstPicture]. Null
  /// if it does not play here.
  ///
  /// Only [_mostLooks] files are looked at in one moment, the others wait:
  /// each of them can take hundreds of megabytes until it is done.
  Future<MediaLook?> look(MediaSource source, {int longest = 800}) async {
    _checkOpen();
    if (_looks == _mostLooks) {
      final turn = Completer<void>();
      _waiting.add(turn);
      // Whoever ends hands its place over.
      await turn.future;
    } else {
      _looks++;
    }
    try {
      return _closing == null ? await _look(source, longest) : null;
    } finally {
      _waiting.isEmpty ? _looks-- : _waiting.removeFirst().complete();
    }
  }

  Future<MediaLook?> _look(MediaSource source, int longest) async {
    // The system makes it small, so that a large one is not copied here.
    final player = _open(source, isMuted: true, longest: longest);
    try {
      await player.opened;
      if (player.phase != PlayerPhase.ready) return null;
      final size = player.size;
      final duration = player.duration;
      final picture = size.isEmpty ? null : await _shown(player);
      return (
        duration: duration,
        size: size,
        picture: picture == null
            ? null
            : await _drawn(
                picture,
                // Android gives it the right way round.
                picture['isTurned'] == true ? 0 : player.quarterTurns,
                longest,
              ),
      );
    } on Exception {
      return null;
    } finally {
      await player.close();
    }
  }

  Future<Map<Object?, Object?>?> _shown(MediaPlayer player) async {
    // Some systems have the picture a moment after the rest.
    for (var i = 0; i < 40; i++) {
      final picture = await player.picture().timeout(MediaPlayer.patience);
      if (picture != null || player.phase != PlayerPhase.ready) return picture;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return null;
  }

  /// Ends everything at once, for good, and gives the microphone back. Takes
  /// less than the two seconds that a lock has, also if a player hangs.
  Future<void> closeAll() => _closing ??= _closeAll();

  Future<void> _closeAll() {
    _closed.complete();
    return Future.wait([
          for (final player in [..._players]) player.close(),
          for (final voice in [..._voices]) voice.close(),
          ?_recorder?.cancel(),
        ])
        .then((_) {}, onError: (_) {})
        .timeout(const Duration(milliseconds: 1700), onTimeout: () {});
  }
}

Future<ui.Image> _drawn(
  Map<Object?, Object?> picture,
  int quarterTurns,
  int longest,
) async {
  final width = picture['width']! as int;
  final height = picture['height']! as int;
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    picture['pixels']! as Uint8List,
  );
  final descriptor = ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    rowBytes: picture['row']! as int,
    pixelFormat: picture['isBgra']! as bool
        ? ui.PixelFormat.bgra8888
        : ui.PixelFormat.rgba8888,
  );
  final scale = min(1, longest / max(width, height));
  final codec = await descriptor.instantiateCodec(
    targetWidth: max(1, (width * scale).round()),
    targetHeight: max(1, (height * scale).round()),
  );
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();
  if (quarterTurns == 0) return image;
  final isLying = quarterTurns.isOdd;
  final w = isLying ? image.height : image.width;
  final h = isLying ? image.width : image.height;
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..translate(w / 2, h / 2)
    ..rotate(quarterTurns * pi / 2)
    ..translate(-image.width / 2, -image.height / 2)
    ..drawImage(image, ui.Offset.zero, ui.Paint());
  final drawing = recorder.endRecording();
  final turned = await drawing.toImage(w, h);
  drawing.dispose();
  image.dispose();
  return turned;
}
