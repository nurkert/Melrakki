// SPDX-License-Identifier: AGPL-3.0-or-later

/// Plays sound and video whose bytes come from a callback. Nothing is written
/// to a file and no port is opened.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where the bytes come from; in the app, the encrypted chunks of the vault.
abstract interface class MediaSource {
  int get length;

  /// Such as `video/mp4` or `audio/ogg`.
  String get mimeType;

  Future<Uint8List> read(int offset, int length);
}

final class MemorySource implements MediaSource {
  MemorySource(this.bytes, this.mimeType);

  final Uint8List bytes;
  @override
  final String mimeType;
  @override
  int get length => bytes.length;

  @override
  Future<Uint8List> read(int offset, int length) async => Uint8List.sublistView(
    bytes,
    min(offset, bytes.length),
    min(offset + length, bytes.length),
  );
}

enum MediaState { loading, ready, ended, failed }

/// Belongs to no widget, so sound goes on when the screen changes.
final class MediaPlayer extends ChangeNotifier {
  MediaPlayer._(this._id, this._source);

  static const _channel = MethodChannel('playback_prototype');
  static final _players = <int, MediaPlayer>{};
  static var _nextId = 1;

  /// Some damaged files leave the system's player waiting for ever. When it
  /// is neither ready nor reading for this long, the file counts as failed.
  static const _patience = Duration(seconds: 4);

  final int _id;
  final MediaSource _source;

  /// For Flutter's `Texture`.
  int? textureId;
  MediaState state = MediaState.loading;
  Duration? duration;
  Size size = Size.zero;

  /// Pictures handed to Flutter so far.
  int frames = 0;
  int bytesRead = 0;

  /// How often the system's player had to be started a second time.
  int restarts = 0;
  Timer? _waiting;

  void _wait() {
    _waiting?.cancel();
    if (state != MediaState.loading) return;
    _waiting = Timer(_patience, () {
      state = MediaState.failed;
      notifyListeners();
    });
  }

  /// [silent] sends the sound to no device where the system offers that, and
  /// otherwise plays at volume zero.
  static Future<MediaPlayer> open(
    MediaSource source, {
    bool silent = false,
  }) async {
    _channel.setMethodCallHandler(_onCall);
    final player = MediaPlayer._(_nextId++, source);
    _players[player._id] = player;
    player.textureId = await player._invoke<int>('open', {
      'length': source.length,
      'type': source.mimeType,
      'silent': silent,
    });
    player._wait();
    return player;
  }

  Future<void> play() => _invoke('play');
  Future<void> pause() => _invoke('pause');
  Future<void> seek(Duration to) => _invoke('seek', {'ms': to.inMilliseconds});

  /// Changes the speed, not the pitch.
  Future<void> setRate(double rate) => _invoke('rate', {'rate': rate});

  Future<Duration> position() async =>
      Duration(milliseconds: await _invoke<int>('position') ?? 0);

  Future<void> close() async {
    _waiting?.cancel();
    _players.remove(_id);
    await _invoke<void>('close');
    dispose();
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? arguments]) =>
      _channel.invokeMethod<T>(method, {'id': _id, ...?arguments});

  static Future<Object?> _onCall(MethodCall call) async {
    final arguments = call.arguments as Map<Object?, Object?>;
    final player = _players[arguments['id']];
    if (player == null) return null;
    switch (call.method) {
      case 'read':
        // The callback itself may take its time, for example to download.
        player._waiting?.cancel();
        final bytes = await player._source.read(
          arguments['offset']! as int,
          arguments['length']! as int,
        );
        player.bytesRead += bytes.length;
        if (_players.containsKey(player._id)) player._wait();
        return bytes;
      case 'ready':
        player.duration = Duration(milliseconds: arguments['ms']! as int);
        player.size = Size(
          (arguments['width']! as num).toDouble(),
          (arguments['height']! as num).toDouble(),
        );
        // A damaged file can fail after it was ready, but not recover.
        if (player.state == MediaState.loading) player.state = MediaState.ready;
      case 'frame':
        player.frames = arguments['count']! as int;
      case 'restarted':
        player.restarts++;
      case 'ended':
        player.state = MediaState.ended;
      case 'failed':
        player.state = MediaState.failed;
    }
    if (player.state != MediaState.loading) player._waiting?.cancel();
    player.notifyListeners();
    return null;
  }
}
