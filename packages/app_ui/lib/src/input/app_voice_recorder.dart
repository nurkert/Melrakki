// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../controls/app_slider.dart';
import '../controls/app_spinner.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../timeline/app_voice_message.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import 'app_text_input.dart' show isTouchPlatform;

/// The microphone in an [AppComposer], and what stands in its place while
/// somebody records.
@immutable
final class AppVoiceInput {
  const AppVoiceInput({
    required this.label,
    this.shortcut = const [],
    required this.onStart,
    required this.onSend,
    required this.onLock,
    required this.onDiscard,
    required this.discardHint,
    this.panel,
    this.isHeld = false,
    this.level,
  });

  final String label;
  final List<String> shortcut;

  /// Begins, by a finger that stays on the button or by a click. Null while
  /// nothing can be sent.
  final void Function({required bool isHeld})? onStart;

  /// The finger was lifted.
  final VoidCallback onSend;

  /// It goes on without the finger.
  final VoidCallback onLock;
  final VoidCallback onDiscard;

  /// Beside the finger, such as "Slide to discard".
  final String discardHint;

  /// An [AppVoiceRecorder] in place of the field. Null while nobody records.
  final Widget? panel;

  /// Whether a finger holds the button.
  final bool isHeld;

  /// How loud it is now, from 0 to 1.
  final ValueListenable<double>? level;
}

/// The microphone at the end of the field.
///
/// A finger that stays on it speaks, and sends by letting go. Towards the
/// start of the line it discards, upwards it locks: then both hands are free. A
/// short touch, a click or a key locks at once, and so does a finger that is
/// lifted on its way somewhere: only one near the button sends.
class AppVoiceButton extends StatefulWidget {
  const AppVoiceButton({
    super.key,
    required this.voice,
    required this.onSlide,
    required this.isListening,
  });

  final AppVoiceInput voice;

  /// From 0 to 1, how far the finger is on its way to discard.
  final ValueChanged<double> onSlide;

  /// Whether a finger holds it, and something is recorded.
  final bool isListening;

  @override
  State<AppVoiceButton> createState() => _AppVoiceButtonState();
}

class _AppVoiceButtonState extends State<AppVoiceButton> {
  /// So far does a finger go before it counts.
  static const _toDiscard = 110.0;
  static const _toLock = 76.0;

  /// From this part of a way on, lifting the finger sends nothing.
  static const _doubt = 0.5;

  /// The finger that holds it.
  int? _pointer;

  /// Whether the last press was one. The tap that it ends with was heard by its
  /// lifting already.
  bool _isFinger = false;
  Offset _start = Offset.zero;
  Duration _since = Duration.zero;
  double _up = 0;

  @override
  void didUpdateWidget(AppVoiceButton old) {
    super.didUpdateWidget(old);
    // It ended without the finger, for example by a call.
    if (old.isListening && !widget.isListening) _pointer = null;
  }

  @override
  void dispose() {
    // Its lifting is still told to a button that is gone already.
    _pointer = null;
    super.dispose();
  }

  void _onDown(PointerDownEvent event) {
    _isFinger = switch (event.kind) {
      PointerDeviceKind.touch || PointerDeviceKind.stylus => true,
      _ => false,
    };
    final onStart = widget.voice.onStart;
    if (!_isFinger || _pointer != null || onStart == null) return;
    _pointer = event.pointer;
    _start = event.position;
    _since = event.timeStamp;
    AppHaptics.of(context).mark();
    widget.onSlide(0);
    setState(() => _up = 0);
    onStart(isHeld: true);
  }

  /// How far a finger at [place] is on both ways, from 0 to 1. The larger one
  /// counts at every moment: a thumb rolls before it slides. In between neither
  /// does, and nothing jumps.
  ({double aside, double up}) _waysTo(Offset place) {
    final moved = place - _start;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final aside = math.max(0.0, isRtl ? moved.dx : -moved.dx);
    final up = math.max(0.0, -moved.dy);
    double share(double way, double other, double whole) =>
        (math.min(way, 2 * (way - other)) / whole).clamp(0.0, 1.0);
    return (aside: share(aside, up, _toDiscard), up: share(up, aside, _toLock));
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final (:aside, :up) = _waysTo(event.position);
    if (up != _up) setState(() => _up = up);
    widget.onSlide(aside);
    if (aside < 1 && up < 1) return;
    AppHaptics.of(context).mark();
    _letGo();
    aside == 1 ? widget.voice.onDiscard() : widget.voice.onLock();
  }

  void _letGo() {
    _pointer = null;
    widget.onSlide(0);
    setState(() => _up = 0);
  }

  /// The tap comes with the same event, whatever comes later is another one.
  void _forgetFinger() => scheduleMicrotask(() => _isFinger = false);

  void _onUp(PointerUpEvent event) {
    _forgetFinger();
    if (event.pointer != _pointer) return;
    final (:aside, :up) = _waysTo(event.position);
    final isNear =
        aside < _doubt &&
        up < _doubt &&
        (event.position - _start).distance < _toDiscard * _doubt;
    _letGo();
    // A touch means the button, not somebody who had nothing to say. Further
    // away nobody knows what was meant, and what is sent is sent.
    isNear && event.timeStamp - _since >= AppDurations.hint
        ? widget.voice.onSend()
        : widget.voice.onLock();
  }

  void _onCancel(PointerCancelEvent event) {
    _forgetFinger();
    if (event.pointer != _pointer) return;
    _letGo();
    // The system took the finger, for example for a question about the
    // microphone. That is no decision to send anything.
    widget.voice.onLock();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final voice = widget.voice;
    final isHeld = _pointer != null || widget.isListening;
    const size = AppControlSizes.touch;
    final button = AppPressable(
      label: voice.label,
      // Fingers are heard above, from the moment they touch it.
      onPressed: voice.onStart == null
          ? null
          : () {
              if (!isHeld && !_isFinger) voice.onStart!(isHeld: false);
            },
      shrinks: false,
      builder: (context, state) => AnimatedScale(
        scale: isHeld && !theme.reduceMotion ? 1.3 : 1,
        duration: theme.duration(AppDurations.fast),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: theme.duration(AppDurations.fast),
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isHeld
                ? colors.accent
                : state.hovered
                ? colors.hover
                : const Color(0x00000000),
            shape: BoxShape.circle,
          ),
          child: AppIcon(
            AppIcons.mic,
            color: isHeld ? colors.onAccent : colors.text,
          ),
        ),
      ),
    );
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onCancel,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (widget.isListening && !theme.reduceMotion)
            // It hears something.
            Positioned.fill(
              child: IgnorePointer(
                child: ValueListenableBuilder(
                  valueListenable: voice.level ?? const _Silence(),
                  builder: (context, level, child) => AnimatedScale(
                    scale: 1.35 + level * 0.6,
                    duration: AppDurations.fast,
                    child: child,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.accent.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          if (widget.isListening)
            Positioned(
              bottom: size + 22,
              child: IgnorePointer(child: _LockHint(share: _up)),
            ),
          // A finger that stays on it would bring the tooltip.
          if (isTouchPlatform)
            button
          else
            AppTooltip(
              text: voice.label,
              shortcut: voice.shortcut,
              child: button,
            ),
        ],
      ),
    );
  }
}

class _Silence extends ValueListenable<double> {
  const _Silence();

  @override
  double get value => 0;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Above the finger: a lock that closes as it comes near.
class _LockHint extends StatelessWidget {
  const _LockHint({required this.share});

  final double share;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.of(context).colors;
    return AppGlass(
      isSolid: true,
      child: SizedBox(
        width: AppControlSizes.regular,
        height: 74,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Transform.translate(
              offset: Offset(0, 8 * share),
              child: AppIcon(
                share < 0.5 ? AppIcons.unlocked : AppIcons.lock,
                color: colors.text,
              ),
            ),
            const SizedBox(height: 4),
            Opacity(
              opacity: 1 - share,
              child: AppIcon(
                AppIcons.above,
                size: AppTextSizes.title,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum AppRecorderState {
  /// The microphone is on its way, or the system asks for it.
  starting,
  recording,

  /// It can be heard, sent and mostly continued.
  resting,
}

/// What is said by an [AppVoiceRecorder].
typedef AppRecorderTexts = ({
  /// The whole of it for a screen reader, such as "Recording a voice message".
  String title,
  String discard,
  String pause,
  String goOn,
  String play,
  String send,
});

/// Stands in place of the field while somebody records a voice message, or has
/// one that is not sent yet.
class AppVoiceRecorder extends StatefulWidget {
  const AppVoiceRecorder({
    super.key,
    required this.state,
    required this.texts,
    required this.time,
    required this.levels,
    this.value = 0,
    this.isPlaying = false,
    this.place,
    this.isHeld = false,
    this.isBusy = false,
    this.unsent,
    this.focusNode,
    this.onDiscard,
    this.onEscape,
    this.onPause,
    this.onGoOn,
    this.onPlay,
    this.onSeek,
    this.onStep,
    this.onSend,
  });

  final AppRecorderState state;
  final AppRecorderTexts texts;
  final String time;
  final List<double> levels;

  /// While it is listened to, from 0 to 1.
  final double value;
  final bool isPlaying;
  final AppPlaceTexts? place;

  /// A finger holds the button beside it, so there are no others.
  final bool isHeld;

  /// It is being stored.
  final bool isBusy;

  /// On one line without a waveform: in a few words that it is not sent yet.
  final String? unsent;
  final FocusNode? focusNode;
  final VoidCallback? onDiscard;

  /// What Esc does while something else has to go first. Null discards.
  final VoidCallback? onEscape;
  final VoidCallback? onPause;

  /// Records on. Null if that is over.
  final VoidCallback? onGoOn;

  /// Null where nothing can be played.
  final VoidCallback? onPlay;
  final ValueChanged<double>? onSeek;
  final ValueChanged<int>? onStep;
  final VoidCallback? onSend;

  @override
  State<AppVoiceRecorder> createState() => _AppVoiceRecorderState();
}

class _AppVoiceRecorderState extends State<AppVoiceRecorder> {
  /// With less nobody recognises anything in it.
  static const _leastWave = 28.0;

  /// Fixed keys, because they mean something only here.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final AppVoiceRecorder(:state, :onStep) = widget;
    final action = switch (event.logicalKey) {
      LogicalKeyboardKey.escape => widget.onEscape ?? widget.onDiscard,
      // A button takes these for itself.
      LogicalKeyboardKey.enter ||
      LogicalKeyboardKey.numpadEnter when node.hasPrimaryFocus => widget.onSend,
      LogicalKeyboardKey.space when node.hasPrimaryFocus =>
        state == AppRecorderState.recording ? widget.onPause : widget.onPlay,
      LogicalKeyboardKey.arrowLeft when onStep != null => () => onStep(-1),
      LogicalKeyboardKey.arrowRight when onStep != null => () => onStep(1),
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    if (event is KeyDownEvent) action();
    return KeyEventResult.handled;
  }

  Widget _button((AppIconData, String) what, VoidCallback? onPressed) =>
      AppIconButton(
        icon: AppIcon(what.$1),
        label: what.$2,
        touch: true,
        onPressed: onPressed,
      );

  /// How wide [text] is on one line.
  double _widthOf(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    // Rounding must not cut the last letter.
    return width.ceilToDouble() + 1;
  }

  Widget get _play => _button((
    widget.isPlaying ? AppIcons.pause : AppIcons.play,
    widget.isPlaying ? widget.texts.pause : widget.texts.play,
  ), widget.onPlay);

  /// That it is not sent, and how long it is as far as there is room. Where
  /// there is none for a button beside it, the words play it.
  Widget _unsent(BuildContext context, double room, Widget send) {
    final theme = AppTheme.of(context);
    final unsent = widget.unsent!;
    final all = '$unsent · ${widget.time}';
    final style = countingStyle(
      theme.text(AppTextSizes.small, weight: FontWeight.w600),
    );
    const button = AppControlSizes.touch;
    final beside = room - 2 * button - 12;
    final hasPlay =
        widget.onPlay != null &&
        beside - button >= _widthOf(context, unsent, style);
    final free = hasPlay ? beside - button : beside;
    final hasTwoLines =
        MediaQuery.textScalerOf(context).scale(AppTextSizes.small) * 2.6 <=
        button;
    final Widget text = _widthOf(context, all, style) <= free
        ? Text(all, maxLines: 1, style: style)
        : Text(
            hasTwoLines ? '$unsent\n${widget.time}' : unsent,
            maxLines: hasTwoLines ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: style.copyWith(height: 1.3),
          );
    return Row(
      children: [
        _button((AppIcons.trash, widget.texts.discard), widget.onDiscard),
        if (hasPlay) _play,
        const SizedBox(width: 6),
        Expanded(
          child: hasPlay || widget.onPlay == null
              ? text
              : Semantics(
                  value: '$unsent, ${widget.time}',
                  child: AppPressable(
                    label: widget.isPlaying
                        ? widget.texts.pause
                        : widget.texts.play,
                    onPressed: widget.onPlay,
                    radius: AppRadii.xs,
                    builder: (context, state) => Container(
                      height: button,
                      alignment: AlignmentDirectional.centerStart,
                      child: text,
                    ),
                  ),
                ),
        ),
        const SizedBox(width: 6),
        send,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final AppVoiceRecorder(:state, :texts, :isHeld) = widget;
    final isRecording = state == AppRecorderState.recording;
    final isStarting = state == AppRecorderState.starting;
    final time = Text(
      widget.time,
      style: countingStyle(theme.text(AppTextSizes.body)),
    );
    final mark = isStarting
        ? const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: AppLateSpinner(),
          )
        : _RecordingMark(isOn: isRecording);
    final Widget content;
    if (isHeld) {
      content = LayoutBuilder(
        builder: (context, room) => Row(
          children: [
            const SizedBox(width: 12),
            mark,
            const SizedBox(width: 8),
            // Beside a long hint there may be room for nothing else.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(0, room.maxWidth - 42),
              ),
              child: FittedBox(fit: BoxFit.scaleDown, child: time),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppWaveform(
                levels: widget.levels,
                color: colors.text,
                isLive: true,
              ),
            ),
          ],
        ),
      );
    } else {
      final wave = state == AppRecorderState.resting && widget.place != null
          ? AppScrub(
              value: widget.value,
              texts: widget.place!,
              onChanged: widget.onSeek,
              onStep: widget.onStep,
              builder: (context, value, {required isHeld}) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: AppWaveform(
                  levels: widget.levels,
                  color: colors.text,
                  value: value,
                ),
              ),
            )
          : AppWaveform(
              levels: widget.levels,
              color: colors.text,
              isLive: state != AppRecorderState.resting,
            );
      final buttons = isRecording || widget.onGoOn != null ? 4 : 3;
      final send = AppTooltip(
        text: texts.send,
        child: AppPressable(
          label: texts.send,
          onPressed: widget.isBusy || isStarting ? null : widget.onSend,
          builder: (context, state) => Container(
            width: AppControlSizes.touch,
            height: AppControlSizes.touch,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.accent,
              shape: BoxShape.circle,
            ),
            child: AppIcon(
              AppIcons.send,
              size: AppTextSizes.heading,
              color: colors.onAccent,
            ),
          ),
        ),
      );
      content = LayoutBuilder(
        builder: (context, room) {
          if (widget.unsent != null) {
            return _unsent(context, room.maxWidth, send);
          }
          final free = math.max(
            0.0,
            room.maxWidth - buttons * AppControlSizes.touch - 20,
          );
          // The time says more than the waveform, which goes before the time
          // gets small.
          final needed = _widthOf(context, widget.time, time.style!);
          final hasWave = free - needed >= _leastWave;
          return Row(
            children: [
              _button((AppIcons.trash, texts.discard), widget.onDiscard),
              if (state == AppRecorderState.resting && widget.onPlay != null)
                _play
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: mark,
                ),
              const SizedBox(width: 4),
              Expanded(child: hasWave ? wave : const SizedBox()),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: free),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: needed <= free
                      ? time
                      : Text(
                          widget.time,
                          style: countingStyle(theme.text(AppTextSizes.small)),
                        ),
                ),
              ),
              const SizedBox(width: 6),
              if (isRecording)
                _button((AppIcons.pause, texts.pause), widget.onPause)
              else if (widget.onGoOn != null)
                _button((AppIcons.mic, texts.goOn), widget.onGoOn),
              send,
            ],
          );
        },
      );
    }
    return AppOwnEscape(
      child: Focus(
        focusNode: widget.focusNode,
        onKeyEvent: _onKey,
        child: Builder(
          builder: (context) => Semantics(
            container: true,
            explicitChildNodes: true,
            liveRegion: true,
            // The time runs too fast to be read aloud with it.
            label: texts.title,
            child: AppFocusRing(
              isVisible:
                  !isTouchPlatform &&
                  Focus.of(context).hasPrimaryFocus &&
                  FocusManager.instance.highlightMode ==
                      FocusHighlightMode.traditional,
              radius: AppRadii.xxl,
              child: SizedBox(
                height: math.max(
                  AppControlSizes.touch,
                  MediaQuery.textScalerOf(context).scale(AppTextSizes.body) *
                      1.4,
                ),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A recording that is not sent yet. It stands above the field, which stays
/// free: somebody may have to write something else first.
class AppUnsentVoice extends StatelessWidget {
  const AppUnsentVoice({
    super.key,
    required this.recorder,
    this.isTight = false,
  });

  final AppVoiceRecorder recorder;

  /// On one line. The recorder has to say itself that it is not sent, see
  /// [AppVoiceRecorder.unsent].
  final bool isTight;

  @override
  Widget build(BuildContext context) => AppGlass(
    radius: AppRadii.xl,
    isSolid: true,
    padding: isTight ? EdgeInsets.zero : const EdgeInsets.fromLTRB(5, 8, 5, 5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!isTight)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            // Its recorder says it to a screen reader.
            child: ExcludeSemantics(
              child: Text(
                recorder.texts.title,
                style: AppTheme.of(context)
                    .text(AppTextSizes.small, weight: FontWeight.w600),
              ),
            ),
          ),
        // The same one when the line above goes.
        KeyedSubtree(key: const ValueKey('recorder'), child: recorder),
      ],
    ),
  );
}

/// A point that breathes while the microphone listens.
class _RecordingMark extends StatefulWidget {
  const _RecordingMark({required this.isOn});

  final bool isOn;

  @override
  State<_RecordingMark> createState() => _RecordingMarkState();
}

class _RecordingMarkState extends State<_RecordingMark>
    with SingleTickerProviderStateMixin {
  late final _breath = AnimationController(
    vsync: this,
    duration: AppDurations.spin,
  );

  void _update() {
    final moves = widget.isOn && !AppTheme.of(context).reduceMotion;
    if (moves == _breath.isAnimating) return;
    moves ? _breath.repeat(reverse: true) : _breath.value = 0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update();
  }

  @override
  void didUpdateWidget(_RecordingMark old) {
    super.didUpdateWidget(old);
    _update();
  }

  @override
  void dispose() {
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.of(context).colors;
    return FadeTransition(
      opacity: Tween(
        begin: 1.0,
        end: 0.35,
      ).animate(CurvedAnimation(parent: _breath, curve: Curves.easeInOut)),
      child: SizedBox(
        width: 10,
        height: 10,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: widget.isOn ? colors.unreadDot : null,
            border: widget.isOn
                ? null
                : Border.all(color: colors.textMuted, width: 2),
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}
