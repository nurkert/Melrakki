// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:flutter/foundation.dart';

import 'playing.dart';

/// The film that the viewer shows now. It is opened only once somebody presses
/// play, and gone when another picture or the chat is shown.
final class ViewerVideo extends ChangeNotifier {
  ViewerVideo(this.messageKey, {required this._app, required this._load});

  final String messageKey;
  final AppPlayer _app;

  /// Null if its place says why it is not here.
  final Future<AttachmentFile?> Function() _load;

  MediaPlayer? _player;
  PlayerProblem? _problem;
  bool _isLoading = false;
  bool _isOver = false;

  /// Once there is something to show.
  MediaPlayer? get player => _player;
  PlayerProblem? get problem => _problem;
  bool get isLoading => _isLoading;
  bool get isPlaying => _player?.isPlaying ?? false;
  bool get hasEnded => _player?.hasEnded ?? false;

  /// Whether it can be moved through.
  bool get isOpen => _player?.phase == PlayerPhase.ready;

  Future<void> toggle() async {
    if (_isLoading) return;
    final player = _player;
    if (player != null) {
      return player.isPlaying ? player.pause() : player.play();
    }
    _problem = null;
    _isLoading = true;
    notifyListeners();
    final file = await _load();
    if (_isOver) return;
    _isLoading = false;
    if (file?.type case final type?) {
      final opened = _player = _app.open(sourceOf(file!, type));
      opened.addListener(_onPlayer);
      unawaited(opened.play());
    } else if (file != null) {
      _problem = PlayerProblem.damaged;
    }
    notifyListeners();
  }

  void _onPlayer() {
    final player = _player;
    if (player?.problem case final problem?) {
      _problem = problem;
      _put();
    }
    notifyListeners();
  }

  void _put() {
    _player?.removeListener(_onPlayer);
    unawaited(_player?.close());
    _player = null;
  }

  void seek(double share) {
    final length = _player?.duration;
    if (length != null) unawaited(_player!.seek(length * share));
  }

  void stepBy(int by) {
    final player = _player;
    if (player == null) return;
    unawaited(player.seek(player.position.value + Playing.step * by));
  }

  void toggleSound() {
    final player = _player;
    if (player != null) unawaited(player.setMuted(isMuted: !player.isMuted));
  }

  @override
  void dispose() {
    _isOver = true;
    _put();
    super.dispose();
  }
}
