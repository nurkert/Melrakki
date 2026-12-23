// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_haptics.dart';
import 'app_swipe.dart';

/// What a swipe to one side does.
@immutable
final class AppSwipeAction {
  const AppSwipeAction(this.label, this.icon, this.onSwiped);

  /// One short word.
  final String label;
  final AppIconData icon;
  final VoidCallback onSwiped;
}

/// A row with one action on each side. The row follows the finger, a field
/// behind it says what will happen, and a tick marks the point from which it
/// counts. Afterwards the row comes back: nothing goes by a swipe alone.
///
/// Only a shortcut: a menu offers the same.
class AppSwipeActions extends StatefulWidget {
  const AppSwipeActions({
    super.key,
    required this.towardsEnd,
    required this.towardsStart,
    required this.child,
  });

  final AppSwipeAction towardsEnd;
  final AppSwipeAction towardsStart;
  final Widget child;

  @override
  State<AppSwipeActions> createState() => _AppSwipeActionsState();
}

class _AppSwipeActionsState extends State<AppSwipeActions>
    with SingleTickerProviderStateMixin {
  /// From here it counts, and from here on it follows with resistance.
  static const _counts = 76.0;
  static const _free = 96.0;
  static const _gap = 4.0;

  /// How far the row is to the right of its place, in pixels.
  late final _at = AnimationController.unbounded(vsync: this);
  late final _right = _recognizer(AxisDirection.right);
  late final _left = _recognizer(AxisDirection.left);

  /// 1 to the right, -1 to the left, 0 at rest.
  int _side = 0;
  double _pulled = 0;
  bool _hasCounted = false;

  AppSwipeRecognizer _recognizer(AxisDirection towards) {
    final side = towards == AxisDirection.right ? 1 : -1;
    return AppSwipeRecognizer(
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
        },
      )
      ..towards = towards
      ..onStart = (() => _onStart(side))
      ..onUpdate = _onUpdate
      ..onEnd = _onEnd
      ..onCancel = (() => _release(0));
  }

  @override
  void dispose() {
    _right.dispose();
    _left.dispose();
    _at.dispose();
    super.dispose();
  }

  void _onStart(int side) {
    _at.stop();
    // From where it is, if it was still on its way back to the same side.
    _pulled = math.min(_free, math.max(0, _at.value * side));
    setState(() {
      _side = side;
      _hasCounted = false;
    });
  }

  void _onUpdate(double pixels) {
    _pulled = math.max(0, _pulled + pixels);
    final beyond = math.max(0.0, _pulled - _free);
    final away = math.min(_pulled, _free) + 40 * (1 - math.exp(-beyond / 60));
    _at.value = away * _side;
    final counts = away >= _counts;
    if (counts && !_hasCounted) AppHaptics.of(context).mark();
    if (counts != _hasCounted) setState(() => _hasCounted = counts);
  }

  void _onEnd(double velocity) {
    // Whoever flicks it back does not mean it.
    final counts = _hasCounted && velocity > -200;
    final action = _action(_side);
    _release(velocity);
    if (counts) action.onSwiped();
  }

  void _release(double velocity) {
    if (AppTheme.of(context).reduceMotion) {
      _at.value = 0;
      return setState(() => _side = 0);
    }
    unawaited(
      _at
          .animateWith(
            swipeSpring(
              from: _at.value,
              to: 0,
              // Never further out by itself.
              velocity: math.min(0.0, velocity) * _side,
              extent: 1,
            ),
          )
          .then((_) {
            if (mounted) setState(() => _side = 0);
          }),
    );
  }

  AppSwipeAction _action(int side) =>
      (side > 0) == (Directionality.of(context) == TextDirection.ltr)
      ? widget.towardsEnd
      : widget.towardsStart;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    return Listener(
      onPointerDown: (event) {
        // The leading edge of the screen belongs to going back.
        final at = isLtr
            ? event.position.dx - media.padding.left
            : media.size.width - media.padding.right - event.position.dx;
        if (at <= swipeEdge) return;
        _right.addPointer(event);
        _left.addPointer(event);
      },
      child: AnimatedBuilder(
        animation: _at,
        builder: (context, child) => Stack(
          children: [
            if (_side != 0)
              Positioned(
                top: 0,
                bottom: 0,
                left: _side > 0 ? 0 : null,
                right: _side < 0 ? 0 : null,
                width: math.max(0, _at.value * _side - _gap),
                child: IgnorePointer(
                  child: _Field(_action(_side), counts: _hasCounted),
                ),
              ),
            Transform.translate(offset: Offset(_at.value, 0), child: child),
          ],
        ),
        child: widget.child,
      ),
    );
  }
}

/// The ground that the row uncovers.
class _Field extends StatelessWidget {
  const _Field(this.action, {required this.counts});

  final AppSwipeAction action;
  final bool counts;

  static const _width = 68.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = counts ? colors.window : colors.text;
    return ExcludeSemantics(
      child: AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: counts ? colors.text : colors.fill,
          borderRadius: theme.radius(AppRadii.l),
        ),
        child: OverflowBox(
          minWidth: _width,
          maxWidth: _width,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(action.icon, color: color),
                  const SizedBox(height: 2),
                  Text(
                    action.label,
                    style: theme.text(
                      AppTextSizes.caption,
                      weight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
