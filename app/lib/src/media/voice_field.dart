// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../shared/action_button.dart';
import 'attachment_texts.dart';
import 'recording.dart';
import 'sound_views.dart';

/// Starts a recording from outside, for the command.
class VoiceFieldController {
  VoidCallback? _start;

  void start() => _start?.call();
}

/// Lets the composer of a chat record voice messages, and says what is to be
/// said about it.
class VoiceField extends ConsumerStatefulWidget {
  const VoiceField({
    super.key,
    required this.chatId,
    required this.controller,
    required this.canRecord,
    required this.isEditing,
    required this.onBegin,
    required this.onSay,
    required this.onSent,
    required this.onDone,
    required this.builder,
  });

  final String chatId;
  final VoiceFieldController controller;
  final bool canRecord;

  /// The field is needed for a message that is there already.
  final bool isEditing;

  /// Whatever was said before is over.
  final VoidCallback onBegin;

  /// A word above the field, with a way back or on.
  final void Function(
    String text, {
    VoidCallback? undo,
    ({String label, VoidCallback go})? way,
  })
  onSay;

  final VoidCallback onSent;

  /// The field is free again.
  final VoidCallback onDone;
  final Widget Function(BuildContext context, AppVoiceInput? voice) builder;

  @override
  ConsumerState<VoiceField> createState() => _VoiceFieldState();
}

class _VoiceFieldState extends ConsumerState<VoiceField> {
  late final Recording _recording = ref.read(recordingProvider.notifier);
  final _focus = FocusNode();
  final _level = ValueNotifier(0.0);
  VoiceRecorder? _heard;
  bool _isBusy = false;

  /// So long before the end somebody is told.
  static const _warning = Duration(minutes: 1);
  bool _isNearEnd = false;

  String get _chatId => widget.chatId;

  @override
  void initState() {
    super.initState();
    widget.controller._start = () => _start(isHeld: false);
  }

  @override
  void didUpdateWidget(VoiceField oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.controller._start = () => _start(isHeld: false);
    if (widget.isEditing && !oldWidget.isEditing) _leave();
  }

  @override
  void dispose() {
    _heard?.removeListener(_onRecorder);
    _leave();
    _focus.dispose();
    _level.dispose();
    super.dispose();
  }

  /// The microphone is off at once. Only the state waits, because nothing may
  /// change while widgets go.
  void _leave() {
    final recording = _recording;
    final chatId = _chatId;
    scheduleMicrotask(() => unawaited(recording.leave(chatId)));
  }

  void _start({required bool isHeld}) {
    if (!widget.canRecord || widget.isEditing) return;
    widget.onBegin();
    unawaited(_recording.start(_chatId, isHeld: isHeld));
    if (!isHeld) _toPanel();
  }

  void _toPanel() {
    if (isTouchPlatform) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _follow(VoiceRecorder? recorder) {
    if (recorder == _heard) return;
    _heard?.removeListener(_onRecorder);
    _heard = recorder?..addListener(_onRecorder);
    _isNearEnd = false;
  }

  void _onRecorder() {
    final recorder = _heard;
    if (recorder == null || !mounted) return;
    _level.value = recorder.levels.lastOrNull ?? 0;
    // A call, or another sound: the finger does not send that.
    if (recorder.phase == RecorderPhase.paused ||
        recorder.phase == RecorderPhase.full) {
      _recording.lock();
    }
    final isNearEnd = recorder.limit - recorder.duration <= _warning;
    if (isNearEnd != _isNearEnd) setState(() => _isNearEnd = isNearEnd);
  }

  /// The finger let go. While the system still asks, that is no answer to it.
  void _onLetGo() {
    final phase = _heard?.phase;
    if (phase == RecorderPhase.starting) return _recording.lock();
    if (phase != null) unawaited(_send());
  }

  Future<void> _send() async {
    if (_isBusy) return;
    final texts = AppLocalizations.of(context);
    final recording = _recording;
    final chatId = _chatId;
    final timeline = ref.read(timelineProvider(chatId).notifier);
    setState(() => _isBusy = true);
    final voice = await recording.take(chatId);
    var isStored = false;
    if (voice != null) {
      isStored = await timeline.sendVoice(
        NewAttachment(
          kind: AttachmentKind.voice,
          name: '${texts.attachmentVoice}.ogg',
          bytes: Stream.value(voice.bytes),
          size: voice.bytes.length,
          duration: voice.duration,
          waveform: voice.waveform,
        ),
      );
      isStored ? recording.settled(chatId) : recording.keep(chatId, voice);
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (isStored) widget.onSent();
    if (voice != null && !isStored) return widget.onSay(texts.voiceNotSent);
    widget.onDone();
  }

  Future<void> _discard() async {
    final texts = AppLocalizations.of(context);
    final recording = _recording;
    final chatId = _chatId;
    final voice = await recording.take(chatId);
    recording.settled(chatId);
    if (!mounted) return;
    widget.onDone();
    if (voice == null) return;
    widget.onSay(
      texts.voiceDiscarded,
      undo: () {
        // A new one has its place meanwhile.
        final now = ref.read(recordingProvider);
        if (now.live != null || now.kept.containsKey(chatId)) return;
        recording.keep(chatId, voice);
        _toPanel();
      },
    );
  }

  void _onProblem(RecorderProblem problem) {
    final texts = AppLocalizations.of(context);
    final system = ref.read(systemFilesProvider);
    widget.onDone();
    widget.onSay(
      switch (problem) {
        RecorderProblem.notAllowed => texts.voiceNotAllowed,
        RecorderProblem.noMicrophone => texts.voiceNoMicrophone,
        RecorderProblem.notEncoded => texts.voiceFailed,
      },
      way: problem == RecorderProblem.notAllowed && system.canOpenMicrophone
          ? (
              label: texts.noticesOpenSettings,
              go: () => unawaited(system.openMicrophone()),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = ref.watch(recordingProvider);
    ref.listen(recordingProvider.select((view) => view.problem), (_, problem) {
      if (problem == null) return;
      _onProblem(problem);
      scheduleMicrotask(_recording.forgetProblem);
    });
    final live = view.live?.chatId == _chatId ? view.live : null;
    final kept = view.kept[_chatId];
    _follow(live?.recorder);
    final hasPanel = (live != null || kept != null) && !widget.isEditing;
    final child = widget.builder(
      context,
      widget.isEditing || !widget.canRecord && !hasPanel
          ? null
          : AppVoiceInput(
              label: texts.actionRecordVoiceMessage,
              shortcut: isTouchPlatform
                  ? const []
                  : shortcutOf(context, AppAction.recordVoiceMessage),
              onStart: _isBusy ? null : _start,
              onSend: _onLetGo,
              onLock: _recording.lock,
              onDiscard: () => unawaited(_discard()),
              discardHint: texts.voiceSlide,
              isHeld: live?.isHeld ?? false,
              level: _level,
              panel: hasPanel
                  ? _Panel(
                      live: live,
                      kept: kept,
                      preview: view.preview,
                      focusNode: _focus,
                      isBusy: _isBusy,
                      canPlay: ref.watch(playerProvider).isAvailable,
                      onDiscard: () => unawaited(_discard()),
                      onSend: widget.canRecord
                          ? () => unawaited(_send())
                          : null,
                      onPause: _recording.pause,
                      onGoOn: () => unawaited(_recording.goOn()),
                      onPlay: () => unawaited(_recording.listen(_chatId)),
                    )
                  : null,
            ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (live != null && _isNearEnd && !widget.isEditing)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _EndNote(recorder: live.recorder),
          ),
        child,
      ],
    );
  }
}

/// How much time is left, before it is over.
class _EndNote extends StatelessWidget {
  const _EndNote({required this.recorder});

  final VoiceRecorder recorder;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: recorder,
      builder: (context, _) {
        final left = recorder.limit - recorder.duration;
        final isFull = recorder.phase == RecorderPhase.full;
        final text = isFull
            ? left <= Duration.zero
                  ? texts.voiceFull
                  : texts.voiceCut
            : texts.voiceLeft(
                texts.length(
                  Duration(seconds: (left.inMilliseconds / 1000).ceil()),
                ),
              );
        return Semantics(
          container: true,
          liveRegion: true,
          // Once, not every second.
          label: isFull
              ? text
              : texts.voiceLeft(texts.spokenLength(const Duration(minutes: 1))),
          excludeSemantics: true,
          child: AppNotice(icon: AppIcon(AppIcons.clock), text: text),
        );
      },
    );
  }
}

/// What stands in the field: a recording that runs, rests, or is not sent.
class _Panel extends StatelessWidget {
  const _Panel({
    required this.live,
    required this.kept,
    required this.preview,
    required this.focusNode,
    required this.isBusy,
    required this.canPlay,
    required this.onDiscard,
    required this.onSend,
    required this.onPause,
    required this.onGoOn,
    required this.onPlay,
  });

  final LiveRecording? live;
  final VoiceRecording? kept;
  final MediaPlayer? preview;
  final FocusNode focusNode;
  final bool isBusy;
  final bool canPlay;
  final VoidCallback onDiscard;
  final VoidCallback? onSend;
  final VoidCallback onPause;
  final VoidCallback onGoOn;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final recorder = live?.recorder;
    return ListenableBuilder(
      listenable: Listenable.merge([recorder, preview, preview?.position]),
      builder: (context, _) {
        final state = switch (recorder?.phase) {
          RecorderPhase.starting => AppRecorderState.starting,
          RecorderPhase.recording => AppRecorderState.recording,
          _ => AppRecorderState.resting,
        };
        final length = recorder?.duration ?? kept?.duration ?? Duration.zero;
        final preview = this.preview?.phase == PlayerPhase.ready
            ? this.preview
            : null;
        final at = preview?.position.value ?? Duration.zero;
        final isBegun =
            preview != null && !preview.hasEnded && at > Duration.zero;
        void step(int by) =>
            unawaited(preview?.seek(at + const Duration(seconds: 5) * by));
        return AppVoiceRecorder(
          state: state,
          focusNode: focusNode,
          isBusy: isBusy,
          isHeld: live?.isHeld ?? false,
          texts: (
            title: switch (state) {
              AppRecorderState.starting => texts.voiceStarting,
              AppRecorderState.recording => texts.voiceRecording,
              AppRecorderState.resting when recorder != null =>
                texts.voicePaused,
              AppRecorderState.resting => texts.voiceUnsent,
            },
            discard: texts.voiceDiscard,
            pause: state == AppRecorderState.recording
                ? texts.voicePause
                : texts.playPause,
            goOn: texts.voiceGoOn,
            play: texts.playPlay,
            send: texts.voiceSend,
          ),
          time: isBegun ? texts.playedOf(at, length) : texts.length(length),
          levels:
              recorder?.levels ??
              [
                for (final level in kept?.waveform ?? const <int>[])
                  level / loudest,
              ],
          value: preview == null || preview.hasEnded ? 1 : shareAt(at, length),
          isPlaying: preview?.isPlaying ?? false,
          place: preview == null ? null : texts.place(at, length),
          onDiscard: onDiscard,
          onPause: onPause,
          onGoOn: recorder?.phase == RecorderPhase.paused ? onGoOn : null,
          onPlay: canPlay ? onPlay : null,
          onSeek: preview == null
              ? null
              : (share) => unawaited(preview.seek(length * share)),
          onStep: preview == null ? null : step,
          onSend: onSend,
        );
      },
    );
  }
}
