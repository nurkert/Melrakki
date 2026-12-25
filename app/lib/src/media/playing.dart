// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import 'attachment_status.dart';
import 'heard_voices.dart';

/// The one sound that plays, or was paused last.
@immutable
final class NowPlaying {
  const NowPlaying({
    required this.chatId,
    required this.message,
    this.isLoading = true,
    this.isPlaying = false,
    this.duration,
    this.speed = 1,
  });

  final String chatId;
  final Message message;

  /// Its file is not here yet, or not open.
  final bool isLoading;
  final bool isPlaying;

  /// As the player has found it. What the sender says about it counts only
  /// until then.
  final Duration? duration;
  final double speed;

  String get key => message.key;

  NowPlaying _with({
    bool? isLoading,
    bool? isPlaying,
    Duration? duration,
    double? speed,
  }) => NowPlaying(
    chatId: chatId,
    message: message,
    isLoading: isLoading ?? this.isLoading,
    isPlaying: isPlaying ?? this.isPlaying,
    duration: duration ?? this.duration,
    speed: speed ?? this.speed,
  );
}

@immutable
final class PlayingView {
  const PlayingView({
    this.now,
    this.problems = const {},
    this.places = const {},
    this.lengths = const {},
  });

  final NowPlaying? now;

  /// Why a message could not be played, by its key.
  final Map<String, PlayerProblem> problems;

  /// Where somebody stopped, by the key of the message.
  final Map<String, Duration> places;

  /// What the player has found out about messages that it had open.
  final Map<String, Duration> lengths;
}

/// Plays voice messages and sounds, one at a time. It belongs to the open vault
/// and to no chat, so it goes on while somebody reads elsewhere.
final playingProvider = NotifierProvider<Playing, PlayingView>(Playing.new);

/// A file of a chat for the player.
MediaSource sourceOf(AttachmentFile file, String type) =>
    MediaSource(length: file.size, type: type, read: file.read);

/// Whether a message is something to hear.
bool isAudible(Message message) => switch (message.content) {
  AttachmentContent(:final kind) =>
    kind == AttachmentKind.voice || kind == AttachmentKind.sound,
  _ => false,
};

bool isVoice(Message message) => switch (message.content) {
  AttachmentContent(kind: AttachmentKind.voice) => true,
  _ => false,
};

final class Playing extends Notifier<PlayingView> {
  static const _speedName = 'voice_speed';

  /// How far one step of a key or a screen reader goes.
  static const step = Duration(seconds: 5);

  MediaPlayer? _player;

  /// Keeps the messages of the chat and the file while it plays.
  final _kept = <ProviderSubscription<Object?>>[];

  /// Counts what was begun, so that a file that comes late is not played.
  int _run = 0;
  final _position = ValueNotifier(Duration.zero);

  /// Of what is played now. Apart from the rest, because it runs.
  ValueListenable<Duration> get position => _position;

  @override
  PlayingView build() {
    ref
      ..watch(userIdProvider)
      ..onDispose(() {
        _run++;
        unawaited(_player?.close());
        _player = null;
        _kept.clear();
      });
    return const PlayingView();
  }

  void _set({
    NowPlaying? Function()? now,
    Map<String, PlayerProblem>? problems,
    Map<String, Duration>? places,
    Map<String, Duration>? lengths,
  }) => state = PlayingView(
    now: now == null ? state.now : now(),
    problems: problems ?? state.problems,
    places: places ?? state.places,
    lengths: lengths ?? state.lengths,
  );

  /// Only voices: music at another speed is no music.
  double _speedFor(Message message) => isVoice(message)
      ? double.tryParse(ref.read(localStoreProvider)[_speedName] ?? '') ?? 1
      : 1;

  /// Plays or pauses [message]. Whatever else plays is put away.
  Future<void> toggle(String chatId, Message message) async {
    final now = state.now;
    if (now?.key != message.key || now!.chatId != chatId) {
      return _begin(chatId, message);
    }
    final player = _player;
    // A second press while it loads means that it is not wanted.
    if (player == null || now.isLoading) return stop();
    player.isPlaying ? await player.pause() : await player.play();
  }

  /// Plays or pauses what is there already.
  Future<void> toggleNow() async {
    if (state.now case final now?) await toggle(now.chatId, now.message);
  }

  Future<void> _begin(String chatId, Message message) async {
    _putAway();
    final run = ++_run;
    final key = message.key;
    _set(
      now: () => NowPlaying(
        chatId: chatId,
        message: message,
        speed: _speedFor(message),
      ),
      problems: {...state.problems}..remove(key),
    );
    _position.value = state.places[key] ?? Duration.zero;
    final file = attachmentStatusProvider((
      chatId: chatId,
      messageKey: key,
      part: AttachmentPart.full,
    ));
    _kept
      ..add(ref.listen(file, (_, _) {}))
      ..add(
        ref.listen<TimelineView>(
          timelineProvider(chatId),
          (_, view) => _onTimeline(view),
        ),
      )
      ..add(ref.listen(chatsProvider, (_, _) => _checkChat()))
      ..add(ref.listen(openChatProvider, (_, _) => _checkChat()));
    // A timeline that only now opens has its files a moment later.
    if (!await _isOpen(chatId) || run != _run) return;
    final loaded = await ref.read(file.notifier).load();
    if (run != _run) return;
    // The message says why.
    if (loaded == null) return _end();
    if (loaded.type == null) return _fail(PlayerProblem.damaged);
    final player = _player = ref
        .read(playerProvider)
        .open(sourceOf(loaded, loaded.type!));
    unawaited(player.setSpeed(state.now!.speed));
    final place = state.places[key];
    player.addListener(_onPlayer);
    player.position.addListener(_onPosition);
    if (place == null) {
      await player.play();
    } else {
      await player.opened;
      if (run != _run || player.phase != PlayerPhase.ready) return;
      await player.seek(place);
      if (run == _run) await player.play();
    }
  }

  Future<bool> _isOpen(String chatId) async {
    if (ref.read(timelineProvider(chatId)).isOpen) return true;
    final opened = Completer<bool>();
    final watch = ref.listen(timelineProvider(chatId), (_, view) {
      if (view.isOpen && !opened.isCompleted) opened.complete(true);
    });
    _kept.add(watch);
    // Attachments are watched anew once it is open.
    final isOpen = await opened.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => false,
    );
    if (isOpen) await Future<void>.delayed(Duration.zero);
    return isOpen;
  }

  void _onPosition() {
    final player = _player;
    if (player == null || player.phase != PlayerPhase.ready) return;
    _position.value = player.position.value;
  }

  void _onPlayer() {
    final player = _player;
    final now = state.now;
    if (player == null || now == null) return;
    if (player.phase == PlayerPhase.failed) return _fail(player.problem!);
    if (player.phase != PlayerPhase.ready) return;
    if (player.hasEnded) return _onEnd(now);
    if (player.isPlaying) {
      ref.read(heardVoicesProvider.notifier).hear(now.message);
    }
    final duration = player.duration;
    _set(
      now: () => now._with(
        isLoading: false,
        isPlaying: player.isPlaying,
        duration: duration,
        speed: player.speed,
      ),
      lengths: duration == null || state.lengths[now.key] == duration
          ? null
          : {...state.lengths, now.key: duration},
    );
  }

  void _fail(PlayerProblem problem) {
    final key = state.now?.key;
    if (key == null) return;
    _putAway();
    _set(now: () => null, problems: {...state.problems, key: problem});
  }

  void _onEnd(NowPlaying now) {
    final next = isVoice(now.message) ? _following(now) : null;
    // From the start the next time.
    _putAway();
    _set(now: () => null, places: {...state.places}..remove(now.key));
    _position.value = Duration.zero;
    if (next != null) unawaited(_begin(now.chatId, next));
  }

  /// The voice message right after [now]. After those of others an own one is
  /// not played: the user knows it.
  Message? _following(NowPlaying now) {
    final view = ref.read(timelineProvider(now.chatId));
    final at = view.messages.indexWhere((m) => m.key == now.key);
    for (var i = at - 1; i >= 0; i--) {
      final next = view.messages[i];
      if (next.content is RedactedContent || view.gone.contains(next.id)) {
        continue;
      }
      return isVoice(next) && next.isMine == now.message.isMine ? next : null;
    }
    return null;
  }

  void _onTimeline(TimelineView view) {
    final now = state.now;
    if (now == null || !view.isOpen) return;
    final message = view.find(now.key);
    // Deleted, here or by its sender. Then nobody should hear it any more.
    if (message == null ||
        view.gone.contains(message.id) ||
        !isAudible(message)) {
      scheduleMicrotask(() {
        if (ref.mounted && state.now?.key == now.key) stop();
      });
    }
  }

  /// A chat that was left, here or on another device, is not heard any more.
  /// Only who still has it open can read and hear on until they close it.
  void _checkChat() {
    final now = state.now;
    if (now == null ||
        ref.read(openChatProvider) == now.chatId ||
        ref.read(chatsProvider).any((chat) => chat.id == now.chatId)) {
      return;
    }
    scheduleMicrotask(() {
      if (ref.mounted && state.now?.key == now.key) stop();
    });
  }

  /// Ends the player, and remembers where it was.
  void _putAway() {
    _run++;
    final player = _player;
    _player = null;
    if (player != null) {
      player
        ..removeListener(_onPlayer)
        ..position.removeListener(_onPosition);
      final now = state.now;
      if (now != null && _position.value > Duration.zero && !player.hasEnded) {
        _set(places: {...state.places, now.key: _position.value});
      }
      unawaited(player.close());
    }
    for (final watch in _kept) {
      watch.close();
    }
    _kept.clear();
  }

  void _end() {
    _putAway();
    _set(now: () => null);
  }

  void pause() => unawaited(_player?.pause());

  void stop() {
    if (state.now != null) _end();
  }

  /// How long a message is, as far as it is known. The length that a sender
  /// gives is only a claim.
  Duration? lengthOf(Message message) =>
      state.now?.key == message.key && state.now!.duration != null
      ? state.now!.duration
      : state.lengths[message.key] ??
            (message.content as AttachmentContent).duration;

  /// To a place from 0 to 1, also in one that does not play yet: then it begins
  /// there.
  void seek(Message message, double share) {
    final length = lengthOf(message);
    if (length != null) _seekTo(message, length * share);
  }

  /// One [step] later or earlier.
  void stepBy(Message message, int by) => _seekTo(
    message,
    (state.now?.key == message.key
            ? _position.value
            : state.places[message.key] ?? Duration.zero) +
        step * by,
  );

  void _seekTo(Message message, Duration to) {
    final length = lengthOf(message);
    if (to < Duration.zero) to = Duration.zero;
    if (length != null && to > length) to = length;
    final player = _player;
    if (state.now?.key == message.key && player != null) {
      _position.value = to;
      unawaited(player.seek(to));
      return;
    }
    if (state.now?.key == message.key) _position.value = to;
    _set(places: {...state.places, message.key: to});
  }

  void nextSpeed() {
    final now = state.now;
    if (now == null || !isVoice(now.message)) return;
    final at = MediaPlayer.speeds.indexOf(now.speed);
    final next = MediaPlayer.speeds[(at + 1) % MediaPlayer.speeds.length];
    ref.read(localStoreProvider)[_speedName] = '$next';
    _set(now: () => now._with(speed: next));
    unawaited(_player?.setSpeed(next));
  }
}

/// The messages whose own controls can be seen, by their key. For what plays
/// elsewhere there is a bar.
final shownSoundsProvider = NotifierProvider<ShownSounds, Set<String>>(
  ShownSounds.new,
);

final class ShownSounds extends Notifier<Set<String>> {
  final _counts = <String, int>{};

  @override
  Set<String> build() => const {};

  /// A message can be there twice: in the chat and above it in its menu.
  void show(String key) {
    _counts[key] = (_counts[key] ?? 0) + 1;
    _tell();
  }

  void leave(String key) {
    final left = (_counts[key] ?? 1) - 1;
    left <= 0 ? _counts.remove(key) : _counts[key] = left;
    _tell();
  }

  // Never while widgets are built.
  void _tell() => scheduleMicrotask(() {
    if (ref.mounted && !setEquals(state, _counts.keys.toSet())) {
      state = _counts.keys.toSet();
    }
  });
}
