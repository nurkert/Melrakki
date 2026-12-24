// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_haptics.dart';
import 'app_swipe.dart';

/// A finger pulls [child] towards the middle to answer it. It follows with
/// resistance, and a tick marks the point from which it counts.
///
/// Only a shortcut: a button or a menu offers the same.
class AppSwipeToReply extends StatefulWidget {
  const AppSwipeToReply({
    super.key,
    required this.towardsEnd,
    required this.onReply,
    required this.child,
  });

  /// Whether the middle lies towards the end of the line.
  final bool towardsEnd;
  final VoidCallback onReply;
  final Widget child;

  @override
  State<AppSwipeToReply> createState() => _AppSwipeToReplyState();
}

class _AppSwipeToReplyState extends State<AppSwipeToReply>
    with SingleTickerProviderStateMixin {
  /// The farthest that it follows, and from where it counts.
  static const _farthest = 88.0;
  static const _counts = 48.0;

  /// How far it is from its place, in pixels.
  late final _away = AnimationController.unbounded(vsync: this);
  late final AppSwipeRecognizer _swipe;

  /// How far the finger has gone.
  double _pulled = 0;
  bool _isHeld = false;
  bool _hasCounted = false;

  @override
  void initState() {
    super.initState();
    _swipe =
        AppSwipeRecognizer(
            supportedDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
            },
          )
          ..onStart = _onStart
          ..onUpdate = _onUpdate
          ..onEnd = _onEnd
          ..onCancel = (() => _release(0));
  }

  @override
  void dispose() {
    _swipe.dispose();
    _away.dispose();
    super.dispose();
  }

  void _onStart() {
    _away.stop();
    setState(() => _isHeld = true);
    // From where it is, if it was still on its way back.
    _pulled = -_farthest * math.log(1 - (_away.value / _farthest).clamp(0, .9));
    _hasCounted = false;
  }

  void _onUpdate(double pixels) {
    _pulled = math.max(0, _pulled + pixels);
    _away.value = _farthest * (1 - math.exp(-_pulled / _farthest));
    final counts = _away.value >= _counts;
    if (counts && !_hasCounted) AppHaptics.of(context).mark();
    if (counts != _hasCounted) setState(() => _hasCounted = counts);
  }

  void _onEnd(double velocity) {
    final counts = _hasCounted && velocity > -200;
    _release(velocity);
    if (counts) widget.onReply();
  }

  void _release(double velocity) {
    if (AppTheme.of(context).reduceMotion) {
      _away.value = 0;
      setState(() => _isHeld = false);
      return;
    }
    unawaited(
      _away
          .animateWith(
            swipeSpring(
              from: _away.value,
              to: 0,
              // Never further out by itself.
              velocity: math.min(0, velocity),
              extent: 1,
            ),
          )
          .then((_) {
            if (mounted) setState(() => _isHeld = false);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    final toRight = widget.towardsEnd == isLtr;
    _swipe.towards = toRight ? AxisDirection.right : AxisDirection.left;
    final media = MediaQuery.of(context);
    return Listener(
      onPointerDown: (event) {
        // The leading edge of the screen belongs to going back.
        final at = isLtr
            ? event.position.dx - media.padding.left
            : media.size.width - media.padding.right - event.position.dx;
        if (at > swipeEdge) _swipe.addPointer(event);
      },
      child: AnimatedBuilder(
        animation: _away,
        builder: (context, child) => Stack(
          clipBehavior: Clip.none,
          children: [
            Transform.translate(
              offset: Offset(toRight ? _away.value : -_away.value, 0),
              child: child,
            ),
            if (_isHeld)
              Positioned.fill(
                child: IgnorePointer(
                  child: Align(
                    alignment: toRight
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: Opacity(
                      opacity: (_away.value / _counts).clamp(0, 1),
                      child: AnimatedContainer(
                        duration: theme.duration(AppDurations.fast),
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _hasCounted ? colors.text : colors.tint,
                          shape: BoxShape.circle,
                        ),
                        child: AppIcon(
                          AppIcons.reply,
                          color: _hasCounted ? colors.window : colors.text,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        // Takes the whole width, so that the symbol stands at the edge.
        child: SizedBox(
          width: double.infinity,
          child: Align(
            heightFactor: 1,
            alignment: toRight ? Alignment.centerLeft : Alignment.centerRight,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
