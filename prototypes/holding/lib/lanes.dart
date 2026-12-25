// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Widths of the lines in logical pixels, and in whole pixels of a screen.
class LineWidths {
  const LineWidths(this.selected, this.other, this.single);

  final double selected, other, single;

  /// Half values up, except for the other lanes: those always down, or they
  /// would look like the single one on an ordinary screen.
  ({int selected, int other, int single}) on(double ratio) => (
    selected: (selected * ratio + 0.5).floor(),
    other: math.max(1, (other * ratio).floor()),
    single: (single * ratio + 0.5).floor(),
  );
}

/// What one row draws in one column.
class LanePart {
  const LanePart(
    this.column, {
    this.above = true,
    this.below = true,
    this.node = false,
    this.start = false,
    this.forkFrom,
    this.mergeInto,
  });

  final int column;
  final bool above, below, node, start;
  final int? forkFrom, mergeInto;
}

class LaneRow {
  const LaneRow(this.text, this.parts, {this.isMine = false});

  final String text;
  final List<LanePart> parts;
  final bool isMine;
}

const _m = LanePart(0);
const _mn = LanePart(0, node: true);

/// Three lanes: forks, a bend across another lane, and an end. Oldest first.
const threeLanes = [
  LaneRow('Who comes to the lake on Saturday?', [_mn]),
  LaneRow('I bring the tent', [_mn, LanePart(1, above: false, forkFrom: 0)]),
  LaneRow('Is it the big one?', [_m, LanePart(1, node: true, start: true)]),
  LaneRow('We need bread', [
    _mn,
    LanePart(1),
    LanePart(2, above: false, forkFrom: 0),
  ], isMine: true),
  LaneRow('Two loaves', [
    _m,
    LanePart(1),
    LanePart(2, node: true, start: true),
  ]),
  LaneRow('Yes, for four', [_m, LanePart(1, node: true), LanePart(2)]),
  LaneRow('Good, that is enough room', [
    _m,
    LanePart(1, node: true, below: false, mergeInto: 0),
    LanePart(2),
  ], isMine: true),
  LaneRow('The train leaves at seven', [_mn, LanePart(2)]),
  LaneRow('And cheese', [_m, LanePart(2, node: true)]),
];

const singleLane = [
  LaneRow('See you there', [_mn]),
  LaneRow('Until Saturday', [_mn], isMine: true),
];

/// A row of the chat with its piece of the lanes, painted as prototype 9 found.
class LaneRowView extends StatelessWidget {
  const LaneRowView(this.row, this.widths, this.gap, {super.key});

  final LaneRow row;
  final LineWidths widths;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return _WholePixels(
      ratio: ratio,
      child: CustomPaint(
        painter: _Lanes(
          row.parts,
          widths,
          gap,
          ratio,
          AppTheme.of(context).colors,
          isSingle: identical(row, singleLane[0]) || row == singleLane[1],
        ),
        child: Padding(
          // The same place in every picture, so that only the lines differ.
          padding: const EdgeInsets.fromLTRB(76, 6, 12, 6),
          child: AppBubble(
            text: row.text,
            isMine: row.isMine,
            semanticLabel: row.text,
          ),
        ),
      ),
    );
  }
}

class _Lanes extends CustomPainter {
  _Lanes(
    this.parts,
    this.widths,
    this.gap,
    this.ratio,
    this.colors, {
    required this.isSingle,
  });

  final List<LanePart> parts;
  final LineWidths widths;
  final double gap, ratio;
  final AppColors colors;
  final bool isSingle;

  static const _nodeY = 26.0, _over = 1.0;

  int _pixels(int column) {
    final all = widths.on(ratio);
    if (isSingle) return all.single;
    return column == 0 ? all.selected : all.other;
  }

  double _width(int column) => _pixels(column) / ratio;

  /// The middle of a line whose edges lie on whole pixels.
  double _snap(double at, int pixels) =>
      ((at * ratio - pixels / 2).round() + pixels / 2) / ratio;

  double _x(int column) => _snap(15 + gap * column, _pixels(column));

  Color _color(int column) =>
      [colors.signal, colors.lane1, colors.lane2][column];

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint();
    final own = parts.firstWhere((p) => p.node);
    final thin = math.max(1, (1.5 * ratio).floor());
    final middle = _snap(_nodeY, thin);
    canvas.drawRect(
      Rect.fromLTRB(
        _x(own.column),
        middle - thin / ratio / 2,
        76,
        middle + thin / ratio / 2,
      ),
      fill..color = Color.lerp(colors.background, _color(own.column), 0.4)!,
    );
    final corner = math.min(11.0, gap / 2);
    for (final part in parts.reversed) {
      final x = _x(part.column);
      final width = _width(part.column);
      final color = _color(part.column);
      final top = part.above ? -_over : _nodeY;
      final bottom = part.below ? size.height + _over : _nodeY;
      if (part.forkFrom == null && bottom > top) {
        canvas.drawRect(
          Rect.fromLTRB(x - width / 2, top, x + width / 2, bottom),
          fill..color = color,
        );
      }
      final other = part.forkFrom ?? part.mergeInto;
      if (other == null) continue;
      final isFork = part.forkFrom != null;
      final (from, to) = isFork ? (_x(other), x) : (x, _x(other));
      final level = _snap(_nodeY + corner, _pixels(part.column));
      final way = to > from ? 1.0 : -1.0;
      final round = Radius.circular(corner);
      canvas.drawPath(
        Path()
          ..moveTo(from, _nodeY)
          ..lineTo(from, level - corner)
          ..arcToPoint(
            Offset(from + way * corner, level),
            radius: round,
            clockwise: way < 0,
          )
          ..lineTo(to - way * corner, level)
          ..arcToPoint(
            Offset(to, level + corner),
            radius: round,
            clockwise: way > 0,
          )
          ..lineTo(to, isFork ? size.height + _over : level + corner),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color,
      );
    }
    // The selected line lies on top; a bend over another lane is a bridge.
    for (final part in parts) {
      final other = part.forkFrom ?? part.mergeInto;
      if (other == null) continue;
      final width = _width(part.column);
      final level = _snap(_nodeY + corner, _pixels(part.column));
      for (final crossed in parts) {
        if (crossed.column <= math.min(part.column, other) ||
            crossed.column >= math.max(part.column, other)) {
          continue;
        }
        for (final (color, height) in [
          (colors.background, width + 5),
          (_color(part.column), width),
        ]) {
          canvas.drawRect(
            Rect.fromCenter(
              center: Offset(_x(crossed.column), level),
              width: _width(crossed.column) + 2,
              height: height,
            ),
            fill..color = color,
          );
        }
      }
    }
    final center = Offset(_x(own.column), _nodeY);
    final radius = own.start ? 10.0 : 6.0;
    canvas
      ..drawCircle(
        center,
        radius + (own.start ? 3 : 1.5),
        fill..color = colors.background,
      )
      ..drawCircle(center, radius, fill..color = _color(own.column));
  }

  @override
  bool shouldRepaint(_Lanes old) => true;
}

/// Rounds the height up to whole pixels of the screen.
class _WholePixels extends SingleChildRenderObjectWidget {
  const _WholePixels({required this.ratio, required super.child});

  final double ratio;

  @override
  RenderObject createRenderObject(BuildContext context) => _Whole(ratio);
}

class _Whole extends RenderProxyBox {
  _Whole(this.ratio);

  final double ratio;

  @override
  void performLayout() {
    child!.layout(constraints, parentUsesSize: true);
    final height = (child!.size.height * ratio - 0.001).ceil() / ratio;
    child!.layout(constraints.tighten(height: height), parentUsesSize: true);
    size = child!.size;
  }
}
