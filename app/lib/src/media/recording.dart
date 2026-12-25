// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../start/local_store.dart';

/// A voice message that is recorded now, in the chat it is for.
@immutable
final class LiveRecording {
  const LiveRecording(this.chatId, this.recorder, {required this.isHeld});

  final String chatId;

  /// Tells of each new level by itself.
  final VoiceRecorder recorder;

  /// Whether a finger holds the button.
  final bool isHeld;
}

@immutable
final class RecordingView {
  const RecordingView({
    this.live,
    this.kept = const {},
    this.discarded,
    this.onWay = const {},
    this.preview,
    this.problem,
  });

  final LiveRecording? live;

  /// Finished ones that are not sent yet, by the ID of their chat.
  final Map<String, VoiceRecording> kept;

  /// What was thrown away a moment ago and can be brought back, whatever chat
  /// is open meanwhile.
  final ({String chatId, VoiceRecording recording})? discarded;

  /// The chats whose recording is being finished or sent. Until that is settled
  /// there is no other one.
  final Set<String> onWay;

  /// While somebody listens to what is not sent yet.
  final MediaPlayer? preview;

  /// Why nothing could be recorded, until somebody has said it.
  final RecorderProblem? problem;
}

/// Records voice messages and keeps what is not sent.
///
/// Nothing is ever sent by itself, and nothing is lost: whoever leaves the chat
/// or locks the app finds the recording in that chat again. It lies in the
/// vault.
final recordingProvider = NotifierProvider<Recording, RecordingView>(
  Recording.new,
);

final class Recording extends Notifier<RecordingView> {
  static const _name = 'voice:';

  /// Nobody means to send less.
  static const least = Duration(milliseconds: 300);

  /// From here on nobody says it again just like that, so it is not thrown away
  /// without a question.
  static const long = Duration(minutes: 1);

  /// So long before the limit somebody is told.
  static const warning = Duration(minutes: 1);

  /// Up to the next second, so that a time that runs down ends at 0.
  static Duration wholeSeconds(Duration time) =>
      Duration(seconds: (time.inMilliseconds / 1000).ceil());

  late LocalStore _store;
  late AppPlayer _player;
  Timer? _undoing;

  @override
  RecordingView build() {
    ref
      ..watch(userIdProvider)
      ..onDispose(() => _undoing?.cancel());
    _store = ref.watch(localStoreProvider);
    _player = ref.watch(playerProvider);
    return RecordingView(
      kept: {
        for (final text in _store.all(_name))
          if (_read(text) case (final chatId, final recording)?)
            chatId: recording,
      },
    );
  }

  static (String, VoiceRecording)? _read(String text) {
    try {
      final data = jsonDecode(text) as Map<String, dynamic>;
      return (
        data['chat'] as String,
        VoiceRecording(
          base64Decode(data['bytes'] as String),
          Duration(milliseconds: data['ms'] as int),
          (data['waveform'] as List).cast<int>(),
        ),
      );
    } on Object {
      // From a newer version. It is no reason to open nothing.
      return null;
    }
  }

  void _write(String chatId, VoiceRecording? recording) =>
      _store['$_name$chatId'] = recording == null
      ? null
      : jsonEncode({
          'chat': chatId,
          'ms': recording.duration.inMilliseconds,
          'waveform': recording.waveform,
          'bytes': base64Encode(recording.bytes),
        });

  void _set({
    LiveRecording? Function()? live,
    Map<String, VoiceRecording>? kept,
    ({String chatId, VoiceRecording recording})? Function()? discarded,
    Set<String>? onWay,
    MediaPlayer? Function()? preview,
    RecorderProblem? Function()? problem,
  }) => state = RecordingView(
    live: live == null ? state.live : live(),
    kept: kept ?? state.kept,
    discarded: discarded == null ? state.discarded : discarded(),
    onWay: onWay ?? state.onWay,
    preview: preview == null ? state.preview : preview(),
    problem: problem == null ? state.problem : problem(),
  );

  /// Asks for the microphone if nobody has yet, and begins.
  Future<void> start(String chatId, {required bool isHeld}) async {
    if (state.live != null || !_isFree(chatId)) return;
    final recorder = _player.record();
    _set(
      live: () => LiveRecording(chatId, recorder, isHeld: isHeld),
      // The new one takes its place.
      discarded: state.discarded?.chatId == chatId ? () => null : null,
      problem: () => null,
    );
    recorder.addListener(() => _onRecorder(recorder));
    await recorder.start();
  }

  /// There is one place for each chat.
  bool _isFree(String chatId) =>
      !state.kept.containsKey(chatId) && !state.onWay.contains(chatId);

  void _onRecorder(VoiceRecorder recorder) {
    if (!ref.mounted || state.live?.recorder != recorder) return;
    if (recorder.phase == RecorderPhase.failed) {
      _set(live: () => null, problem: () => recorder.problem);
    }
  }

  void forgetProblem() {
    if (state.problem != null) _set(problem: () => null);
  }

  /// The finger can go, and it records on.
  void lock() {
    if (state.live case final live? when live.isHeld) {
      _set(
        live: () => LiveRecording(live.chatId, live.recorder, isHeld: false),
      );
    }
  }

  void pause() => unawaited(state.live?.recorder.pause());

  Future<void> goOn() async {
    _closePreview();
    await state.live?.recorder.resume();
  }

  /// The controls of what is heard before it is sent are gone.
  void stopListening() => _closePreview();

  void _closePreview() {
    final preview = state.preview;
    if (preview == null) return;
    _set(preview: () => null);
    unawaited(preview.close());
  }

  /// Plays or pauses what there is, before it is sent.
  Future<void> listen(String chatId, {double from = 0}) async {
    final open = state.preview;
    if (open != null && open.phase != PlayerPhase.failed) {
      open.isPlaying ? await open.pause() : await open.play();
      return;
    }
    _closePreview();
    final live = state.live;
    final recording = live?.chatId == chatId
        ? await live!.recorder.soFar()
        : state.kept[chatId];
    if (recording == null || !ref.mounted || state.preview != null) return;
    // It went on, or away, meanwhile.
    if (state.live != live) return;
    final player = _player.open(
      MediaSource.memory(recording.bytes, type: VoiceRecording.type),
    );
    _set(preview: () => player);
    if (from > 0) {
      await player.opened;
      await player.seek(recording.duration * from);
    }
    await player.play();
  }

  /// What is being finished. The lock waits for it.
  Future<void> _ending = Future.value();

  /// Ends the recording and takes it out of the chat. It stays in the vault
  /// until the caller says that it is [_settled], or gives it back with [_keep]:
  /// the lock can come at any time.
  Future<VoiceRecording?> _take(String chatId) async {
    _closePreview();
    _set(onWay: {...state.onWay, chatId});
    final recording = await _taken(chatId);
    if (recording == null) _arrived(chatId);
    return recording;
  }

  void _arrived(String chatId) {
    if (ref.mounted) _set(onWay: {...state.onWay}..remove(chatId));
  }

  Future<VoiceRecording?> _taken(String chatId) async {
    final live = state.live;
    if (live?.chatId == chatId) {
      _set(live: () => null);
      // It would begin only to end.
      if (live!.recorder.phase == RecorderPhase.starting) {
        await live.recorder.cancel();
        return null;
      }
      final ending = _end(chatId);
      _ending = ending;
      return ending;
    }
    final kept = state.kept[chatId];
    if (kept != null) _set(kept: {...state.kept}..remove(chatId));
    return kept;
  }

  Future<VoiceRecording?> _end(String chatId) async {
    final recording = await _player.finishRecording();
    if (recording == null || recording.duration < least) return null;
    _write(chatId, recording);
    return recording;
  }

  /// What was taken is sent, or not wanted any more.
  void _settled(String chatId) {
    _write(chatId, null);
    _arrived(chatId);
  }

  /// Puts a recording into its chat, not sent yet.
  void _keep(String chatId, VoiceRecording recording) {
    _write(chatId, recording);
    if (ref.mounted) _set(kept: {...state.kept, chatId: recording});
    _arrived(chatId);
  }

  /// Sends the recording of a chat under [name]. False if it could not be
  /// stored: then it is still there. Null if there was nothing to send, or if
  /// the lock came first.
  Future<bool?> send(String chatId, {required String name}) async {
    if (state.onWay.contains(chatId)) return null;
    // The chat may be left meanwhile.
    final open = ref.listen(timelineProvider(chatId), (_, _) {});
    try {
      final timeline = ref.read(timelineProvider(chatId).notifier);
      // Finishing it takes a moment.
      final to = timeline.destination;
      final voice = await _take(chatId);
      if (voice == null || !ref.mounted) return null;
      final isStored = await timeline.sendVoice(
        NewAttachment(
          kind: AttachmentKind.voice,
          name: '$name.ogg',
          bytes: Stream.value(voice.bytes),
          size: voice.bytes.length,
          duration: voice.duration,
          waveform: voice.waveform,
        ),
        to,
      );
      isStored ? _settled(chatId) : _keep(chatId, voice);
      return isStored;
    } finally {
      open.close();
    }
  }

  /// Throws the recording of a chat away. It can be brought back for the time
  /// [undo], also after a look into another chat.
  Future<void> discard(String chatId, {required Duration undo}) async {
    if (state.onWay.contains(chatId)) return;
    final voice = await _take(chatId);
    if (voice == null) return;
    _settled(chatId);
    if (!ref.mounted) return;
    _set(discarded: () => (chatId: chatId, recording: voice));
    _undoing?.cancel();
    _undoing = Timer(undo, () => _set(discarded: () => null));
  }

  void bringBack() {
    final discarded = state.discarded;
    if (discarded == null) return;
    _undoing?.cancel();
    _set(discarded: () => null);
    final (:chatId, :recording) = discarded;
    if (_isFree(chatId)) _keep(chatId, recording);
  }

  /// Somebody goes away from the chat. The microphone is off at once.
  Future<void> leave(String chatId) async {
    if (!ref.mounted) return;
    if (state.live?.chatId != chatId) return _closePreview();
    final recording = await _take(chatId);
    if (recording != null) _keep(chatId, recording);
  }

  /// Throws away what was recorded in [chats], for good.
  Future<void> forget(Set<String> chats) async {
    if (chats.contains(state.discarded?.chatId)) {
      _undoing?.cancel();
      _set(discarded: () => null);
    }
    for (final chatId in chats) {
      if (state.live?.chatId == chatId || state.kept.containsKey(chatId)) {
        await _take(chatId);
        if (!ref.mounted) return;
      }
      _settled(chatId);
    }
  }

  /// Before everything here ends with the lock. What is recorded now goes into
  /// the vault: the state is of no use any more.
  Future<void> finish() async {
    final chatId = state.live?.chatId;
    chatId == null ? await _ending : await _end(chatId);
  }
}
