// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The state a pressable passes to its builder.
typedef PressableState = ({bool hovered, bool pressed, bool focused});

/// Behaviour that every control shares: immediate feedback on press, hover,
/// a visible keyboard focus, activation with Enter and Space, semantics.
class AppPressable extends StatefulWidget {
  const AppPressable({
    super.key,
    required this.onPressed,
    this.label,
    this.selected,
    this.radius = AppRadii.full,
    this.focusNode,
    this.autofocus = false,
    this.minSize = 0,
    this.ringGap = 2,
    this.reach = EdgeInsets.zero,
    this.shrinks = true,
    this.role,
    this.spokenActions = const {},
    required this.builder,
  });

  /// Null disables the control.
  final VoidCallback? onPressed;

  /// Read aloud. Needed when the content is not text.
  final String? label;

  /// For choices. Null means that this is a plain button.
  final bool? selected;

  /// One of [AppRadii], for the focus ring.
  final double radius;
  final FocusNode? focusNode;
  final bool autofocus;

  /// The smallest area that reacts. Touch controls use [AppControlSizes.touch].
  final double minSize;

  /// From the edge to the focus ring. Negative draws it inside, for controls
  /// that touch the edge of the window.
  final double ringGap;

  /// Reacts this far around what is drawn, for controls near an edge.
  final EdgeInsets reach;

  /// Whether pressing makes it a little smaller. Not for areas that touch an
  /// edge, which would come away from it.
  final bool shrinks;

  /// What a screen reader calls it. Null means a button.
  final SemanticsRole? role;

  /// Named actions of a screen reader, for what else is a gesture.
  final Map<String, VoidCallback> spokenActions;
  final Widget Function(BuildContext context, PressableState state) builder;

  @override
  State<AppPressable> createState() => _AppPressableState();
}

class _AppPressableState extends State<AppPressable> {
  /// A key that is held is one press. Otherwise it would go on in what the press
  /// has opened, and answer a question there that nobody has read.
  static const _keys = <ShortcutActivator, Intent>{
    SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
        ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false):
        ActivateIntent(),
    SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
        ActivateIntent(),
    // The repeats, which the app would take for a press as well.
    SingleActivator(LogicalKeyboardKey.enter): DoNothingIntent(),
    SingleActivator(LogicalKeyboardKey.numpadEnter): DoNothingIntent(),
    SingleActivator(LogicalKeyboardKey.space): DoNothingIntent(),
  };

  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  bool get _enabled => widget.onPressed != null;

  void _press(bool down) {
    if (_pressed != down) setState(() => _pressed = down);
  }

  @override
  void didUpdateWidget(AppPressable old) {
    super.didUpdateWidget(old);
    if (!_enabled) _pressed = _hovered = false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final pressed = _pressed && _enabled;
    Widget content = widget.builder(context, (
      hovered: _hovered && _enabled,
      pressed: pressed,
      focused: _focused,
    ));
    content = AnimatedScale(
      scale: pressed && widget.shrinks && !theme.reduceMotion ? 0.965 : 1,
      duration: theme.duration(
        pressed ? AppDurations.press : AppDurations.base,
      ),
      curve: Curves.easeOutCubic,
      child: content,
    );
    // Without motion, dimming still confirms the press.
    final opacity = !_enabled
        ? 0.4
        : pressed && theme.reduceMotion
        ? 0.7
        : 1.0;
    return Semantics(
      container: true,
      role: widget.role,
      button: widget.role == null,
      customSemanticsActions: {
        for (final MapEntry(:key, :value) in widget.spokenActions.entries)
          CustomSemanticsAction(label: key): value,
      },
      enabled: _enabled,
      selected: widget.selected,
      label: widget.label,
      excludeSemantics: widget.label != null,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        enabled: _enabled,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        mouseCursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        shortcuts: _keys,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onPressed?.call(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: _enabled ? (_) => _press(true) : null,
          onTapUp: _enabled ? (_) => _press(false) : null,
          onTapCancel: _enabled ? () => _press(false) : null,
          onTap: widget.onPressed,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: widget.minSize,
              minHeight: widget.minSize,
            ),
            child: Padding(
              padding: widget.reach,
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Opacity(
                  opacity: opacity,
                  child: CustomPaint(
                    foregroundPainter: _focused
                        ? _FocusRing(
                            theme.colors.accent,
                            theme.radius(widget.radius),
                            widget.ringGap,
                          )
                        : null,
                    child: content,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The ring of the keyboard focus around something that is not a control.
class AppFocusRing extends StatelessWidget {
  const AppFocusRing({
    super.key,
    required this.isVisible,
    required this.radius,
    required this.child,
  });

  final bool isVisible;

  /// One of [AppRadii].
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return CustomPaint(
      foregroundPainter: isVisible
          ? _FocusRing(theme.colors.accent, theme.radius(radius))
          : null,
      child: child,
    );
  }
}

/// Drawn outside the control, so it never changes the layout.
class _FocusRing extends CustomPainter {
  const _FocusRing(this.color, this.radius, [this.gap = 2]);

  final Color color;
  final BorderRadius radius;
  final double gap;

  static const _width = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = radius
        .toRRect(Offset.zero & size)
        .scaleRadii()
        .inflate(gap + _width / 2);
    canvas.drawRRect(
      shape,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = _width,
    );
  }

  @override
  bool shouldRepaint(_FocusRing old) =>
      color != old.color || radius != old.radius || gap != old.gap;
}

/// Heights of controls.
abstract final class AppControlSizes {
  static const double compact = 32;
  static const double regular = 42;

  /// Apple and Google recommend at least this for fingers.
  static const double touch = 44;
}
