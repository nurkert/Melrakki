// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The surface of a floating control. Frosted, or solid when the person or the
/// system asks for less transparency. The refracting level follows later.
class AppGlass extends StatelessWidget {
  const AppGlass({
    super.key,
    this.radius = AppRadii.full,
    this.padding = EdgeInsets.zero,
    this.isSolid = false,
    required this.child,
  });

  final double radius;
  final EdgeInsetsGeometry padding;

  /// Without anything shining through, for a control that lies on text.
  final bool isSolid;
  final Widget child;

  // More saturation, as light through real glass has.
  static const _vivid = ColorFilter.matrix([
    1.394, -0.358, -0.036, 0, 0, //
    -0.106, 1.142, -0.036, 0, 0,
    -0.106, -0.358, 1.464, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final corners = theme.radius(radius);
    final solid = isSolid || theme.reduceTransparency;
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? colors.dialog : colors.glass,
        borderRadius: corners,
        border: Border.all(color: colors.glassRim.first.color, width: 0.5),
      ),
      child: Padding(padding: padding, child: child),
    );
    return CustomPaint(
      painter: _ShadowAround(theme.shadow(colors.floatingShadow), corners),
      child: solid
          ? content
          : ClipRRect(
              borderRadius: corners,
              child: BackdropFilter(
                filter: ImageFilter.compose(
                  outer: _vivid,
                  inner: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
                ),
                child: content,
              ),
            ),
    );
  }
}

/// Only outside the shape. Inside it would show through and look dirty.
class _ShadowAround extends CustomPainter {
  const _ShadowAround(this.shadows, this.corners);

  final List<BoxShadow> shadows;
  final BorderRadius corners;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = corners.toRRect(Offset.zero & size).scaleRadii();
    final around = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(100))
      ..addRRect(shape);
    canvas
      ..save()
      ..clipPath(around);
    for (final shadow in shadows) {
      canvas.drawRRect(
        shape.shift(shadow.offset).inflate(shadow.spreadRadius),
        shadow.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShadowAround old) =>
      corners != old.corners || shadows != old.shadows;
}

/// Lets content fade into the background at the edge of a scrolling list.
///
/// It is short and lies outside the content that is read: over a dark bubble a
/// long one looks like dirt.
class AppScrollEdge extends StatelessWidget {
  const AppScrollEdge({
    super.key,
    this.covered = 0,
    this.atTop = true,
    this.fade = 28,
    this.ground,
  });

  /// Nothing shows in this part, such as below the clock of a phone.
  final double covered;

  /// How far the fade goes beyond that.
  final double fade;
  final bool atTop;

  /// What it fades into. Null is the window.
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final color = ground ?? AppTheme.of(context).colors.window;
    return IgnorePointer(
      child: SizedBox(
        height: covered + fade,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: atTop ? Alignment.topCenter : Alignment.bottomCenter,
              end: atTop ? Alignment.bottomCenter : Alignment.topCenter,
              stops: [covered / (covered + fade), 1],
              colors: [color, color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }
}
