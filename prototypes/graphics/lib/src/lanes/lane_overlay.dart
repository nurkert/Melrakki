// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'graph_cost.dart';
import 'lane_painter.dart';
import 'lane_row.dart';
import 'model.dart';
import 'row_graph.dart';
import 'timeline.dart';

/// What stays on screen while the list scrolls: symbols of lanes whose start
/// has scrolled away, the ends of the open lanes, and the running drop.
class LaneOverlay extends CustomPainter {
  LaneOverlay({
    required this.box,
    required this.painter,
    required this.timeline,
    required this.rows,
    required this.tabs,
    required this.pinTop,
    required this.bottom,
    required this.showGraph,
    required Listenable scroll,
  }) : super(repaint: Listenable.merge([scroll, painter.motion]));

  /// Render box of this overlay, for converting positions.
  final GlobalKey box;
  final LanePainter painter;
  final Timeline timeline;
  final MountedRows rows;

  /// Symbols of the reply tabs by lane. Empty without tabs.
  final Map<String, GlobalKey> tabs;

  /// Centre of the pinned symbols.
  final double pinTop;

  /// Height of tabs and composer, and of the bends above them.
  final ({double foot, double turn}) bottom;
  final bool showGraph;

  static const fade = 34.0;

  @override
  void paint(Canvas canvas, Size size) {
    _fadeOut(canvas, size, size.height - bottom.foot - bottom.turn);
    if (!showGraph) return;
    GraphCost.measure(() {
      final grown = painter.motion.grown;
      if (grown == 1) _pins(canvas);
      if (tabs.isEmpty) return;
      canvas.save();
      canvas.clipRect(Offset.zero & Size(size.width, size.height * grown));
      _ends(canvas, size);
      canvas.restore();
    });
  }

  /// The only fade in the design: at the scroll edge, into the background.
  void _fadeOut(Canvas canvas, Size size, double end) {
    final base = painter.tokens.base;
    canvas.drawRect(
      Rect.fromLTRB(0, end - fade, size.width, size.height),
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, end - fade), Offset(0, end), [
          base.withValues(alpha: 0),
          base,
        ]),
    );
  }

  RenderBox get _self => box.currentContext!.findRenderObject()! as RenderBox;

  void _pins(Canvas canvas) {
    final self = _self;
    RenderLaneRow? row;
    var top = double.negativeInfinity;
    for (final candidate in rows.all) {
      if (!candidate.attached) continue;
      final y = candidate.localToGlobal(Offset.zero, ancestor: self).dy;
      if (y <= pinTop && y > top) {
        row = candidate;
        top = y;
      }
    }
    if (row == null) return;
    final index = timeline.indexOfId(row.id);
    if (index < 0) return;
    for (final lane in timeline.graphOf(timeline.items[index]).lanes) {
      final nodeAbove = top + row.nodeY <= pinTop;
      if (nodeAbove ? !lane.below : !lane.above) continue;
      painter.symbol(
        canvas,
        Offset(painter.geometry.x(lane.column), pinTop),
        painter.geometry.pinned,
        lane.color == RowLane.neutral ? '+' : lane.label.characters.first,
        painter.tokens.faded(
          painter.tokens.lane(lane.color),
          painter.motion.opacity(lane.lane),
        ),
        ring: 1, // Pinned symbols stand side by side.
      );
    }
  }

  void _ends(Canvas canvas, Size size) {
    final geometry = painter.geometry;
    final from = size.height - bottom.foot - bottom.turn - fade;
    final edge = _lowestKey(from);
    final ends = [
      for (final lane in timeline.lanes.tail.lanes)
        if (tabs[lane.lane]?.currentContext?.findRenderObject()
            case final RenderBox tab)
          (
            lane,
            geometry.x(lane.column),
            tab.localToGlobal(tab.size.center(Offset.zero), ancestor: _self),
          ),
    ];
    if (ends.isEmpty) return;
    final tabTop = size.height - bottom.foot;
    final levels = geometry.levels(
      [for (final end in ends) end.$2],
      [for (final end in ends) end.$3.dx],
      tabTop,
    );
    for (var i = 0; i < ends.length; i++) {
      final (lane, x, tab) = ends[i];
      if (!_reaches(lane, edge)) continue;
      painter.end(
        canvas,
        lane,
        geometry.bend(x, from, tab.dx, tabTop + 2, level: levels[i]),
      );
      if (painter.motion.drop case (final id, final t) when id == lane.lane) {
        final way = geometry
            .bend(x, _target(from), tab.dx, tabTop, level: levels[i])
            .computeMetrics()
            .single;
        final at = way.getTangentForOffset(way.length * (1 - t))!.position;
        painter.drop(canvas, lane, at, t);
      }
    }
  }

  /// Key of the lowest row above [y].
  RowKey? _lowestKey(double y) {
    String? id;
    var lowest = double.negativeInfinity;
    for (final row in rows.all) {
      if (!row.attached) continue;
      final top = row.localToGlobal(Offset(0, row.nodeY), ancestor: _self).dy;
      if (top < y && top > lowest) {
        lowest = top;
        id = row.id;
      }
    }
    final index = id == null ? -1 : timeline.indexOfId(id);
    return index < 0 ? null : timeline.items[index].message.key;
  }

  /// A lane that starts further down has no line at the lower edge yet.
  bool _reaches(RowLane lane, RowKey? edge) =>
      edge == null ||
      timeline.lanes.spansAt(edge).any((s) => s.lane.id == lane.lane);

  double _target(double fallback) {
    RenderLaneRow? newest;
    for (final row in rows.all) {
      if (row.attached && row.id == timeline.items.last.id) newest = row;
    }
    if (newest == null) return fallback;
    final node = Offset(0, newest.nodeY);
    return math.min(
      newest.localToGlobal(node, ancestor: _self).dy,
      fallback + fade,
    );
  }

  @override
  bool shouldRepaint(LaneOverlay old) => true;
}
