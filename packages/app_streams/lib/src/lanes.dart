// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'lane_filter.dart';
import 'lane_source.dart';
import 'row_order.dart';

part 'lane_map.dart';

/// A lane that has not ended: one reply tab.
final class OpenLane {
  const OpenLane({
    required this.lane,
    required this.column,
    required this.isShared,
    required this.rootId,
    required this.root,
    required this.unread,
    required this.isShown,
  });

  final LaneId lane;
  final int column;

  /// Whether [column] is the one of all lanes that found no other place.
  final bool isShared;

  /// The message the lane branches off at: `SendTarget.threadId` for an answer.
  final String? rootId;

  /// Null if it is not among the messages.
  final Message? root;

  /// The main lane counts what has no tab of its own as well, so all tabs
  /// together have every unread message.
  final int unread;
  final bool isShown;

  @override
  bool operator ==(Object other) =>
      other is OpenLane &&
      other.lane == lane &&
      other.column == column &&
      other.isShared == isShared &&
      other.rootId == rootId &&
      other.root == root &&
      other.unread == unread &&
      other.isShown == isShown;

  @override
  int get hashCode => Object.hash(lane, column, rootId, unread, isShown);
}

final class LanesState {
  LanesState._(
    this._lanes, {
    required this.shown,
    required this.open,
    required this.columns,
    required this.filter,
    required this.changedNotes,
  });

  final Lanes _lanes;

  /// Newest first. The same list as before if nothing in it changed. A thread
  /// that is shown without its lane of origin keeps the message it answers.
  final List<Message> shown;

  /// By column. Empty if only the main lane is open: then there are no tabs.
  final List<OpenLane> open;

  /// The columns that shown lanes use, in order. The index in it is the place
  /// on the screen, so hidden lanes leave no gap. Empty without lanes.
  final List<int> columns;

  /// The one that was asked for, or all lanes if that would show none.
  final LaneFilter filter;

  /// To be stored, each only once.
  final List<LaneNote> changedNotes;

  /// What the row of a shown message draws. Null in a chat without lanes. Only
  /// the newest state can be asked: keep the answer to compare it later.
  RowGraph? graphOf(String messageId) {
    assert(identical(_lanes._newest, this), 'A newer state is there.');
    return _lanes._graphOf(messageId);
  }
}

/// Works out the lanes of a chat, step by step. One for each time a chat is
/// opened.
///
/// While it is open, only the user ends a lane, and older messages change
/// nothing in the rows that are there.
final class Lanes {
  /// [maxColumns] counts the main lane and not the shared column after them.
  /// [notes] are the stored ones of this chat. At [openedAt] it is decided
  /// which lanes have rested long enough to be over.
  Lanes({
    required this.source,
    required this.maxColumns,
    required this.openedAt,
    Iterable<LaneNote> notes = const [],
  }) : assert(maxColumns > 0) {
    for (final note in notes) {
      if (note.lane.isMain) continue;
      final column = note.column;
      _lane(note.lane)
        ..note = note
        ..column = column != null && column > 0 && column < maxColumns
            ? column
            : null;
    }
  }

  /// More are not worked out: their messages stay in the main lane.
  static const most = 2000;

  final LaneSource source;
  final int maxColumns;
  final DateTime openedAt;

  late final _map = _LaneMap(maxColumns, _main);
  final _main = _Lane(const LaneId.main(), null)
    ..isLane = true
    ..isOpen = true;
  final _lanes = <LaneId, _Lane>{};
  final _byRoot = <String, _Lane>{};

  /// New names of lanes whose first message was not sent before.
  final _renamed = <LaneId, LaneId>{};

  List<Message> _messages = const [];

  /// Newest first, as [_messages].
  final _rows = <_Row>[];
  final _byId = <String, _Row>{};
  var _hasOlder = true;
  var _derived = 0;

  Set<LaneId> _held = const {};
  Map<String?, int> _unread = const {};

  /// Lanes to be worked out anew, and those with a note to be stored.
  final _touched = <_Lane>{};
  final _noted = <_Lane>{};

  List<_Row> _shownRows = const [];
  List<Message> _shown = const [];
  LanesState? _newest;

  /// The name a lane has now. It changes once when the server accepts the own
  /// message it branches off at.
  LaneId current(LaneId lane) => _renamed[lane] ?? lane;

  /// Ends an open lane by hand; the next state has the note to be stored. It
  /// stays open as long as something in it is unread, held or not sent. False
  /// if it cannot be ended.
  bool finish(LaneId id) {
    final lane = _lanes[current(id)];
    if (lane == null || !lane.isLane || !lane.isOpen) return false;
    final last = lane.rows.where((r) => !r.message.isUnsent).lastOrNull;
    if (last == null) return false;
    lane.note = LaneNote(
      lane.id,
      column: lane.note?.column,
      finishedAfter: last.message.id,
    );
    _touched.add(lane);
    _noted.add(lane);
    return true;
  }

  /// Follows [state]. States in between can be left out. [held] are the lanes
  /// that must not rest because of a draft or a scheduled message; unread and
  /// unsent messages hold a lane by themselves.
  LanesState next(
    TimelineState state,
    LaneFilter filter, {
    Set<LaneId> held = const {},
  }) {
    var isOnlyPage = false;
    var oldest = _rows.lastOrNull?.place, newest = _rows.firstOrNull?.place;
    if (!identical(state.messages, _messages)) {
      final changes = changesBetween(_messages, state.messages);
      if (_isPage(changes, state.messages.length)) {
        final page = changes.removeLast();
        isOnlyPage = changes.isEmpty;
        _addPage(state.messages.sublist(page.index));
      }
      oldest = _rows.lastOrNull?.place;
      newest = _rows.firstOrNull?.place;
      _apply(changes, state.messages);
      _messages = state.messages;
    }
    _hasOlder = state.hasOlder;
    _hold({for (final lane in held) current(lane)});
    // With a page the count can grow by older messages. These open no lane,
    // because its line would run through the rows that are there.
    if (!isOnlyPage) _count(state.unreadOf);
    _unread = state.unreadOf;
    _settle(oldest, newest);
    return _show(state, filter);
  }

  /// Whether the last change adds messages older than all that stay.
  bool _isPage(List<MessageChange> changes, int length) {
    final last = changes.lastOrNull;
    if (last is! MessagesInserted || last.index + last.count != length) {
      return false;
    }
    var staying = _rows.length;
    for (final change in changes) {
      if (change is MessagesRemoved) staying -= change.count;
    }
    return staying > 0;
  }

  void _addPage(List<Message> page) {
    final oldest = _rows.last.place, newest = _rows.first.place;
    for (final lane in _lanes.values) {
      if (lane.isLane) lane.keepStart();
    }
    final touched = <_Lane>{};
    for (final row in _insert(_rows.length, page)) {
      final lane = _laneOf(row.message);
      if (lane != _main) {
        lane.add(row);
        touched.add(lane);
      }
      row.lane = lane;
      if (_byRoot[row.message.id] case final lane?) touched.add(lane);
    }
    for (final lane in touched) {
      if (!lane.isLane && _isKnown(lane, 0)) {
        _become(lane);
        lane.until = oldest;
      }
    }
    _place(touched, oldest, newest);
  }

  void _apply(List<MessageChange> changes, List<Message> after) {
    final isFirst = _rows.isEmpty;
    final added = <_Row>[], updated = <_Row>[];
    final renamed = <(String, String)>[];
    for (final change in changes) {
      switch (change) {
        case MessagesInserted(:final index, :final count):
          added.addAll(_insert(index, after.sublist(index, index + count)));
        case MessagesRemoved(:final index, :final count):
          for (final row in _rows.getRange(index, index + count)) {
            final id = row.message.id;
            // The same message can already stand in another place.
            if (_byId[id] == row) _byId.remove(id);
            _touchRoot(id);
            _takeOut(row);
          }
          _rows.removeRange(index, index + count);
        case MessageUpdated(:final index):
          final row = _rows[index];
          final before = row.message.id;
          row.message = after[index];
          updated.add(row);
          if (row.message.id == before) continue;
          _byId.remove(before);
          _byId[row.message.id] = row;
          renamed.add((before, row.message.id));
      }
    }
    for (final (before, id) in renamed) {
      _rename(before, id);
    }
    for (final row in updated) {
      if (_laneOf(row.message) == row.lane) {
        if (row.lane != _main) _touched.add(row.lane!);
      } else {
        _takeOut(row);
        added.add(row);
      }
    }
    for (final row in added) {
      final lane = row.lane = _laneOf(row.message);
      _touchRoot(row.message.id);
      if (lane == _main) continue;
      lane
        ..add(row)
        ..until = null
        ..isAwake |= !isFirst && lane.rows.last == row;
      _touched.add(lane);
    }
  }

  /// Oldest first.
  List<_Row> _insert(int index, List<Message> messages) {
    final places = RowPlace.between(
      index < _rows.length ? _rows[index].place : null,
      index > 0 ? _rows[index - 1].place : null,
      messages.length,
    );
    final rows = [
      for (final (i, place) in places.indexed)
        _Row(place, messages[messages.length - 1 - i]),
    ];
    for (final row in rows) {
      _byId[row.message.id] = row;
    }
    _rows.insertAll(index, rows.reversed);
    return rows;
  }

  void _takeOut(_Row row) {
    final lane = row.lane;
    if (lane == null || lane == _main) return;
    lane.remove(row);
    _touched.add(lane);
  }

  void _touchRoot(String id) {
    if (_byRoot[id] case final lane?) _touched.add(lane);
  }

  void _rename(String before, String id) {
    final lane = _byRoot.remove(before);
    final name = source.laneFrom(id);
    if (lane == null || name == null || _lanes.containsKey(name)) return;
    _lanes.remove(lane.id);
    for (final MapEntry(:key, :value) in _renamed.entries.toList()) {
      if (value == lane.id) _renamed[key] = name;
    }
    _renamed[lane.id] = name;
    lane
      ..id = name
      ..rootId = id;
    if (lane.note case final note?) {
      lane.note = LaneNote(
        name,
        column: note.column,
        finishedAfter: note.finishedAfter,
      );
      _noted.add(lane);
    }
    _lanes[name] = lane;
    _byRoot[id] = lane;
    _touched.add(lane);
  }

  _Lane _laneOf(Message message) => _lane(source.laneOf(message));

  _Lane _lane(LaneId id) {
    if (id.isMain) return _main;
    final name = current(id);
    return _lanes[name] ??= () {
      final root = source.rootOf(name);
      final lane = _Lane(name, root);
      if (root != null) _byRoot[root] = lane;
      return lane;
    }();
  }

  void _hold(Set<LaneId> held) {
    for (final id in held.difference(_held)) {
      // Something is written in it now, so its line may reach the end.
      _touched.add(_lane(id)..until = null);
    }
    for (final id in _held.difference(held)) {
      _touched.add(_lane(id));
    }
    _held = held;
  }

  void _count(Map<String?, int> unread) {
    for (final root in {..._unread.keys, ...unread.keys}) {
      if (root == null || _unread[root] == unread[root]) continue;
      if (source.laneFrom(root) case final id?) _touched.add(_lane(id));
    }
  }

  int _unreadIn(_Lane lane) => _unread[lane.rootId] ?? 0;

  /// Whether there are enough messages for a lane. Some may not be loaded: then
  /// the unread ones say it, or that it was one before.
  bool _isKnown(_Lane lane, int unread) =>
      lane.rows.length >= source.least ||
      !_byId.containsKey(lane.rootId) &&
          (lane.note != null || unread >= source.least) &&
          (lane.rows.isNotEmpty || unread > 0 || _held.contains(lane.id));

  void _become(_Lane lane) {
    if (_derived >= most) return;
    _derived++;
    lane.isLane = true;
  }

  void _settle(RowPlace? oldest, RowPlace? newest) {
    for (final lane in _touched) {
      final last = lane.rows.lastOrNull;
      if (!lane.isLane && _isKnown(lane, _unreadIn(lane))) {
        _become(lane);
        if (last != null && !_hasRested(last)) lane.isAwake = true;
      }
      lane.isOpen = lane.isLane && lane.until == null && _isOpen(lane, last);
    }
    _place(_touched, oldest, newest);
    _touched.clear();
  }

  bool _isOpen(_Lane lane, _Row? last) {
    if (_held.contains(lane.id) ||
        _unreadIn(lane) > 0 ||
        lane.rows.any((r) => r.message.isUnsent)) {
      return lane.isAwake = true;
    }
    if (last == null) return lane.isAwake;
    return lane.isAwake &&
        last.message.id != lane.note?.finishedAfter &&
        lane.rows.any((r) => r.message.content is! RedactedContent);
  }

  bool _hasRested(_Row last) {
    final rest = source.rest;
    return rest != null && !last.message.time.add(rest).isAfter(openedAt);
  }

  void _place(Iterable<_Lane> lanes, RowPlace? oldest, RowPlace? newest) {
    _map.place(
      {
        for (final lane in lanes)
          if (lane.isLane) lane: _stretchesOf(lane),
      },
      oldest,
      newest,
    );
    for (final lane in lanes) {
      final column = lane.column;
      if (!lane.isOpen || column == null || column == _map.shared) continue;
      if (lane.note?.column == column) continue;
      lane.note = LaneNote(
        lane.id,
        column: column,
        finishedAfter: lane.note?.finishedAfter,
      );
      _noted.add(lane);
    }
  }

  /// Oldest first.
  List<_Stretch> _stretchesOf(_Lane lane) {
    final until = lane.until;
    final rows = until == null
        ? lane.rows
        : lane.rows.sublist(0, lane.firstFrom(until));
    final root = _byId[lane.rootId]?.place;
    if (rows.isEmpty) {
      return [
        if (lane.isOpen) _Stretch(lane, root, null, isFork: root != null),
      ];
    }
    final found = <_Stretch>[];
    var first = 0;
    for (var i = 1; i <= rows.length; i++) {
      final isLast = i == rows.length;
      if (!isLast && !_isApart(lane, rows[i - 1], rows[i])) continue;
      final from = rows[first].place;
      final before = first == 0 ? null : rows[first - 1].place;
      final isFork =
          root != null && root < from && (before == null || before < root);
      found.add(
        _Stretch(
          lane,
          isFork
              ? root
              : before == null && root == null
              ? null
              : from,
          isLast && lane.isOpen ? null : rows[i - 1].place,
          isFork: isFork,
          isOver:
              !isLast ||
              until == null ||
              rows[i - 1].message.id == lane.note?.finishedAfter ||
              _hasRested(rows[i - 1]),
        ),
      );
      first = i;
    }
    return found;
  }

  /// Whether [lane] was over between two of its messages.
  bool _isApart(_Lane lane, _Row a, _Row b) {
    if (b.isApart case final isApart?) return isApart;
    if (a.message.id == lane.note?.finishedAfter) return true;
    final rest = source.rest;
    return rest != null && b.message.time.difference(a.message.time) >= rest;
  }

  LanesState _show(TimelineState state, LaneFilter wanted) {
    var filter = wanted.renamed(current);
    if (!filter.isAll &&
        !filter.shows(_main.id) &&
        !_lanes.values.any((l) => l.isLane && filter.shows(l.id))) {
      filter = const LaneFilter.all();
    }
    for (final lane in [_main, ..._lanes.values]) {
      lane.isShown = filter.shows(lane.id);
    }
    if (filter.isAll) {
      _shownRows = _rows;
      _shown = state.messages;
    } else {
      final roots = _main.isShown ? const <_Row>[] : _rootsShownAlone();
      for (final row in roots) {
        row.isShownAlone = true;
      }
      _shownRows = [
        for (final row in _rows)
          if (row.isShownAlone || _standing(row).isShown) row,
      ];
      for (final row in roots) {
        row.isShownAlone = false;
      }
      if (!_isShown(_shownRows)) {
        _shown = List.unmodifiable(_shownRows.map((r) => r.message));
      }
    }
    final notes = [
      for (final lane in _noted)
        if (!(_byId[lane.rootId]?.message.isUnsent ?? false)) lane,
    ];
    _noted.removeAll(notes);
    return _newest = LanesState._(
      this,
      shown: _shown,
      open: _tabs(state.unreadOf),
      columns: _derived == 0 ? const [] : _map.columnsShown,
      filter: filter,
      changedNotes: [for (final lane in notes) lane.note!],
    );
  }

  /// Whether [rows] are the messages of the state before.
  bool _isShown(List<_Row> rows) {
    if (rows.length != _shown.length) return false;
    for (var i = 0; i < rows.length; i++) {
      if (!identical(rows[i].message, _shown[i])) return false;
    }
    return true;
  }

  /// First messages of shown lanes. They are there also if their own lane is
  /// hidden.
  List<_Row> _rootsShownAlone() => [
    for (final lane in _lanes.values)
      if (lane.isShown && lane.stretches.any((s) => s.isFork))
        _byId[lane.rootId]!,
  ];

  List<OpenLane> _tabs(Map<String?, int> unread) {
    final open = [
      for (final lane in _lanes.values)
        if (lane.isLane && lane.isOpen) lane,
    ];
    if (open.isEmpty) return const [];
    open.sort((a, b) {
      final byColumn = a.column!.compareTo(b.column!);
      return byColumn != 0
          ? byColumn
          : a.stretches.last.compareTo(b.stretches.last);
    });
    var rest = unread.values.fold(0, (sum, n) => sum + n);
    OpenLane tab(_Lane lane, int unread) => OpenLane(
      lane: lane.id,
      column: lane.column!,
      isShared: lane.column == _map.shared,
      rootId: lane.rootId,
      root: _byId[lane.rootId]?.message,
      unread: unread,
      isShown: lane.isShown,
    );
    final tabs = <OpenLane>[];
    for (final lane in open) {
      final count = unread[lane.rootId] ?? 0;
      rest -= count;
      tabs.add(tab(lane, count));
    }
    return List.unmodifiable([tab(_main, rest), ...tabs]);
  }

  /// The lane a row stands in. A thread that is no lane stands in the main one.
  _Lane _standing(_Row row) {
    final lane = row.lane!;
    final until = lane.until;
    return lane.isLane && (until == null || row.place < until) ? lane : _main;
  }

  RowGraph? _graphOf(String messageId) {
    final row = _byId[messageId];
    if (row == null || _derived == 0) return null;
    final index = _indexOf(_shownRows, row.place);
    if (index == null) return null;
    final newer = index == 0 ? null : _shownRows[index - 1].place;
    final older = index + 1 == _shownRows.length
        ? null
        : _shownRows[index + 1].place;
    final standing = _standing(row);
    final own = standing.isShown ? standing : _byRoot[messageId]!;

    RowLane draw(_Stretch stretch) {
      final _Stretch(:lane, :column, :start, :end) = stretch;
      // Between two shown rows, so that a lane whose first row is hidden
      // starts at the next one.
      final above = start == null
          ? older != null || _hasOlder
          : older != null && start <= older;
      final below = end == null || newer != null && newer <= end;
      final from = stretch.isFork && start == row.place && standing.isShown
          ? _map.columnAt(standing, row.place)
          : null;
      final isEnd = !below && stretch.isOver;
      return RowLane(
        lane: column == _map.shared ? null : lane.id,
        column: column,
        above: above,
        below: below,
        isNode: lane == own,
        isStart: !above && from == null,
        isEnd: isEnd,
        forkFrom: from,
        mergeInto: isEnd && lane != _main && _main.isShown ? 0 : null,
      );
    }

    final shared = [
      for (final stretch in _map.sharedAt(row.place))
        if (stretch.lane.isShown) draw(stretch),
    ];
    return RowGraph([
      for (final stretch in _map.at(row.place))
        if (stretch.lane.isShown) draw(stretch),
      if (shared.isNotEmpty) _joined(shared),
    ], own: own.id);
  }

  /// One line for all lanes of the shared column. A message starts, ends and
  /// forks at most one lane each, so nothing is lost.
  RowLane _joined(List<RowLane> lanes) => RowLane(
    lane: null,
    column: _map.shared,
    above: lanes.any((l) => l.above),
    below: lanes.any((l) => l.below),
    isNode: lanes.any((l) => l.isNode),
    isStart: lanes.any((l) => l.isStart),
    isEnd: lanes.any((l) => l.isEnd),
    forkFrom: lanes.map((l) => l.forkFrom).nonNulls.firstOrNull,
    mergeInto: lanes.map((l) => l.mergeInto).nonNulls.firstOrNull,
  );

  static int? _indexOf(List<_Row> rows, RowPlace place) {
    var low = 0, high = rows.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (place < rows[middle].place) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low < rows.length && rows[low].place == place ? low : null;
  }
}

extension on Message {
  bool get isUnsent => (delivery ?? Delivery.sent) != Delivery.sent;
}
