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

  /// By column, in the shared one by age. Empty if only the main lane is open
  /// and nothing is hidden: then there are no tabs. The newest row need not
  /// have the line of each: one that opened without a new message waits for the
  /// next row.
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
/// While it is open, only the user ends a lane, and only messages that arrive
/// or change alter the rows that are there. A lane that opens for another
/// reason, such as a draft or older messages, has its tab at once and its line
/// from the next row on.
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
  var _age = 0;

  /// Never goes down, so that a row at the end is after all that were there.
  RowPlace? _highest;

  /// The keys of messages that waited to be sent when the user finished their
  /// lane. They do not open it again, also if a gap took them away meanwhile.
  final _waited = <String>{};

  Set<LaneId> _held = const {};
  Map<String?, int> _unread = const {};

  /// Null before the first state.
  LaneFilter? _wanted;

  /// Lanes to be worked out anew. Of these: those that got a message which is
  /// not from an older page.
  final _touched = <_Lane>{};
  final _grown = <_Lane>{};

  /// Lanes that a page of older messages belongs to, and those that had none on
  /// the server before it.
  final _paged = <_Lane>{};
  final _found = <_Lane>{};

  /// Those with a note to be stored.
  final _noted = <_Lane>{};

  List<_Row> _shownRows = const [];
  List<Message> _shown = const [];
  LanesState? _newest;

  /// The name a lane has now. It changes when the server accepts the own message
  /// it branches off at.
  LaneId current(LaneId lane) => _renamed[lane] ?? lane;

  /// Ends an open lane by hand; the next state has the note to be stored. It
  /// stays open as long as something in it is unread, held or not sent, and
  /// what waits to be sent now does not open it again. False if it is not open.
  bool finish(LaneId id) {
    final lane = _lanes[current(id)];
    if (lane == null || !lane.isLane || !lane.isOpen) return false;
    lane.isFinished = true;
    _waited.addAll([
      for (final row in lane.rows)
        if (row.message.isUnsent) row.message.key,
    ]);
    _touched.add(lane);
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
    final boundary = _rows.lastOrNull?.place;
    var stayed = _rows.isEmpty ? null : (boundary!, _rows.first.place);
    if (!identical(state.messages, _messages)) {
      final last = _rows.lastOrNull;
      final changes = changesBetween(_messages, state.messages);
      if (_isPage(changes, state.messages.length)) {
        final page = changes.removeLast();
        _addPage(state.messages.sublist(page.index));
      }
      stayed = _apply(changes, state.messages, last);
      _messages = state.messages;
    }
    _hasOlder = state.hasOlder;
    _hold({for (final lane in held) current(lane)});
    _count(state.unreadOf);
    final wanted = filter.renamed(current);
    if (_wanted != null && wanted != _wanted) _joinLater();
    _wanted = wanted;
    _settle(stayed == null ? null : boundary);
    _place({..._touched, ..._paged}, stayed);
    _touched.clear();
    _paged.clear();
    _grown.clear();
    _found.clear();
    return _show(state, wanted);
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
    final oldest = _rows.last.place;
    for (final lane in _lanes.values) {
      if (lane.isLane) lane.keepStart();
      // The rows before it are gone after a gap; these are the next ones.
      if (lane.until case final until? when until < oldest) lane.until = oldest;
    }
    final touched = <_Lane>{};
    for (final row in _insert(_rows.length, page)) {
      final lane = row.lane = _laneOf(row.message);
      if (lane != _main) {
        if (lane.newestSent == null) _found.add(lane);
        touched.add(lane..add(row));
      }
      if (_byRoot[row.message.id] case final lane?) touched.add(lane);
    }
    _place(touched, (oldest, _rows.first.place));
    _paged.addAll(touched);
  }

  /// Gives the oldest and the newest place of the rows that are still there, or
  /// null without any. [oldest] was the last one before.
  (RowPlace, RowPlace)? _apply(
    List<MessageChange> changes,
    List<Message> after,
    _Row? oldest,
  ) {
    final inserted = <_Row>[], updated = <_Row>[];
    final removed = <String, _Row>{};
    final renamed = <(String, String)>[];
    final sent = <_Row>[];
    for (final change in changes) {
      switch (change) {
        case MessagesInserted(:final index, :final count):
          inserted.addAll(_insert(index, after.sublist(index, index + count)));
        case MessagesRemoved(:final index, :final count):
          for (final row in _rows.getRange(index, index + count)) {
            final id = row.message.id;
            removed[row.message.key] = row;
            // The same message can already stand in another place.
            if (_byId[id] == row) _byId.remove(id);
            _touchRoot(id);
            _takeOut(row);
          }
          _rows.removeRange(index, index + count);
        case MessageUpdated(:final index):
          final row = _rows[index];
          final before = row.message;
          row.message = after[index];
          updated.add(row);
          if (before.isUnsent && !row.message.isUnsent) sent.add(row);
          if (row.message.id == before.id) continue;
          _byId.remove(before.id);
          _byId[row.message.id] = row;
          renamed.add((before.id, row.message.id));
      }
    }
    // The lanes of messages that were here before, in this place or another.
    final before = {for (final row in updated) row: row.lane};
    for (final row in inserted) {
      final old = removed[row.message.key];
      if (old == null) continue;
      before[row] = old.lane;
      if (old.message.isUnsent && !row.message.isUnsent) sent.add(row);
      if (old.message.id != row.message.id) {
        renamed.add((old.message.id, row.message.id));
      }
    }
    for (final (before, id) in renamed) {
      _rename(before, id);
    }
    final added = [...inserted];
    for (final row in updated) {
      if (_laneOf(row.message) == row.lane) {
        if (row.lane != _main) _touched.add(row.lane!);
      } else {
        _takeOut(row);
        added.add(row);
      }
    }
    // Lanes of which a message is gone, or in another lane now.
    final left = {for (final row in removed.values) row.lane!};
    final lost = <_Lane>{};
    final arrived = <_Row>{};
    for (final row in added) {
      final lane = row.lane = _laneOf(row.message);
      _touchRoot(row.message.id);
      final old = before[row];
      if (old != lane) arrived.add(row);
      if (old != null && old != lane) lost.add(old);
      if (lane == _main) continue;
      lane
        ..add(row)
        ..until = null
        ..from = null;
      _grown.add(lane);
      _touched.add(lane);
    }
    for (final row in sent) {
      if (!_waited.contains(row.message.key)) row.lane!.wake();
    }
    final others = inserted.toSet();
    bool isOld(_Row row) => !others.contains(row);
    final stayed = _rows.length > inserted.length
        ? (_rows.lastWhere(isOld).place, _rows.firstWhere(isOld).place)
        : null;
    if (stayed == null) _forgetPlaces();
    _keepStarts();
    _wakeWith(arrived, before.keys.toSet(), others);
    // Without its oldest rows the chat was cut off after a gap, and nobody took
    // the messages back.
    final isCut = oldest != null && _byId[oldest.message.id] != oldest;
    for (final lane in left.union(lost)) {
      if (lane.rows.isNotEmpty) continue;
      if (isCut && !lost.contains(lane)) lane.hasUnloaded = true;
      if (!lane.hasUnloaded) lane.isAwake = false;
    }
    return stayed;
  }

  /// A lane whose newest message has [arrived] opens. That one can be old: then
  /// only if it stands after everything that stayed, as with a wrong clock.
  void _wakeWith(Set<_Row> arrived, Set<_Row> known, Set<_Row> inserted) {
    if (arrived.isEmpty) return;
    final stayed = _rows
        .where((r) => !inserted.contains(r) && !r.message.isUnsent)
        .firstOrNull
        ?.place;
    for (final lane in _grown) {
      final last = lane.newestSent;
      if (last == null ||
          !arrived.contains(last) ||
          _isBeforeFinish(lane, last)) {
        continue;
      }
      final isNewest =
          !known.contains(last) && stayed != null && stayed < last.place;
      if (isNewest || !_hasRested(last)) lane.wake();
    }
  }

  /// All rows are others now.
  void _forgetPlaces() {
    for (final lane in _lanes.values) {
      if (lane.until == null && lane.from == null) continue;
      lane.until = lane.from = null;
      _touched.add(lane);
    }
  }

  /// A line that begins at the next row keeps that one, also if another comes
  /// before it later.
  void _keepStarts() {
    for (final lane in _lanes.values) {
      final from = lane.from;
      if (from == null || _rows.first.place < from) continue;
      final next = _rows[_firstBefore(_rows, from) - 1].place;
      if (next == from) continue;
      lane.from = next;
      _touched.add(lane);
    }
  }

  /// Rows that were left in the main lane, only so that they do not change
  /// while one reads, go to their lane when the user changes what is shown.
  void _joinLater() {
    for (final lane in _lanes.values) {
      if (lane.until == null) continue;
      lane.until = lane.from = null;
      _touched.add(lane);
    }
  }

  /// Oldest first.
  List<_Row> _insert(int index, List<Message> messages) {
    final places = RowPlace.between(
      index == 0
          ? _highest
          : index < _rows.length
          ? _rows[index].place
          : null,
      index > 0 ? _rows[index - 1].place : null,
      messages.length,
    );
    if (index == 0 && places.isNotEmpty) _highest = places.last;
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
    if (lane == null || name == null) return;
    if (_lanes.containsKey(name)) {
      // Its messages go there one by one.
      _renamed[lane.id] = name;
      lane.isAwake = false;
      _touched.add(lane);
      return;
    }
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
    for (final id in held.difference(_held).union(_held.difference(held))) {
      _touched.add(_lane(id));
    }
    _held = held;
  }

  void _count(Map<String?, int> unread) {
    for (final root in {..._unread.keys, ...unread.keys}) {
      if (root == null || _unread[root] == unread[root]) continue;
      if (source.laneFrom(root) case final id?) _touched.add(_lane(id));
    }
    _unread = unread;
  }

  int _unreadIn(_Lane lane) => _unread[lane.rootId] ?? 0;

  /// Whether there are enough messages for a lane. Some may not be loaded: then
  /// the unread ones say it, or that it was one before.
  bool _isKnown(_Lane lane, int unread) =>
      lane.rows.length >= source.least ||
      !_byId.containsKey(lane.rootId) &&
          (lane.note != null || unread >= source.least) &&
          (lane.rows.isNotEmpty || unread > 0 || _held.contains(lane.id));

  /// As if it was seen for the first time.
  void _judge(_Lane lane) {
    final last = lane.newestSent;
    // Finished before one of its messages was here.
    if (last == null || lane.isFinished && lane.note?.finishedAfter == null) {
      return;
    }
    lane.isFinished = _isBeforeFinish(lane, last);
    if (!_hasRested(last)) lane.isAwake = true;
  }

  /// [oldest] is the one of the rows that were there before, or null if none
  /// is left. These do not change for a lane without a new message.
  void _settle(RowPlace? oldest) {
    final started = <_Lane>[];
    for (final lane in {..._touched, ..._paged}) {
      final hasNew = oldest == null || _grown.contains(lane);
      final unread = _unreadIn(lane);
      if (!lane.isLane && _derived < most && _isKnown(lane, unread)) {
        _derived++;
        started.add(lane..isLane = true);
        if (lane.rows.length < source.least) lane.hasUnloaded = true;
        _judge(lane);
        if (!hasNew) lane.until = oldest;
      } else if (_found.contains(lane) &&
          lane.isLane &&
          (lane.isFinished || !lane.isAwake)) {
        _judge(lane);
      }
      if (!lane.isLane) continue;
      if (unread > 0 && !lane.isFinished) lane.isAwake = true;
      final wasOpen = lane.isOpen;
      lane.isOpen =
          _isHeld(lane) ||
          lane.isAwake && !lane.isOver ||
          // Older messages take no tab away.
          wasOpen && !_touched.contains(lane);
      if (!lane.isOpen) {
        lane.from = null;
      } else if (!wasOpen && !hasNew) {
        lane.from = RowPlace.between(_highest, null, 1).single;
        if (_found.contains(lane)) lane.until ??= oldest;
      }
      _noteFinish(lane);
    }
    started.sort((a, b) {
      final first = a.rows.firstOrNull?.place,
          other = b.rows.firstOrNull?.place;
      final byPlace = first != null && other != null
          ? first.compareTo(other)
          : (first == null ? 1 : 0) - (other == null ? 1 : 0);
      return byPlace != 0 ? byPlace : a.id.key.compareTo(b.id.key);
    });
    for (final lane in started) {
      lane.age = _age++;
    }
  }

  bool _isBeforeFinish(_Lane lane, _Row row) =>
      row.message.id == lane.note?.finishedAfter ||
      _waited.contains(row.message.key);

  bool _isHeld(_Lane lane) =>
      _held.contains(lane.id) ||
      _unreadIn(lane) > 0 ||
      lane.rows.any((r) => r.message.isUnsent);

  /// What waited when the user finished it is sent later and belongs to what is
  /// over then.
  void _noteFinish(_Lane lane) {
    final last = lane.lastSentId =
        lane.newestSent?.message.id ?? lane.lastSentId;
    if (!lane.isFinished || last == null || last == lane.note?.finishedAfter) {
      return;
    }
    lane.note = LaneNote(
      lane.id,
      column: lane.note?.column,
      finishedAfter: last,
    );
    _noted.add(lane);
  }

  bool _hasRested(_Row last) {
    final rest = source.rest;
    return rest != null && !last.message.time.add(rest).isAfter(openedAt);
  }

  void _place(Iterable<_Lane> lanes, (RowPlace, RowPlace)? stayed) {
    _map.place({
      for (final lane in lanes)
        if (lane.isLane) lane: _stretchesOf(lane),
    }, stayed);
    for (final lane in lanes) {
      final column = lane.column;
      if (!lane.isOpen || column == null || column == _map.shared) continue;
      // Its messages stand in another one, and a draft can be thrown away.
      if (lane.from != null) continue;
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
    final _Lane(:until, :from) = lane;
    final rows = until == null
        ? lane.rows
        : lane.rows.sublist(0, lane.firstFrom(until));
    final root = _byId[lane.rootId]?.place;
    final isRunning = lane.isOpen && from == null;
    final last = [
      if (lane.isOpen && from != null)
        _Stretch(lane, from, null, isFork: false)
      else if (isRunning && rows.isEmpty)
        _Stretch(lane, root, null, isFork: root != null),
    ];
    if (rows.isEmpty) return last;
    final found = <_Stretch>[];
    var first = 0;
    for (var i = 1; i <= rows.length; i++) {
      final isLast = i == rows.length;
      if (!isLast && !_isApart(lane, rows[i - 1], rows[i])) continue;
      final start = rows[first].place;
      final before = first == 0 ? null : rows[first - 1].place;
      final isFork =
          root != null && root < start && (before == null || before < root);
      found.add(
        _Stretch(
          lane,
          isFork
              ? root
              : before == null && root == null
              ? null
              : start,
          isLast && isRunning ? null : rows[i - 1].place,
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
    return found..addAll(last);
  }

  /// Whether [lane] was over between two of its messages.
  bool _isApart(_Lane lane, _Row a, _Row b) {
    if (b.isApart case final isApart?) return isApart;
    if (a.message.id == lane.note?.finishedAfter &&
        !_waited.contains(b.message.key)) {
      return true;
    }
    final rest = source.rest;
    return rest != null && b.message.time.difference(a.message.time) >= rest;
  }

  LanesState _show(TimelineState state, LaneFilter wanted) {
    var filter = wanted;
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
      open: _tabs(state.unreadOf, isNeeded: _derived > 0 && !filter.isAll),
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

  /// With hidden lanes the tab of the main one [isNeeded], also alone.
  List<OpenLane> _tabs(Map<String?, int> unread, {required bool isNeeded}) {
    final open = [
      for (final lane in _lanes.values)
        if (lane.isLane && lane.isOpen) lane,
    ];
    if (open.isEmpty && !isNeeded) return const [];
    open.sort((a, b) {
      final byColumn = a.column!.compareTo(b.column!);
      return byColumn != 0 ? byColumn : a.age - b.age;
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
        lane: lane.id,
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

    /// One line for all lanes of the shared column. There can be thousands, so
    /// it makes nothing for each. A message starts, ends and forks at most one
    /// lane each, so nothing is lost.
    RowLane? join() {
      var above = false, below = false, isNode = false;
      var isStart = false, isEnd = false, isMerged = false;
      int? forkFrom;
      for (final stretch in _map._shared) {
        final _Stretch(:lane, :start, :end) = stretch;
        if (!lane.isShown) continue;
        if (start == null
            ? older != null || _hasOlder
            : older != null && start <= older) {
          if (end != null && end < row.place) continue;
          above = true;
        } else if (start != null && row.place < start) {
          continue;
        } else if (stretch.isFork && start == row.place && standing.isShown) {
          forkFrom = _map.columnAt(standing, row.place);
        } else {
          isStart = true;
        }
        if (end == null || newer != null && newer <= end) {
          below = true;
        } else if (stretch.isOver) {
          isEnd = true;
          isMerged = isMerged || _main.isShown;
        }
        isNode = isNode || lane == own;
      }
      if (!(above || below || isNode || isStart || forkFrom != null)) {
        return null;
      }
      return RowLane(
        lane: null,
        column: _map.shared,
        above: above,
        below: below,
        isNode: isNode,
        isStart: isStart,
        isEnd: isEnd,
        forkFrom: forkFrom,
        mergeInto: isMerged ? 0 : null,
      );
    }

    return RowGraph([
      for (final stretch in _map.at(row.place))
        if (stretch.lane.isShown) draw(stretch),
      ?join(),
    ], own: own.id);
  }

  static int? _indexOf(List<_Row> rows, RowPlace place) {
    final index = _firstBefore(rows, place) - 1;
    return index >= 0 && rows[index].place == place ? index : null;
  }

  /// The index of the newest row before [place].
  static int _firstBefore(List<_Row> rows, RowPlace place) {
    var low = 0, high = rows.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (place <= rows[middle].place) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}

extension on Message {
  bool get isUnsent => (delivery ?? Delivery.sent) != Delivery.sent;
}
