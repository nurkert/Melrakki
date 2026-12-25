// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_player/app_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import 'attachment_status.dart';
import 'playing.dart';

/// Reads the waveforms that no sender gave, one after the other, and keeps them
/// as long as the vault is open. A stranger can send many at once, and hours in
/// a small file.
final class Waveforms {
  Waveforms(this._player);

  /// Longer than anything that is recorded here. A longer one gets a calm line.
  static const longest = Duration(minutes: 15);

  final AppPlayer _player;
  final _found = <AttachmentPlace, List<int>?>{};
  Future<void> _last = Future.value();

  bool knows(AttachmentPlace place) => _found.containsKey(place);

  List<int>? operator [](AttachmentPlace place) => _found[place];

  /// Ends once [gone] completes.
  Future<List<int>?> read(
    AttachmentPlace place,
    MediaSource source,
    Future<void> gone,
  ) async {
    var isGone = false;
    unawaited(gone.then((_) => isGone = true));
    final before = _last;
    final done = Completer<void>();
    _last = done.future;
    await before;
    try {
      if (isGone) return null;
      final levels = await _player.waveform(
        source,
        longest: longest,
        cancelled: gone,
      );
      if (!isGone) _found[place] = levels;
      return levels;
    } finally {
      done.complete();
    }
  }
}

final waveformsProvider = Provider<Waveforms>((ref) {
  ref.watch(userIdProvider);
  return Waveforms(ref.watch(playerProvider));
});

/// The waveform of a voice message whose sender sent none, read from the file
/// once it is here. Null if there is none to read.
final waveformProvider = FutureProvider.autoDispose
    .family<List<int>?, AttachmentPlace>((ref, place) async {
      final waveforms = ref.watch(waveformsProvider);
      if (waveforms.knows(place)) return waveforms[place];
      final file = ref.watch(
        attachmentStatusProvider(place).select((s) => s?.file),
      );
      final type = file?.type;
      if (file == null || type == null) return null;
      // Nobody looks any more, so neither does this.
      final gone = Completer<void>();
      ref.onDispose(gone.complete);
      return waveforms.read(place, sourceOf(file, type), gone.future);
    });
