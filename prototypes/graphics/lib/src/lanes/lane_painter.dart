// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../tokens.dart';
import 'lane_geometry.dart';
import 'lane_motion.dart';
import 'row_graph.dart';

/// Where a row wants its graph.
class RowShape {
  const RowShape({
    required this.height,
    required this.nodeY,
    required this.messageLeft,
    this.isGap = false,
  });

  final double height, nodeY, messageLeft;
  final bool isGap;
}

/// Draws the graph of single rows, start symbols and lane ends.
class LanePainter {
  LanePainter({
    required this.tokens,
    required this.geometry,
    required this.motion,
  });

  final Tokens tokens;
  final LaneGeometry geometry;
  final LaneMotion motion;

  static final Map<(String, Color, double), ui.Paragraph> _symbols = {};
  final Paint _fill = Paint();
  final Paint _stroke = Paint()..style = PaintingStyle.stroke;

  Color _color(RowLane lane) =>
      tokens.faded(tokens.lane(lane.color), motion.opacity(lane.lane));

  void paintRow(Canvas canvas, RowGraph graph, RowShape row, String message) {
    final own = graph.own;
    if (own != null && !motion.hidesNode(message)) _connector(canvas, own, row);
    // Right to left, so the first lane, usually the trunk, lies on top.
    for (final lane in graph.lanes.reversed) {
      row.isGap ? _dots(canvas, lane, row) : _line(canvas, lane, row, message);
    }
    for (final lane in graph.lanes) {
      _bridges(canvas, lane, graph, row);
    }
    for (final lane in graph.lanes) {
      _node(canvas, lane, row, message);
    }
  }

  void _connector(Canvas canvas, RowLane lane, RowShape row) {
    canvas.drawRect(
      Rect.fromLTRB(
        geometry.x(lane.column),
        row.nodeY - LaneGeometry.connector / 2,
        row.messageLeft,
        row.nodeY + LaneGeometry.connector / 2,
      ),
      _fill
        ..color = tokens.faded(
          tokens.lane(lane.color),
          LaneGeometry.connectorShare * motion.opacity(lane.lane),
        ),
    );
  }

  void _line(Canvas canvas, RowLane lane, RowShape row, String message) {
    final x = geometry.x(lane.column);
    final width = motion.width(lane.lane);
    final color = _color(lane);
    const over = LaneGeometry.overlap;
    if (motion.swings(lane.lane, message) && lane.above && lane.below) {
      final path = Path()..moveTo(x, -over);
      for (var y = 0.0; y < row.height; y += 3) {
        path.lineTo(x + motion.swing(lane.lane, message, y, row.height), y);
      }
      path.lineTo(x, row.height + over);
      canvas.drawPath(path, _pen(color, width));
      return;
    }
    if (lane.forkFrom case final from?) {
      final path = geometry.bend(
        geometry.x(from),
        row.nodeY,
        x,
        row.height + over,
      );
      canvas.drawPath(path, _pen(color, width));
      return;
    }
    if (lane.mergeInto case final into?) {
      final end = row.nodeY + geometry.bendHeight;
      final path = geometry.bend(x, row.nodeY, geometry.x(into), end);
      canvas.drawPath(path, _pen(color, width));
    }
    final top = lane.above ? -over : row.nodeY;
    final bottom = lane.below ? row.height + over : row.nodeY;
    if (bottom <= top) return;
    canvas.drawRect(
      Rect.fromLTRB(x - width / 2, top, x + width / 2, bottom),
      _fill..color = color,
    );
  }

  /// Where a bend passes over a lane that runs on, a small gap lifts it off
  /// like a bridge.
  void _bridges(Canvas canvas, RowLane lane, RowGraph graph, RowShape row) {
    final other = lane.forkFrom ?? lane.mergeInto;
    if (other == null) return;
    final width = motion.width(lane.lane);
    final y = row.nodeY + geometry.bendHeight / 2;
    final left = math.min(lane.column, other);
    final right = math.max(lane.column, other);
    for (final crossed in graph.lanes) {
      if (crossed.column <= left || crossed.column >= right) continue;
      if (!crossed.above || !crossed.below) continue;
      final center = Offset(geometry.x(crossed.column), y);
      final gap = motion.width(crossed.lane) + 2;
      for (final (color, height) in [
        (tokens.base, width + 5),
        (_color(lane), width),
      ]) {
        canvas.drawRect(
          Rect.fromCenter(center: center, width: gap, height: height),
          _fill..color = color,
        );
      }
    }
  }

  Paint _pen(Color color, double width) => _stroke
    ..color = color
    ..strokeWidth = width;

  /// A gap over six hours: dots, with a short solid piece at both ends.
  void _dots(Canvas canvas, RowLane lane, RowShape row) {
    const solid = 3.0, step = 8.0;
    final x = geometry.x(lane.column);
    final width = motion.width(lane.lane);
    _fill.color = _color(lane);
    for (final (top, bottom) in [
      (-LaneGeometry.overlap, solid),
      (row.height - solid, row.height + LaneGeometry.overlap),
    ]) {
      canvas.drawRect(
        Rect.fromLTRB(x - width / 2, top, x + width / 2, bottom),
        _fill,
      );
    }
    final room = row.height - 2 * solid;
    final count = (room / step).floor();
    for (var i = 1; i < count; i++) {
      canvas.drawCircle(Offset(x, solid + room * i / count), width / 2, _fill);
    }
  }

  void _node(Canvas canvas, RowLane lane, RowShape row, String message) {
    final x = geometry.x(lane.column);
    if (lane.head || lane.check) {
      symbol(
        canvas,
        Offset(x, row.nodeY),
        geometry.head,
        lane.check ? '\u2713' : lane.label.characters.first,
        _color(lane),
      );
    } else if (lane.node && !motion.hidesNode(message)) {
      final swing = motion.swing(lane.lane, message, row.nodeY, row.height);
      final center = Offset(x + swing, row.nodeY);
      canvas.drawCircle(
        center,
        LaneGeometry.nodeRadius + LaneGeometry.nodeRing,
        _fill..color = tokens.base,
      );
      canvas.drawCircle(
        center,
        LaneGeometry.nodeRadius,
        _fill..color = _color(lane),
      );
    }
  }

  void symbol(
    Canvas canvas,
    Offset center,
    double size,
    String text,
    Color c, {
    double ring = 3,
  }) {
    canvas.drawCircle(center, size / 2 + ring, _fill..color = tokens.base);
    canvas.drawCircle(center, size / 2, _fill..color = c);
    final key = (text, tokens.on, size);
    final paragraph = _symbols[key] ??=
        (ui.ParagraphBuilder(ui.ParagraphStyle(textAlign: TextAlign.center))
              ..pushStyle(
                ui.TextStyle(
                  color: tokens.on,
                  fontSize: size / 2,
                  fontWeight: FontWeight.w700,
                ),
              )
              ..addText(text))
            .build()
          ..layout(ui.ParagraphConstraints(width: size));
    canvas.drawParagraph(
      paragraph,
      center - Offset(size / 2, paragraph.height / 2),
    );
  }

  /// The end of an open lane, from the list down into its reply tab.
  void end(Canvas canvas, RowLane lane, Path path) =>
      canvas.drawPath(path, _pen(_color(lane), motion.width(lane.lane)));

  /// The drop on its way up. It stretches while it is fast.
  void drop(Canvas canvas, RowLane lane, Offset center, double progress) {
    final stretch = 1 + (1 - progress) * .9;
    canvas.drawOval(
      Rect.fromCenter(
        center: center,
        width: 2 * LaneGeometry.nodeRadius / stretch,
        height: 2 * LaneGeometry.nodeRadius * stretch,
      ),
      _fill..color = tokens.lane(lane.color),
    );
  }
}
