// SPDX-License-Identifier: AGPL-3.0-or-later
import 'model.dart';
import 'row_graph.dart';

/// The stretch of a lane between two rows, in one column.
class LaneSpan {
  LaneSpan._(
    this.lane,
    this.column,
    this.start,
    this.end,
    this.finished,
    this._first,
    this._last,
  );

  final Lane lane;
  int column;

  /// The oldest and the newest known message. The span always contains both,
  /// whatever a late opening message, thread root or finish says.
  RowKey _first, _last;

  /// Null while the start is not loaded. The lane then reaches up to the
  /// oldest loaded row, so loading more history cannot change existing rows.
  RowKey? start;

  /// Null while the lane is open.
  RowKey? end;

  /// Whether [end] is a real finish. A lane found only in older history that
  /// never shows up again ends quietly instead.
  bool finished;

  bool covers(RowKey key) => _startsBy(key) && _endsFrom(key);
  bool _startsBy(RowKey key) => start == null || !(start! > key);
  bool _endsFrom(RowKey key) => end == null || !(end! < key);

  void _include(RowKey key) {
    if (key < _first) _first = key;
    if (key > _last) _last = key;
  }

  /// Starts the lane at [key], or at its oldest message if that is older.
  void _startAt(RowKey key) => start = _older(key, _first);
}

/// Derives which lane runs in which column, and what each row has to draw.
///
/// A row is answered from the spans alone, by one binary search per column, so
/// nothing is stored per row and nothing has to be recomputed when rows move.
class LaneMap {
  LaneMap({required this.maxColumns, this.trunk})
    : _columns = List.generate(maxColumns + 1, (_) => []);

  /// Lanes beyond this number share one neutral column to the right.
  final int maxColumns;

  /// The lane that owns the first column, such as the only service of a chat.
  /// Without it, the lane heard from first would sit there after a restart.
  final String? trunk;

  /// Spans per column, sorted by start and disjoint, except in the last one.
  final List<List<LaneSpan>> _columns;

  /// Spans per lane, sorted by start.
  final Map<String, List<LaneSpan>> _byLane = {};
  final Map<String, RowKey> _messages = {};
  final Map<String, List<LaneSpan>> _waitingForRoot = {};

  int get overflowColumn => maxColumns;

  /// Open lanes in column order: exactly the reply tabs.
  List<LaneSpan> get open => [
    for (final column in _columns)
      for (final span in column)
        if (span.end == null) span,
  ];

  List<LaneSpan> spansAt(RowKey key) => [
    for (var c = 0; c < _columns.length; c++) ..._covering(c, key),
  ];

  /// Adds a live or late message and returns it with its final position.
  Message insert(Message message) {
    final Message(:id, :key, :lane) = message;
    final spans = _byLane[lane.id] ?? const <LaneSpan>[];
    var span = spans.where((s) => s.covers(key)).firstOrNull;
    if (span == null) {
      final later = spans
          .where((s) => s.start != null && s.start! > key)
          .firstOrNull;
      final bound =
          later?.start ?? (spans.isEmpty ? _messages[lane.root] : null);
      if (bound != null && bound > key) {
        // Pulling the start up could collide with another lane in that column.
        final moved = message.at(bound.justAfter(id));
        if (later != null && !later._endsFrom(moved.key)) {
          _extend(later, moved.key);
        }
        return insert(moved);
      }
      // Only a finish really ends a lane. One that ended quietly runs on.
      if (spans.isNotEmpty && !spans.last.finished) {
        span = spans.last;
        _extend(span, message.finishesLane ? key : null);
      }
    }
    if (span == null) {
      final RowKey? start;
      if (spans.isNotEmpty) {
        start = key; // Reopened after its finish: a new stretch.
      } else if (lane.isThread) {
        start = _messages[lane.root];
      } else {
        start = message.opensLane ? key : null;
      }
      span = _place(lane, start, null, false, first: key, last: key);
    }
    span._include(key);
    // A late finish with later messages after it no longer ends the lane.
    if (message.finishesLane && span._last == key) {
      span
        ..end = key
        ..finished = true;
    }
    _messages[id] = key;
    _reveal(message);
    return message;
  }

  /// Adds a page of older history, sorted oldest first. Rows that already
  /// exist keep their graph.
  void prepend(List<Message> page) {
    final first = <String, RowKey>{}, opening = <String, RowKey>{};
    for (final Message(:id, :key, :lane, :opensLane) in page) {
      _messages[id] = key;
      first.putIfAbsent(lane.id, () => key);
      if (opensLane) opening.putIfAbsent(lane.id, () => key);
      for (final span in _byLane[lane.id] ?? const <LaneSpan>[]) {
        if (span.covers(key)) span._include(key);
      }
    }
    // First let known lanes find their start, which frees columns above it.
    page.forEach(_reveal);
    // Then place lanes that were unknown so far, newest first.
    for (final Message(:key, :lane, :finishesLane) in page.reversed) {
      final spans = _byLane[lane.id] ?? const <LaneSpan>[];
      if (spans.any((s) => s.covers(key))) continue;
      final oldest = first[lane.id]!;
      final RowKey? start;
      if (spans.isNotEmpty) {
        start = oldest; // Older than the known start, so it stands alone.
      } else {
        final known = lane.isThread ? _messages[lane.root] : opening[lane.id];
        start = known == null ? null : _older(known, oldest);
      }
      _place(lane, start, key, finishesLane, first: oldest, last: key);
    }
  }

  /// Gives lanes their start that waited for [message] as their opening
  /// message or thread root.
  void _reveal(Message message) {
    for (final span in _waitingForRoot.remove(message.id) ?? const []) {
      span._startAt(message.key);
    }
    if (!message.opensLane || message.lane.isThread) return;
    for (final span in _byLane[message.lane.id] ?? const <LaneSpan>[]) {
      if (span.start == null) span._startAt(message.key);
    }
  }

  /// What the row of the message at [key] draws.
  RowGraph rowOf(RowKey key, String lane) => _row(
    (span) => RowLane(
      lane: span.lane.id,
      label: span.lane.label,
      column: span.column,
      color: _color(span),
      above: span.start == null || span.start! < key,
      below: span.end == null || span.end! > key,
      node: span.lane.id == lane,
      head: span.start == key && !_forks(span),
      check: span.end == key && span.finished && _parentAfter(span) == null,
      forkFrom: span.start == key && _forks(span)
          ? _spanOf(span.lane.parent, key)?.column
          : null,
      mergeInto: span.end == key && span.finished
          ? _parentAfter(span)?.column
          : null,
    ),
    key,
  );

  /// What a separator directly before the message at [key] draws.
  RowGraph gapBefore(RowKey key) => _row(
    (span) => span.start == null || span.start! < key ? _through(span) : null,
    key,
  );

  /// What the space below the newest row draws.
  RowGraph get tail => RowGraph([for (final span in open) _through(span)]);

  RowGraph _row(RowLane? Function(LaneSpan) build, RowKey key) =>
      RowGraph(spansAt(key).map(build).nonNulls.toList());

  RowLane _through(LaneSpan span) => RowLane(
    lane: span.lane.id,
    label: span.lane.label,
    column: span.column,
    color: _color(span),
    above: true,
    below: true,
  );

  int _color(LaneSpan span) =>
      span.column == overflowColumn ? RowLane.neutral : span.lane.color;

  bool _forks(LaneSpan span) =>
      span.lane.isThread && _messages[span.lane.root] == span.start;

  LaneSpan? _spanOf(String? lane, RowKey key) =>
      _byLane[lane]?.where((s) => s.covers(key)).firstOrNull;

  /// The parent lane, if it runs on below the end of [span].
  LaneSpan? _parentAfter(LaneSpan span) {
    final parent = _spanOf(span.lane.parent, span.end!);
    return parent != null && (parent.end == null || parent.end! > span.end!)
        ? parent
        : null;
  }

  LaneSpan _place(
    Lane lane,
    RowKey? start,
    RowKey? end,
    bool finished, {
    required RowKey first,
    required RowKey last,
  }) {
    final column = _freeColumn(lane, start, end);
    final span = LaneSpan._(lane, column, start, end, finished, first, last);
    _insert(_columns[column], span);
    _insert(_byLane.putIfAbsent(lane.id, () => []), span);
    if (lane.isThread && start == null) {
      _waitingForRoot.putIfAbsent(lane.root!, () => []).add(span);
    }
    return span;
  }

  /// Moves the end down. If another lane is in the way there, the whole span
  /// changes its column, because a lane in two pieces would look like two.
  void _extend(LaneSpan span, RowKey? end) {
    _columns[span.column].remove(span);
    if (!_isFree(span.column, span.start, end)) {
      span.column = _freeColumn(span.lane, span.start, end);
    }
    span.end = end;
    _insert(_columns[span.column], span);
  }

  int _freeColumn(Lane lane, RowKey? start, RowKey? end) {
    var column = trunk == null || lane.id == trunk ? 0 : 1;
    while (column < maxColumns && !_isFree(column, start, end)) {
      column++;
    }
    return column;
  }

  static void _insert(List<LaneSpan> spans, LaneSpan span) {
    final start = span.start;
    spans.insert(start == null ? 0 : _firstAfter(spans, start), span);
  }

  bool _isFree(int column, RowKey? start, RowKey? end) {
    final spans = _columns[column];
    if (spans.isEmpty) return true;
    final last = end == null ? spans.length : _firstAfter(spans, end);
    if (last == 0) return true;
    final before = spans[last - 1];
    return start != null && before.end != null && before.end! < start;
  }

  Iterable<LaneSpan> _covering(int column, RowKey key) {
    final spans = _columns[column];
    if (column == overflowColumn) return spans.where((s) => s.covers(key));
    final next = _firstAfter(spans, key);
    return next > 0 && spans[next - 1].covers(key)
        ? [spans[next - 1]]
        : const [];
  }

  /// Index of the first span that starts after [key].
  static int _firstAfter(List<LaneSpan> spans, RowKey key) {
    var low = 0, high = spans.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (spans[middle]._startsBy(key)) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}

RowKey _older(RowKey a, RowKey b) => a < b ? a : b;
