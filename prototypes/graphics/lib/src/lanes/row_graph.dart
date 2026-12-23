// SPDX-License-Identifier: AGPL-3.0-or-later

/// One lane inside one row.
class RowLane {
  const RowLane({
    required this.lane,
    required this.label,
    required this.column,
    required this.color,
    this.above = false,
    this.below = false,
    this.node = false,
    this.head = false,
    this.check = false,
    this.forkFrom,
    this.mergeInto,
  });

  /// Colour of the shared column for lanes beyond the limit.
  static const neutral = -1;

  final String lane;
  final String label;
  final int column;
  final int color;

  /// Whether the line reaches the upper and the lower edge of the row.
  final bool above;
  final bool below;

  /// The message of this row belongs to the lane.
  final bool node;

  /// The lane starts here with its symbol, or ends here with a check.
  final bool head;
  final bool check;

  /// Column this lane bends away from below the node, or back into.
  final int? forkFrom;
  final int? mergeInto;

  (Object, Object) get _fields => (
    (lane, label, column, color, above, below),
    (node, head, check, forkFrom, mergeInto),
  );

  @override
  bool operator ==(Object other) =>
      other is RowLane && other._fields == _fields;

  @override
  int get hashCode => _fields.hashCode;

  @override
  String toString() => 'RowLane$_fields';
}

/// Everything one row draws of the graph, independent of its height.
class RowGraph {
  const RowGraph(this.lanes);

  final List<RowLane> lanes;

  RowLane? get own => lanes.where((l) => l.node).firstOrNull;

  @override
  bool operator ==(Object other) {
    if (other is! RowGraph || other.lanes.length != lanes.length) return false;
    for (var i = 0; i < lanes.length; i++) {
      if (other.lanes[i] != lanes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(lanes);

  @override
  String toString() => lanes.join('\n');
}
