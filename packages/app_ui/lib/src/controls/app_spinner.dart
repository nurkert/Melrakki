// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Something is being worked on. Stands still with reduced motion. Decoration
/// for screen readers: the text beside it says what happens.
class AppSpinner extends StatefulWidget {
  const AppSpinner({super.key, this.size = 20, this.color});

  final double size;
  final Color? color;

  @override
  State<AppSpinner> createState() => _AppSpinnerState();
}

class _AppSpinnerState extends State<AppSpinner>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: AppDurations.spin,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppTheme.of(context).reduceMotion) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _Arc(
          _turn,
          widget.color ?? AppTheme.of(context).colors.textMuted,
        ),
      ),
    ),
  );
}

/// A spinner that appears only if waiting takes long enough to be noticed.
class AppLateSpinner extends StatefulWidget {
  const AppLateSpinner({super.key});

  @override
  State<AppLateSpinner> createState() => _AppLateSpinnerState();
}

class _AppLateSpinnerState extends State<AppLateSpinner> {
  bool _isLate = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(AppDurations.late, () => setState(() => _isLate = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _isLate ? const AppSpinner() : const SizedBox();
}

class _Arc extends CustomPainter {
  _Arc(this.turn, this.color) : super(repaint: turn);

  final Animation<double> turn;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.shortestSide / 9;
    canvas.drawArc(
      (Offset.zero & size).deflate(width),
      turn.value * 2 * math.pi - math.pi / 2,
      1.5 * math.pi,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_Arc old) => color != old.color;
}
