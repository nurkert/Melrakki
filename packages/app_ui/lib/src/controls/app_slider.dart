// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';

/// How a screen reader says a place in something that lasts, and the places it
/// can step to.
typedef AppPlaceTexts = ({
  /// What is moved, such as "Position".
  String label,

  /// In words, such as "12 seconds of 42 seconds".
  String value,
  String later,
  String earlier,
});

/// Lets a finger, a mouse, the arrow keys or a screen reader move through
/// something that lasts. [builder] draws it.
///
/// While it is held it shows the place of the finger, not where the player
/// already is.
class AppScrub extends StatefulWidget {
  const AppScrub({
    super.key,
    required this.value,
    required this.texts,
    required this.onChanged,
    this.onStep,
    this.takesFocus = false,
    required this.builder,
  });

  /// From 0 to 1.
  final double value;
  final AppPlaceTexts texts;

  /// Called for every place on the way. Null while it cannot be moved.
  final ValueChanged<double>? onChanged;

  /// One step later or earlier, by 1 or -1.
  final ValueChanged<int>? onStep;

  /// Whether the Tab key stops here. In a conversation the message has the
  /// keys instead.
  final bool takesFocus;
  final Widget Function(
    BuildContext context,
    double value, {
    required bool isHeld,
  })
  builder;

  @override
  State<AppScrub> createState() => _AppScrubState();
}

class _AppScrubState extends State<AppScrub> {
  /// Below what a swipe to answer or to go back waits for: whoever begins on
  /// it means it.
  static const _slop = DeviceGestureSettings(touchSlop: 6);

  /// Null while nobody holds it.
  double? _held;
  bool _hasFocus = false;

  bool get _isRtl => Directionality.of(context) == TextDirection.rtl;

  void _moveTo(Offset at, {bool isOver = false}) {
    final width = context.size?.width ?? 0;
    if (width <= 0) return;
    final share = (at.dx / width).clamp(0.0, 1.0);
    final value = _isRtl ? 1 - share : share;
    setState(() => _held = isOver ? null : value);
    widget.onChanged?.call(value);
  }

  void _letGo() {
    if (_held != null) setState(() => _held = null);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final ahead = _isRtl ? -1 : 1;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight => ahead,
      LogicalKeyboardKey.arrowLeft => -ahead,
      _ => 0,
    };
    if (step == 0 || widget.onStep == null) return KeyEventResult.ignored;
    widget.onStep!(step);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final AppScrub(:texts, :onStep, :onChanged) = widget;
    final canMove = onChanged != null;
    Widget result = widget.builder(
      context,
      (_held ?? widget.value).clamp(0.0, 1.0),
      isHeld: _held != null,
    );
    result = RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        if (canMove) ...{
          HorizontalDragGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<
                HorizontalDragGestureRecognizer
              >(
                () => _ScrubRecognizer(debugOwner: this),
                (drag) => drag
                  ..dragStartBehavior = DragStartBehavior.down
                  ..onStart = ((d) => _moveTo(d.localPosition))
                  ..onUpdate = ((d) => _moveTo(d.localPosition))
                  ..onEnd = ((_) => _letGo())
                  ..onCancel = _letGo,
              ),
          TapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                () => TapGestureRecognizer(debugOwner: this),
                (tap) =>
                    tap
                      ..onTapUp = ((d) =>
                          _moveTo(d.localPosition, isOver: true)),
              ),
        },
      },
      child: MouseRegion(
        cursor: canMove ? SystemMouseCursors.click : MouseCursor.defer,
        child: result,
      ),
    );
    return Semantics(
      container: true,
      slider: true,
      enabled: canMove,
      label: texts.label,
      value: texts.value,
      increasedValue: texts.later,
      decreasedValue: texts.earlier,
      onIncrease: onStep == null ? null : () => onStep(1),
      onDecrease: onStep == null ? null : () => onStep(-1),
      excludeSemantics: true,
      child: Focus(
        canRequestFocus: widget.takesFocus && canMove,
        skipTraversal: !widget.takesFocus,
        onKeyEvent: _onKey,
        onFocusChange: (has) => setState(() => _hasFocus = has),
        child: AppFocusRing(
          isVisible:
              _hasFocus &&
              FocusManager.instance.highlightMode ==
                  FocusHighlightMode.traditional,
          radius: AppRadii.s,
          child: result,
        ),
      ),
    );
  }
}

class _ScrubRecognizer extends HorizontalDragGestureRecognizer {
  _ScrubRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    gestureSettings = _AppScrubState._slop;
    super.addAllowedPointer(event);
  }
}

/// A line that fills, with a knob to move it.
class AppSlider extends StatelessWidget {
  const AppSlider({
    super.key,
    required this.value,
    required this.texts,
    required this.onChanged,
    this.onStep,
    this.takesFocus = false,
    this.color,
    this.touch = false,
  });

  /// From 0 to 1.
  final double value;
  final AppPlaceTexts texts;

  /// See [AppScrub].
  final ValueChanged<double>? onChanged;
  final ValueChanged<int>? onStep;
  final bool takesFocus;

  /// Null is that of the text.
  final Color? color;

  /// Whether fingers use it.
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? AppTheme.of(context).colors.text;
    return AppScrub(
      value: value,
      texts: texts,
      onChanged: onChanged,
      onStep: onStep,
      takesFocus: takesFocus,
      builder: (context, value, {required isHeld}) => SizedBox(
        height: touch ? AppControlSizes.touch : AppControlSizes.compact,
        width: double.infinity,
        child: CustomPaint(
          painter: _Line(
            value: value,
            color: color,
            knob: isHeld ? 8 : 6,
            isRtl: Directionality.of(context) == TextDirection.rtl,
          ),
        ),
      ),
    );
  }
}

class _Line extends CustomPainter {
  const _Line({
    required this.value,
    required this.color,
    required this.knob,
    required this.isRtl,
  });

  final double value;
  final Color color;

  /// Its radius.
  final double knob;
  final bool isRtl;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    double x(double share) =>
        2 + (size.width - 4) * (isRtl ? 1 - share : share);
    final line = Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawLine(
        Offset(x(0), y),
        Offset(x(1), y),
        line..color = color.withValues(alpha: 0.22),
      )
      ..drawLine(Offset(x(0), y), Offset(x(value), y), line..color = color)
      ..drawCircle(
        Offset(x(value).clamp(knob, size.width - knob), y),
        knob,
        Paint()..color = color,
      );
  }

  @override
  bool shouldRepaint(_Line old) =>
      value != old.value ||
      color != old.color ||
      knob != old.knob ||
      isRtl != old.isRtl;
}
