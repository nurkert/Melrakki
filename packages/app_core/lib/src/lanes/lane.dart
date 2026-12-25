// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/values.dart';

/// What a lane stands for. The names are stored: never rename one.
enum LaneKind { main, service, thread, sender, topic, order }

/// Says which lane, the same on every device.
final class LaneId {
  const LaneId.main() : kind = LaneKind.main, key = '';
  const LaneId(this.kind, this.key);

  final LaneKind kind;

  /// Made by the source of the lane. Empty for the main lane.
  final String key;

  bool get isMain => kind == LaneKind.main;

  @override
  bool operator ==(Object other) =>
      other is LaneId && other.kind == kind && other.key == key;

  @override
  int get hashCode => Object.hash(kind, key);

  @override
  String toString() => '${kind.name}($key)';
}

/// What a device remembers of a lane, because it cannot be worked out from the
/// messages.
final class LaneNote {
  const LaneNote(this.lane, {this.column, this.finishedAfter});

  final LaneId lane;

  /// Where it stood last on this device. Null if it never had a column of its
  /// own.
  final int? column;

  /// The ID of its last message when the user finished it. What comes after
  /// opens it again.
  final String? finishedAfter;

  @override
  bool operator ==(Object other) =>
      other is LaneNote &&
      other.lane == lane &&
      other.column == column &&
      other.finishedAfter == finishedAfter;

  @override
  int get hashCode => Object.hash(lane, column, finishedAfter);

  @override
  String toString() => 'LaneNote($lane, $column, $finishedAfter)';
}

/// What one row draws of one lane.
final class RowLane {
  const RowLane({
    required this.lane,
    required this.column,
    this.above = false,
    this.below = false,
    this.isNode = false,
    this.isStart = false,
    this.isEnd = false,
    this.forkFrom,
    this.mergeInto,
  });

  /// Null for the column that all lanes share which found no other place.
  final LaneId? lane;

  /// Its colour follows from this. The place on the screen does not: a hidden
  /// lane leaves no gap, see `LanesState.columns`.
  final int column;

  /// Whether the line reaches the upper and the lower edge of the row.
  final bool above;
  final bool below;

  /// Whether the message of this row belongs to the lane.
  final bool isNode;

  /// The lane begins in this row with its symbol, not with [forkFrom].
  final bool isStart;

  /// The lane is over with this row. A line that stops without it was found in
  /// older history, and the lane may go on in newer messages.
  final bool isEnd;

  /// The column it bends away from in this row, or back into. Null if that one
  /// is hidden.
  final int? forkFrom;
  final int? mergeInto;

  @override
  bool operator ==(Object other) =>
      other is RowLane &&
      other.lane == lane &&
      other.column == column &&
      other.above == above &&
      other.below == below &&
      other.isNode == isNode &&
      other.isStart == isStart &&
      other.isEnd == isEnd &&
      other.forkFrom == forkFrom &&
      other.mergeInto == mergeInto;

  @override
  int get hashCode => Object.hash(
    lane,
    column,
    above,
    below,
    isNode,
    isStart,
    isEnd,
    forkFrom,
    mergeInto,
  );

  @override
  String toString() => [
    '$column:${lane ?? 'shared'}',
    if (above) 'above',
    if (below) 'below',
    if (isNode) 'node',
    if (isStart) 'start',
    if (isEnd) 'end',
    if (forkFrom != null) 'from $forkFrom',
    if (mergeInto != null) 'into $mergeInto',
  ].join(' ');
}

/// Everything one row draws of the lanes, whatever its height is.
final class RowGraph {
  RowGraph(List<RowLane> lanes, {required this.own})
    : lanes = List.unmodifiable(lanes);

  /// By column.
  final List<RowLane> lanes;

  /// The lane whose node stands in this row.
  final LaneId own;

  @override
  bool operator ==(Object other) =>
      other is RowGraph && other.own == own && sameItems(other.lanes, lanes);

  @override
  int get hashCode => Object.hash(own, Object.hashAll(lanes));

  @override
  String toString() => '$own: ${lanes.join(' | ')}';
}
