// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

import '../theme/app_theme.dart';

/// The colours of lanes. They follow from the column alone and are never the
/// only sign of a lane.
extension LaneColors on AppThemeData {
  /// Column 0 is the main lane. Null is the column of all lanes that found no
  /// other place.
  Color laneColor(int? column) => switch (column) {
    null => colors.textMuted,
    0 => colors.accent,
    _ => [colors.lane1, colors.lane2, colors.lane3][(column - 1) % 3],
  };

  /// For words and symbols on a ground of [lane].
  Color onLane(Color lane) =>
      _contrast(colors.onColor, lane) >= _contrast(colors.onLight, lane)
      ? colors.onColor
      : colors.onLight;

  /// For words in the colour of a lane, on the ground of the messages.
  Color laneText(Color lane) =>
      isDark ? Color.lerp(lane, colors.mixLight, 0.3)! : lane;

  /// The quiet ground of a lane that is not chosen.
  Color laneGround(Color lane) => Color.alphaBlend(
    lane.withValues(alpha: isDark ? 0.24 : 0.13),
    colors.background,
  );

  static double _contrast(Color a, Color b) {
    final (one, other) = (a.computeLuminance(), b.computeLuminance());
    return one > other
        ? (one + 0.05) / (other + 0.05)
        : (other + 0.05) / (one + 0.05);
  }
}
