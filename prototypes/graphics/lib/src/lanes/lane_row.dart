// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'graph_cost.dart';
import 'lane_painter.dart';
import 'row_graph.dart';

enum LaneSlot { caption, body }

/// Rows that are currently mounted, so the list can keep one of them in place
/// and the overlay can see which one lies at the upper edge.
class MountedRows {
  final Set<RenderLaneRow> _rows = {};
  Iterable<RenderLaneRow> get all => _rows;
}

/// Lays out one row and paints its own piece of the graph from its own height.
class LaneRow extends SlottedMultiChildRenderObjectWidget<LaneSlot, RenderBox> {
  const LaneRow({
    super.key,
    required this.id,
    required this.graph,
    required this.columns,
    required this.painter,
    required this.mounted,
    required this.pixelRatio,
    this.caption,
    this.body,
    this.mine = false,
    this.nodeOffset = 22,
    this.isGap = false,
  });

  final String id;

  /// Null hides the graph without changing the layout.
  final RowGraph? graph;

  /// Columns the gutter has room for.
  final int columns;
  final LanePainter painter;
  final MountedRows mounted;
  final double pixelRatio;
  final Widget? caption, body;
  final bool mine;

  /// Largest distance between the top of the message and the node.
  final double nodeOffset;
  final bool isGap;

  @override
  Iterable<LaneSlot> get slots => LaneSlot.values;

  @override
  Widget? childForSlot(LaneSlot slot) => switch (slot) {
    LaneSlot.caption => caption,
    LaneSlot.body => body,
  };

  @override
  RenderLaneRow createRenderObject(BuildContext context) =>
      RenderLaneRow(mounted).._update(this);

  @override
  void updateRenderObject(BuildContext context, RenderLaneRow renderObject) =>
      renderObject._update(this);
}

class RenderLaneRow extends RenderBox
    with SlottedContainerRenderObjectMixin<LaneSlot, RenderBox> {
  RenderLaneRow(this._mounted);

  static const _top = 8.0, _bottom = 4.0, _right = 18.0, _captionInset = 18.0;
  static const _maxMessage = 460.0;

  /// Lets a test prove that motion never lays a row out again.
  static int layouts = 0;

  final MountedRows _mounted;
  late LaneRow _row;
  LanePainter? _painter;

  String get id => _row.id;
  bool get isGap => _row.isGap;
  double nodeY = 0;

  void _update(LaneRow row) {
    final old = _painter == null ? null : _row;
    _row = row;
    if (_painter != row.painter) {
      if (attached) _painter?.motion.removeListener(markNeedsPaint);
      _painter = row.painter;
      if (attached) _painter!.motion.addListener(markNeedsPaint);
      markNeedsPaint();
    }
    if (old == null ||
        old.columns != row.columns ||
        old.mine != row.mine ||
        old.nodeOffset != row.nodeOffset ||
        old.isGap != row.isGap ||
        old.pixelRatio != row.pixelRatio) {
      markNeedsLayout();
    } else if (old.graph != row.graph) {
      markNeedsPaint();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _mounted._rows.add(this);
    _painter?.motion.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _painter?.motion.removeListener(markNeedsPaint);
    _mounted._rows.remove(this);
    super.detach();
  }

  @override
  void performLayout() {
    layouts++;
    final geometry = _row.painter.geometry;
    final left = geometry.contentLeft(_row.columns);
    final room = math.max(0.0, constraints.maxWidth - left - _right);
    final loose = BoxConstraints(maxWidth: math.min(room, _maxMessage));
    var y = _top;
    double align(RenderBox child, double inset) => _row.mine
        ? constraints.maxWidth - _right - inset - child.size.width
        : left + inset;
    if (childForSlot(LaneSlot.caption) case final caption?) {
      caption.layout(loose, parentUsesSize: true);
      final inset = _row.isGap ? 0.0 : _captionInset;
      _place(caption, Offset(align(caption, inset), y));
      y += caption.size.height + 4;
    }
    nodeY = y;
    if (childForSlot(LaneSlot.body) case final body?) {
      body.layout(loose, parentUsesSize: true);
      _place(body, Offset(align(body, 0), y));
      nodeY = y + math.min(body.size.height / 2, _row.nodeOffset);
      y += body.size.height;
    }
    // A bend must fit below the node, whether or not there is one yet: a
    // thread that starts later must not change the height of this row.
    final height = _row.isGap
        ? y + _top
        : math.max(y + _bottom, nodeY + geometry.bendHeight);
    final ratio = _row.pixelRatio;
    size = constraints.constrain(
      Size(constraints.maxWidth, (height * ratio).ceil() / ratio),
    );
  }

  void _place(RenderBox child, Offset offset) =>
      (child.parentData! as BoxParentData).offset = offset;

  Offset _offsetOf(RenderBox child) =>
      (child.parentData! as BoxParentData).offset;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_row.graph case final graph?) {
      GraphCost.measure(() => _paintGraph(context.canvas, offset, graph));
    }
    for (final slot in LaneSlot.values) {
      final child = childForSlot(slot);
      if (child != null) context.paintChild(child, offset + _offsetOf(child));
    }
  }

  void _paintGraph(Canvas canvas, Offset offset, RowGraph graph) {
    final painter = _row.painter;
    final body = childForSlot(LaneSlot.body);
    final grown = painter.motion.grown;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    if (grown < 1) {
      final viewport = RenderAbstractViewport.of(this) as RenderBox;
      final top = localToGlobal(Offset.zero, ancestor: viewport).dy;
      canvas.clipRect(
        Rect.fromLTRB(0, -1, size.width, viewport.size.height * grown - top),
      );
    }
    painter.paintRow(
      canvas,
      graph,
      RowShape(
        height: size.height,
        nodeY: nodeY,
        messageLeft: body == null ? 0 : _offsetOf(body).dx,
        isGap: _row.isGap,
      ),
      _row.id,
    );
    canvas.restore();
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final slot in LaneSlot.values) {
      final child = childForSlot(slot);
      if (child == null) continue;
      final hit = result.addWithPaintOffset(
        offset: _offsetOf(child),
        position: position,
        hitTest: (result, local) => child.hitTest(result, position: local),
      );
      if (hit) return true;
    }
    return false;
  }
}
