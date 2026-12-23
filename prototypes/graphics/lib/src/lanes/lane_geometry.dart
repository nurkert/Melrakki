// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui';

/// Measures from the table "Lanes" in DESIGN.md, and the paths built from them.
class LaneGeometry {
  const LaneGeometry.desktop() : first = 17, gap = 24, head = 22, pinned = 22;
  const LaneGeometry.phone() : first = 15, gap = 18, head = 20, pinned = 16;

  /// Centre of the first column, distance of columns, size of a start symbol
  /// and of a pinned one.
  final double first, gap, head, pinned;

  static const cornerRadius = 11.0;
  static const bendStep = 10.0;
  static const lastPiece = 6.0;
  static const nodeRadius = 6.0;
  static const nodeRing = 1.5;
  static const connector = 1.5;
  static const connectorShare = .4;
  static const selected = 4.0, other = 2.0, single = 3.0;

  /// Lines reach this far into the neighbouring row, so that antialiased
  /// edges at fractional positions never show the background.
  static const overlap = 1.0;

  double x(int column) => first + column * gap;

  /// Left edge of the messages. Fixed while a chat is open.
  double contentLeft(int columns) => x(columns - 1) + 25;

  /// Corner of a bend inside a row. The same for every distance, so all bends
  /// have the same height and level.
  double get rowCorner => math.min(cornerRadius, gap / 2);

  /// Height of a bend inside a row.
  double get bendHeight => 2 * rowCorner;

  /// Straight down, a quarter circle, level, a quarter circle, straight down.
  /// Starts at ([from], [top]) and arrives vertically at ([to], [bottom]).
  /// The level part lies at [level]; without it the bend is one inside a row.
  Path bend(
    double from,
    double top,
    double to,
    double bottom, {
    double? level,
  }) {
    final path = Path()..moveTo(from, top);
    if ((to - from).abs() < 1) return path..lineTo(to, bottom);
    final r = math.min(
      level == null ? rowCorner : cornerRadius,
      (to - from).abs() / 2,
    );
    final y = level ?? top + r;
    final direction = to > from ? 1.0 : -1.0;
    final corner = Radius.circular(r);
    return path
      ..lineTo(from, y - r)
      ..arcToPoint(
        Offset(from + direction * r, y),
        radius: corner,
        clockwise: direction < 0,
      )
      ..lineTo(to - direction * r, y)
      ..arcToPoint(Offset(to, y + r), radius: corner, clockwise: direction > 0)
      ..lineTo(to, bottom);
  }

  /// Space the bends into [open] reply tabs need above the tabs.
  double turnHeight(int open) =>
      open < 2 ? 12 : 2 * cornerRadius + lastPiece + (open - 2) * bendStep;

  /// Heights of the level parts for lanes at [columns] that end at [tabs].
  /// Both are ordered left to right. The outermost lane bends first, so no
  /// two lanes cross.
  List<double> levels(List<double> columns, List<double> tabs, double tabTop) {
    final order = [
      for (var i = columns.length - 1; i >= 0; i--)
        if (tabs[i] < columns[i] - 1) i,
      for (var i = 0; i < columns.length; i++)
        if (tabs[i] > columns[i] + 1) i,
    ];
    return [
      for (var i = 0; i < columns.length; i++)
        tabTop -
            lastPiece -
            cornerRadius -
            math.max(0, order.indexOf(i)) * bendStep,
    ];
  }
}
