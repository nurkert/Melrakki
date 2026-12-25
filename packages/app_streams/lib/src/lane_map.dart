// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'lanes.dart';

final class _Row {
  _Row(this.place, this.message);

  final RowPlace place;
  Message message;

  /// Whose messages it counts to, also if there are too few for a lane.
  _Lane? lane;

  /// Whether that lane was over just before this message, as it was drawn when
  /// this was its oldest one here. Null if the rules decide.
  bool? isApart;

  /// Used while the shown rows are chosen.
  bool isShownAlone = false;
}

final class _Lane {
  _Lane(this.id, this.rootId);

  LaneId id;
  String? rootId;
  LaneNote? note;

  /// Its messages, oldest first. Not kept for the main lane.
  final rows = <_Row>[];

  /// Whether it had enough messages once. It stays one while the chat is open.
  bool isLane = false;
  bool isOpen = false;

  /// Whether it had not rested when the chat was opened, or something woke it
  /// since. It does not fall asleep while the chat is open, also not if a gap
  /// takes its messages away.
  bool isAwake = false;

  /// Whether it has messages that are not here, as after a gap. Without any
  /// message at all it is over.
  bool hasUnloaded = false;

  /// Whether the user ended it, and nothing came after that.
  bool isFinished = false;
  bool isShown = true;

  /// The one that became a lane first has the lowest.
  int age = 0;

  /// Its newest message on the server, also if that is not here any more.
  String? lastSentId;

  /// The lane has only rows before this one, because it became one without a
  /// new message, when the later rows were there already.
  RowPlace? until;

  /// It opened without a new message, so its line begins only here, after the
  /// rows that were there. What it had before is drawn as over.
  RowPlace? from;

  /// Oldest first.
  List<_Stretch> stretches = const [];

  /// Of the newest stretch, or the one that is remembered.
  int? column;

  _Row? get newestSent {
    for (var i = rows.length - 1; i >= 0; i--) {
      if (!rows[i].message.isUnsent) return rows[i];
    }
    return null;
  }

  /// Whether nothing but a reason to hold it keeps it open.
  bool get isOver =>
      isFinished ||
      rows.isNotEmpty &&
          rows.every((r) => r.message.content is RedactedContent);

  void wake() {
    isAwake = true;
    isFinished = false;
  }

  void add(_Row row) => rows.insert(firstFrom(row.place), row);
  void remove(_Row row) {
    rows.removeAt(firstFrom(row.place));
    row.isApart = null;
  }

  /// The index of the first message at or after [place].
  int firstFrom(RowPlace place) {
    var low = 0, high = rows.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (rows[middle].place < place) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// Before older messages come: they can neither cut the line that runs to
  /// the oldest row, nor join a lane whose start is there.
  void keepStart() {
    if (rows.isEmpty || stretches.isEmpty) return;
    // Its messages here stand in the main lane.
    if (until case final until? when until <= rows.first.place) return;
    rows.first.isApart = stretches.first.start != null;
  }
}

/// A lane between two rows, in one column. It contains both.
final class _Stretch implements Comparable<_Stretch> {
  _Stretch(
    this.lane,
    this.start,
    this.end, {
    required this.isFork,
    this.isOver = false,
  });

  final _Lane lane;

  /// Null while the start is not loaded: the lane runs up to the oldest row,
  /// so older messages change none that is there.
  final RowPlace? start;

  /// Null while the lane is open.
  final RowPlace? end;

  /// Whether it branches off at [start].
  final bool isFork;
  final bool isOver;
  int column = 0;

  /// The column it had before it changed, and whether it has the same rows.
  int? before;
  bool isKept = false;

  bool isLike(_Stretch other) =>
      other.start == start &&
      other.end == end &&
      other.isFork == isFork &&
      other.isOver == isOver;

  /// Whether it has a place in common with the rows [from] one [to] another.
  /// Null has no end in that direction.
  bool reaches(RowPlace? from, RowPlace? to) =>
      (start == null || to == null || start! <= to) &&
      (end == null || from == null || from <= end!);

  /// Whether one could see it before as [old].
  bool continues(_Stretch old, (RowPlace, RowPlace)? stayed) {
    if (end == null && old.end == null) return true;
    if (stayed == null) return false;
    var (from, to) = stayed;
    if (old.start case final start? when from < start) from = start;
    if (old.end case final end? when end < to) to = end;
    return from <= to && reaches(from, to);
  }

  bool covers(RowPlace place) =>
      (start == null || start! <= place) && (end == null || place <= end!);

  /// By start.
  @override
  int compareTo(_Stretch other) => switch ((start, other.start)) {
    (null, null) => 0,
    (null, _) => -1,
    (_, null) => 1,
    (final a?, final b?) => a.compareTo(b),
  };
}

/// Which lane stands in which column. A row is answered by one search for each
/// column, so nothing is stored for each row.
final class _LaneMap {
  _LaneMap(this.shared, _Lane main)
    : _columns = List.generate(shared, (_) => []) {
    main.column = 0;
    main.stretches = [_Stretch(main, null, null, isFork: false)];
    _columns[0].addAll(main.stretches);
  }

  /// The column after all others, for the lanes without one of their own.
  final int shared;

  /// By start, and never two at the same place. The first one belongs to the
  /// main lane alone.
  final List<List<_Stretch>> _columns;
  final _shared = <_Stretch>[];

  /// Those that a shown lane uses.
  List<int> get columnsShown => [
    for (final (column, stretches) in [..._columns, _shared].indexed)
      if (stretches.any((s) => s.lane.isShown)) column,
  ];

  Iterable<_Stretch> at(RowPlace place) => [
    for (final stretches in _columns) ?_at(stretches, place),
  ];

  int columnAt(_Lane lane, RowPlace place) =>
      lane.stretches.firstWhere((s) => s.covers(place)).column;

  /// Gives lanes new stretches. One that was there keeps its column, unless
  /// another lane stands in its way now; a new one takes the last column of its
  /// lane or the lowest free one. A lane does not leave the shared column while
  /// it is open: its colour would change.
  ///
  /// [stayed] are the ends of the rows that were there before the change and
  /// still are: only in them, or at its tab, a line can be the one it was.
  void place(Map<_Lane, List<_Stretch>> lanes, (RowPlace, RowPlace)? stayed) {
    final changed = <_Stretch>[];
    for (final MapEntry(key: lane, value: next) in lanes.entries) {
      final old = lane.stretches;
      var head = 0, tail = 0;
      final shorter = old.length < next.length ? old.length : next.length;
      while (head < shorter && old[head].isLike(next[head])) {
        head++;
      }
      while (tail < shorter - head &&
          old[old.length - 1 - tail].isLike(next[next.length - 1 - tail])) {
        tail++;
      }
      final gone = old.sublist(head, old.length - tail);
      final fresh = next.sublist(head, next.length - tail);
      for (final stretch in gone) {
        (stretch.column == shared ? _shared : _columns[stretch.column]).remove(
          stretch,
        );
      }
      for (final stretch in fresh) {
        final before = gone
            .where((s) => stretch.continues(s, stayed))
            .lastOrNull;
        stretch
          ..before = before?.column
          ..isKept =
              before != null &&
              before.start == stretch.start &&
              before.end == stretch.end;
      }
      changed.addAll(fresh);
      lane.stretches = [
        ...old.take(head),
        ...fresh,
        ...old.skip(old.length - tail),
      ];
    }
    changed.sort(_byRight);
    for (final stretch in changed) {
      final column = stretch.column = _columnFor(stretch);
      if (column == shared) {
        _shared.add(stretch);
      } else {
        final stretches = _columns[column];
        stretches.insert(_firstAfter(stretches, stretch.start), stretch);
        if (!stretch.isKept) stretch.lane.column ??= column;
      }
    }
    for (final lane in lanes.keys) {
      final last = lane.stretches.lastOrNull;
      if (last == null) continue;
      lane.column = last.column == shared && !lane.isOpen ? null : last.column;
    }
  }

  /// Who chooses first: those that had a place, the open ones, those that
  /// remember a column, then from top to bottom.
  static int _byRight(_Stretch a, _Stretch b) {
    int first(bool a, bool b) => a == b ? 0 : (a ? -1 : 1);
    for (final order in [
      first(a.isKept, b.isKept),
      first(a.before != null, b.before != null),
      first(a.end == null, b.end == null),
      first(a.lane.column != null, b.lane.column != null),
      a.compareTo(b),
    ]) {
      if (order != 0) return order;
    }
    return a.lane.id.key.compareTo(b.lane.id.key);
  }

  int _columnFor(_Stretch stretch) {
    final wanted = stretch.before ?? stretch.lane.column;
    if (wanted == shared) return shared;
    if (wanted != null && _isFree(wanted, stretch)) return wanted;
    for (var column = 1; column < shared; column++) {
      if (_isFree(column, stretch)) return column;
    }
    return shared;
  }

  bool _isFree(int column, _Stretch stretch) {
    final stretches = _columns[column];
    final end = stretch.end;
    final next = end == null ? stretches.length : _firstAfter(stretches, end);
    return next == 0 ||
        !stretches[next - 1].reaches(stretch.start, stretch.end);
  }

  static _Stretch? _at(List<_Stretch> stretches, RowPlace place) {
    final next = _firstAfter(stretches, place);
    return next > 0 && stretches[next - 1].covers(place)
        ? stretches[next - 1]
        : null;
  }

  /// The index of the first one that starts after [place], or after the oldest
  /// row without one.
  static int _firstAfter(List<_Stretch> stretches, RowPlace? place) {
    if (place == null) return 0;
    var low = 0, high = stretches.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      final start = stretches[middle].start;
      if (start == null || start <= place) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}
