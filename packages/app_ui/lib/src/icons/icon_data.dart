// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

/// One shape of an icon.
final class IconLayer {
  const IconLayer(
    this.path, {
    required this.fill,
    this.strokeWidth = 1.65,
    this.cut = false,
  });

  final Path path;
  final bool fill;
  final double strokeWidth;

  /// Removes its shape from the layers below instead of adding to them.
  final bool cut;
}

/// An icon on a 24 by 24 grid. Take one from AppIcons.
final class AppIconData {
  const AppIconData(this.name, this.layers);

  final String name;
  final List<IconLayer> layers;

  static const double grid = 24;
}
