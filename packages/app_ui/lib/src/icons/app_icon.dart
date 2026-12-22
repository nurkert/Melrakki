// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../tokens.g.dart';
import 'icon_data.dart';

/// Draws an icon in the colour and size of the surrounding [IconTheme].
///
/// Icons are decoration for screen readers: the control around one carries the
/// label. Shapes with a direction, such as "back", mirror in right-to-left text.
class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.mirrored = false,
  });

  final AppIconData icon;
  final double? size;
  final Color? color;

  /// Whether the icon points along the reading direction.
  final bool mirrored;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final flip = mirrored && Directionality.of(context) == TextDirection.rtl;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size ?? theme.size ?? AppTextSizes.heading),
        painter: _IconPainter(
          icon,
          color ?? theme.color ?? AppColors.light.text,
          flip,
        ),
      ),
    );
  }
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.icon, this.color, this.flip);

  final AppIconData icon;
  final Color color;
  final bool flip;

  @override
  void paint(Canvas canvas, Size size) {
    final cuts = icon.layers.any((l) => l.cut);
    if (cuts) canvas.saveLayer(Offset.zero & size, Paint());
    canvas.save();
    if (flip) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    canvas.scale(size.width / AppIconData.grid, size.height / AppIconData.grid);
    for (final layer in icon.layers) {
      canvas.drawPath(
        layer.path,
        Paint()
          ..color = color
          ..blendMode = layer.cut ? BlendMode.dstOut : BlendMode.srcOver
          ..style = layer.fill ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = layer.strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    canvas.restore();
    if (cuts) canvas.restore();
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      icon != old.icon || color != old.color || flip != old.flip;
}
