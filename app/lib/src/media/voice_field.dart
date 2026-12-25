// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/composer_bars.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../shared/action_button.dart';
import 'attachment_texts.dart';
import 'playing.dart';
import 'recording.dart';
import 'sound_views.dart';

/// The ID of the bar with a recording that is finished and not sent.
const keptRecording = 'recording';

/// Reaches a [VoiceField] from outside.
class VoiceFieldController {
  _VoiceFieldState? _field;

  /// For the command.
  void start() => _field?._start(isHeld: false);

  /// For the way back of what was discarded.
  void bringBack() => _field?._bringBack();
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

  /// A word above the field, with a way on.
  final void Function(String text, {({String label, VoidCallback go})? way})
  onSay;

  final VoidCallback onSent;

  /// The field is free again.
  final VoidCallback onDone;

  /// Gets what stands above the field for it.
  final Widget Function(
    BuildContext context,
    AppVoiceInput? voice,
    List<ComposerBar> bars,
  )
  builder;

  @override
  ConsumerState<VoiceField> createState() => _VoiceFieldState();
}

class _VoiceFieldState extends ConsumerState<VoiceField> {
  /// Read at the beginning, because nothing can be read when it goes.
  late final Recording _recording;
  final _focus = FocusNode();
  final _level = ValueNotifier(0.0);
  VoiceRecorder? _heard;
  bool _isNearEnd = false;
  bool _hasEnded = false;

  String get _chatId => widget.chatId;

  @override
  void initState() {
    super.initState();
    _recording = ref.read(recordingProvider.notifier);
    widget.controller._field = this;
  }

  @override
  void didUpdateWidget(VoiceField oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.controller._field = this;
    if (widget.isEditing && !oldWidget.isEditing) _leave();
  }

  @override
  void dispose() {
    if (widget.controller._field == this) widget.controller._field = null;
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
    // The one that waits comes first, also from behind something else.
    if (ref.read(recordingProvider).kept.containsKey(_chatId)) {
      if (_focus.parent == null) {
        ref.read(openBarsProvider.notifier).open(_chatId);
      }
      return _toPanel();
    }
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
    _isNearEnd = _hasEnded = false;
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
    final isNearEnd = recorder.limit - recorder.duration <= Recording.warning;
    final hasEnded = recorder.phase == RecorderPhase.full;
    if ((isNearEnd, hasEnded) == (_isNearEnd, _hasEnded)) return;
    setState(() {
      _isNearEnd = isNearEnd;
      _hasEnded = hasEnded;
    });
  }

  /// The finger let go. While the system still asks, that is no answer to it,
  /// and what ended otherwise is not the finger's any more.
  void _onLetGo() {
    final live = ref.read(recordingProvider).live;
    if (live == null || live.chatId != _chatId || !live.isHeld) return;
    live.recorder.phase == RecorderPhase.recording
        ? unawaited(_send())
        : _recording.lock();
  }

  Future<void> _send() async {
    final texts = AppLocalizations.of(context);
    final isStored = await _recording.send(
      _chatId,
      name: texts.attachmentVoice,
    );
    if (!mounted) return;
    if (isStored ?? false) widget.onSent();
    if (isStored == false) return widget.onSay(texts.voiceNotSent);
    widget.onDone();
  }

  Future<void> _discard() async {
    final view = ref.read(recordingProvider);
    final live = view.live;
    final length = live?.chatId == _chatId
        ? live!.recorder.duration
        : view.kept[_chatId]?.duration;
    if (length != null && length >= Recording.long) {
      // Nothing more is recorded while it is asked.
      _recording
        ..lock()
        ..pause();
      if (!await _askToDiscard(length) || !mounted) return;
    }
    widget.onBegin();
    await _recording.discard(_chatId, undo: AppDurations.undo);
    if (mounted) widget.onDone();
  }

  Future<bool> _askToDiscard(Duration length) async {
    final texts = AppLocalizations.of(context);
    final sure = await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (context) => AppDialog(
        title: texts.voiceAskTitle,
        closeLabel: texts.close,
        actions: [
          AppButton(
            label: texts.voiceAskKeep,
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
          ),
          AppButton(
            label: texts.voiceAskDiscard,
            kind: AppButtonKind.danger,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            texts.voiceAskText(texts.length(length)),
            style: AppTheme.of(context).text(AppTextSizes.body),
          ),
        ),
      ),
    );
    return sure ?? false;
  }

  void _bringBack() {
    _recording.bringBack();
    _toPanel();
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
    final isOnWay = view.onWay.contains(_chatId);
    final isListOpen = ref.watch(openBarsProvider) == _chatId;
    final canPlay = ref.watch(playerProvider).isAvailable;
    final lanes = ref.watch(lanesProvider(_chatId));
    Widget panel({bool isTight = false}) => _Panel(
      lane: lanes.selected == null
          ? null
          : texts.laneTitle(context, lanes, lanes.selected!.threadId),
      isTight: isTight,
      onEscape: isListOpen
          ? () => ref.read(openBarsProvider.notifier).close(_chatId)
          : null,
      live: live,
      kept: kept,
      preview: view.preview,
      focusNode: _focus,
      isBusy: isOnWay,
      canPlay: canPlay,
      onDiscard: () => unawaited(_discard()),
      onSend: widget.canRecord ? () => unawaited(_send()) : null,
      onPause: _recording.pause,
      onGoOn: () => unawaited(_recording.goOn()),
      onPlay: () => unawaited(_recording.listen(_chatId)),
    );
    return widget.builder(
      context,
      // One that waits has to go first.
      widget.isEditing || !widget.canRecord && live == null || kept != null
          ? null
          : AppVoiceInput(
              label: texts.actionRecordVoiceMessage,
              shortcut: isTouchPlatform
                  ? const []
                  : shortcutOf(context, AppAction.recordVoiceMessage),
              onStart: isOnWay ? null : _start,
              onSend: _onLetGo,
              onLock: _recording.lock,
              onDiscard: () => unawaited(_discard()),
              discardHint: texts.voiceSlide,
              isHeld: live?.isHeld ?? false,
              level: _level,
              panel: live == null ? null : panel(),
            ),
      [
        if (live != null && (_isNearEnd || _hasEnded) && !widget.isEditing)
          (
            // Once it is over there is no hurry any more.
            rank: _hasEnded ? BarRank.recording : BarRank.limit,
            bar: AppComposerBar(
              id: _hasEnded ? 'ended' : 'limit',
              name: _hasEnded ? texts.barEnded : texts.barLimit,
              room: 66,
              build: (_, {required isTight}) =>
                  _EndNote(recorder: live.recorder, isTight: isTight),
            ),
          ),
        // While a message is changed the field is needed for that.
        if (live == null && kept != null && !widget.isEditing)
          (
            rank: BarRank.recording,
            bar: AppComposerBar(
              id: keptRecording,
              name: texts.voiceUnsent,
              room: 82,
              warns: true,
              build: (_, {required isTight}) => panel(isTight: isTight),
            ),
          ),
      ],
    );
  }
}

/// How much time is left, before it is over.
class _EndNote extends StatelessWidget {
  const _EndNote({required this.recorder, required this.isTight});

  final VoiceRecorder recorder;
  final bool isTight;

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
            : texts.voiceLeft(texts.length(Recording.wholeSeconds(left)));
        return Semantics(
          container: true,
          liveRegion: true,
          // Once, not every second.
          label: isFull
              ? text
              : texts.voiceLeft(texts.spokenLength(Recording.warning)),
          excludeSemantics: true,
          child: isTight
              ? AppNoticeLine(
                  icon: AppIcon(AppIcons.clock),
                  isTight: true,
                  text: text,
                  onPressed: null,
                )
              : AppNotice(icon: AppIcon(AppIcons.clock), text: text),
        );
      },
    );
  }
}

/// The controls of a recording: in the field while it runs or rests, above it
/// once it is finished and not sent.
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
    this.onEscape,
    this.isTight = false,
    this.lane,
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
  final VoidCallback? onEscape;
  final bool isTight;

  /// Where it goes, in a chat with more than one lane.
  final String? lane;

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
        // Seen here too, because the sentence about it can have to wait.
        final left =
            state == AppRecorderState.recording &&
                recorder!.limit - length <= Recording.warning
            ? Recording.wholeSeconds(recorder.limit - length)
            : null;
        final preview = this.preview?.phase == PlayerPhase.ready
            ? this.preview
            : null;
        final at = preview?.position.value ?? Duration.zero;
        final isBegun =
            preview != null && !preview.hasEnded && at > Duration.zero;
        void step(int by) => unawaited(preview?.seek(at + Playing.step * by));
        final controls = AppVoiceRecorder(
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
            // The tabs stay beside it and can still change that.
            send: lane == null ? texts.voiceSend : '${texts.voiceSend}. $lane',
          ),
          unsent: live == null && isTight ? texts.barNotSent : null,
          time: left != null
              ? '\u2212${texts.length(left)}'
              : isBegun
              ? texts.playedOf(at, length)
              : texts.length(length),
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
          onEscape: onEscape,
          onPause: onPause,
          onGoOn: recorder?.phase == RecorderPhase.paused ? onGoOn : null,
          onPlay: canPlay ? onPlay : null,
          onSeek: preview == null
              ? null
              : (share) => unawaited(preview.seek(length * share)),
          onStep: preview == null ? null : step,
          onSend: onSend,
        );
        return live == null
            ? AppUnsentVoice(recorder: controls, isTight: isTight)
            : controls;
      },
    );
  }
}
