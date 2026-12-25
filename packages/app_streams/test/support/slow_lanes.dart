// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';

/// The rules of the lanes once more, slow and plain, to compare with. It knows
/// no places, no stretches and no searches: each step asks for every lane and
/// every border between two rows whether the line crosses it, and writes down
/// for each row which lanes touch it.
final class SlowLanes {
  SlowLanes({
    required this.source,
    required this.maxColumns,
    required this.openedAt,
    Iterable<LaneNote> notes = const [],
  }) {
    for (final note in notes) {
      final lane = _of(note.lane)..note = note;
      final column = note.column;
      final isUsable = column != null && column > 0 && column < maxColumns;
      lane.column = isUsable ? column : null;
    }
  }

  final LaneSource source;
  final int maxColumns;
  final DateTime openedAt;

  final _lanes = <LaneId, _Memory>{};
  final _names = <LaneId, LaneId>{};

  /// Oldest first.
  List<Message> rows = const [];
  bool hasOlder = true;
  Set<LaneId> _held = const {};
  Map<String?, int> _unread = const {};
  LaneFilter filter = const LaneFilter.all();
  final _finished = <LaneId>{};
  final _toStore = <LaneId>{};

  LaneId _name(LaneId lane) => _names[lane] ?? lane;
  _Memory _of(LaneId lane) => _lanes.putIfAbsent(_name(lane), _Memory.new);

  LaneId laneOf(Message message) => _name(source.laneOf(message));

  int? _root(LaneId lane) {
    final index = rows.indexWhere((m) => m.id == source.rootOf(lane));
    return index < 0 ? null : index;
  }

  /// The rows with messages of [lane], also of one that is none. Looked up once
  /// for each list of rows, only to save time.
  List<int> _all(LaneId lane) {
    if (_found.isEmpty) {
      for (final (i, m) in rows.indexed) {
        (_found[laneOf(m)] ??= []).add(i);
      }
    }
    return _found[lane] ?? const [];
  }

  final _found = <LaneId, List<int>>{};

  /// Only those that stand in it.
  List<int> _own(LaneId lane) {
    final only = _of(lane).only;
    return [
      for (final i in _all(lane))
        if (only == null || only.contains(rows[i].key)) i,
    ];
  }

  bool finish(LaneId id) {
    final lane = _name(id);
    if (!(_lanes[lane]?.isOpen ?? false)) return false;
    final sent = _all(lane).where((i) => !_isUnsent(rows[i]));
    if (sent.isEmpty) return false;
    _of(lane).note = LaneNote(
      lane,
      column: _of(lane).note?.column,
      finishedAfter: rows[sent.last].id,
    );
    _finished.add(lane);
    _toStore.add(lane);
    return true;
  }

  static bool _isUnsent(Message m) =>
      m.delivery == Delivery.sending || m.delivery == Delivery.failed;

  /// What [next] gives, as text, so that a difference can be read.
  List<String> next(
    TimelineState state,
    LaneFilter wanted, {
    Set<LaneId> held = const {},
  }) {
    final before = rows;
    final keys = {for (final m in before) m.key};
    final after = state.messages.reversed.toList();
    final oldest = after.indexWhere((m) => keys.contains(m.key));
    final page = oldest > 0 ? after.sublist(0, oldest) : const <Message>[];

    if (page.isNotEmpty) {
      for (final MapEntry(key: lane, value: memory) in _lanes.entries) {
        if (!memory.isLane) continue;
        final own = _own(lane);
        if (own.isEmpty) continue;
        memory.apart[rows[own.first].key] = !_crosses(lane, -1);
      }
      rows = [...page, ...before];
      _found.clear();
      final keysInPage = {for (final m in page) m.key};
      for (final memory in _lanes.values) {
        memory.only?.addAll(keysInPage);
      }
      for (final lane in {...page.map(laneOf), ..._lanes.keys}) {
        if (lane.isMain || _of(lane).isLane) continue;
        final isInPage =
            page.any((m) => laneOf(m) == lane) ||
            page.any((m) => m.id == source.rootOf(lane));
        if (isInPage && _isKnown(lane, 0)) {
          _of(lane)
            ..isLane = true
            ..only = {...keysInPage};
        }
      }
      _arrange();
    }

    // Everything but the page.
    final old = {for (final m in before) m.key: (m, laneOf(m))};
    final roots = {for (final lane in _lanes.keys) lane: _root(lane) != null};
    for (final m in after) {
      final was = old[m.key]?.$1.id;
      if (was == null || was == m.id) continue;
      final from = _name(source.laneFrom(was)!), to = source.laneFrom(m.id)!;
      final memory = _lanes.remove(from);
      if (memory == null) continue;
      _names
        ..updateAll((_, name) => name == from ? to : name)
        ..[from] = to;
      _lanes[to] = memory;
      roots[to] = true;
      if (_finished.remove(from)) _finished.add(to);
      if (_toStore.remove(from)) _toStore.add(to);
      if (memory.note case final note?) {
        memory.note = LaneNote(
          to,
          column: note.column,
          finishedAfter: note.finishedAfter,
        );
        _toStore.add(to);
      }
    }
    rows = after;
    _found.clear();
    hasOlder = state.hasOlder;
    final inPage = {for (final m in page) m.key};
    final gone = {...old.keys}..removeAll(after.map((m) => m.key));
    final touched = <LaneId>{..._finished};
    _finished.clear();
    for (final key in gone) {
      touched.add(_name(old[key]!.$2));
    }
    for (final m in after) {
      if (inPage.contains(m.key)) continue;
      final lane = laneOf(m), was = old[m.key];
      if (was != null && _name(was.$2) == lane) {
        if (was.$1 != m) touched.add(lane);
        continue;
      }
      if (was != null) {
        touched.add(_name(was.$2));
        if (!was.$2.isMain) _of(was.$2).apart.remove(m.key);
      }
      touched.add(lane);
      if (lane.isMain) continue;
      _of(lane).only = null;
      if (before.isNotEmpty && rows[_all(lane).last].key == m.key) {
        _of(lane).isAwake = true;
      }
    }
    final now = {for (final lane in held) _name(lane)};
    final heldBefore = {for (final lane in _held) _name(lane)};
    for (final lane in now.difference(heldBefore)) {
      _of(lane).only = null;
      touched.add(lane);
    }
    touched.addAll(heldBefore.difference(now));
    _held = now;
    final isOnlyPage =
        page.isNotEmpty &&
        before.length + page.length == after.length &&
        before.every((m) => after.contains(m));
    if (!isOnlyPage) {
      for (final root in {..._unread.keys, ...state.unreadOf.keys}) {
        if (root != null && _unread[root] != state.unreadOf[root]) {
          touched.add(_name(source.laneFrom(root)!));
        }
      }
    }
    _unread = state.unreadOf;
    for (final MapEntry(key: lane, value: wasThere) in roots.entries) {
      if (_lanes.containsKey(lane) && (_root(lane) != null) != wasThere) {
        touched.add(lane);
      }
    }
    for (final lane in touched) {
      if (!lane.isMain) _decide(lane);
    }
    _arrange();

    filter = wanted.renamed(_name);
    if (!filter.shows(main) &&
        !_lanes.keys.any((l) => _lanes[l]!.isLane && filter.shows(l))) {
      filter = const LaneFilter.all();
    }
    return _describe(state.unreadOf);
  }

  static const main = LaneId.main();

  bool _isKnown(LaneId lane, int unread) {
    final own = _all(lane).length;
    if (own >= source.least) return true;
    if (_root(lane) != null) return false;
    final wasOne = _of(lane).note?.column != null;
    return (wasOne || unread >= source.least) &&
        (own > 0 || unread > 0 || _held.contains(lane));
  }

  void _decide(LaneId lane) {
    final memory = _of(lane);
    final unread = _unread[source.rootOf(lane)] ?? 0;
    final wasLane = memory.isLane;
    if (!wasLane && _isKnown(lane, unread)) memory.isLane = true;
    if (!memory.isLane) return;
    final own = [for (final i in _all(lane)) rows[i]];
    if (!wasLane && own.isNotEmpty && !_rested(own.last)) memory.isAwake = true;
    if (memory.only != null) return;
    if (_held.contains(lane) || unread > 0 || own.any(_isUnsent)) {
      memory.isAwake = true;
      memory.isOpen = true;
    } else {
      final isFinished =
          own.isNotEmpty && own.last.id == memory.note?.finishedAfter;
      final isDeleted =
          own.isNotEmpty && own.every((m) => m.content is RedactedContent);
      memory.isOpen = memory.isAwake && !isFinished && !isDeleted;
    }
  }

  bool _rested(Message m) => openedAt.difference(m.time) >= source.rest!;

  bool _isApart(LaneId lane, int a, int b) =>
      _of(lane).apart[rows[b].key] ??
      (rows[a].id == _of(lane).note?.finishedAfter ||
          rows[b].time.difference(rows[a].time) >= source.rest!);

  /// Whether the line of [lane] runs from row [i] to the next newer one. Below
  /// zero: whether its start is not loaded.
  bool _crosses(LaneId lane, int i) {
    if (lane.isMain) return true;
    final own = _own(lane);
    final a = own.where((o) => o <= i).lastOrNull;
    final b = own.where((o) => o > i).firstOrNull;
    final root = _root(lane);
    if (a != null && b != null) {
      if (!_isApart(lane, a, b)) return true;
      return root != null && a < root && root <= i;
    }
    if (a != null) return _of(lane).isOpen;
    if (b != null) return root == null || root <= i;
    return _of(lane).isOpen && (root == null || root <= i);
  }

  /// The rows of each stretch of [lane].
  List<Set<int>> _touching(LaneId lane) {
    final own = _own(lane);
    final found = <Set<int>>[];
    var isRunning = false;
    for (var i = 0; i < rows.length; i++) {
      final above = _crosses(lane, i - 1), below = _crosses(lane, i);
      if (above && isRunning) {
        found.last.add(i);
      } else if (above || below || own.contains(i)) {
        found.add({i});
      }
      isRunning = below;
    }
    return found;
  }

  /// Gives every stretch its column.
  void _arrange() {
    final open = <_Picture>[];
    final busy = [for (var c = 0; c < maxColumns; c++) <int>{}];
    for (final MapEntry(key: lane, value: memory) in _lanes.entries) {
      if (!memory.isLane) continue;
      final before = memory.pictures;
      memory.pictures = [];
      final stretches = _touching(lane);
      for (final (n, touched) in stretches.indexed) {
        final isOpen = n == stretches.length - 1 && memory.isOpen;
        final keys = [for (final i in touched) rows[i].key];
        final picture = _Picture(
          lane,
          touched,
          keys.toSet(),
          first: touched.first == 0 && _crosses(lane, -1) ? null : keys.first,
          last: isOpen ? null : keys.last,
        );
        memory.pictures.add(picture);
        for (final old in before) {
          if (old.keys.intersection(picture.keys).isEmpty) continue;
          picture
            ..before = old.column
            ..isSame = old.first == picture.first && old.last == picture.last;
        }
        open.add(picture);
      }
    }
    int first(bool a, bool b) => a == b ? 0 : (a ? -1 : 1);
    int from(_Picture p) => p.first == null ? -1 : p.rows.first;
    open.sort((a, b) {
      for (final order in [
        first(a.isSame, b.isSame),
        first(a.before != null, b.before != null),
        first(a.last == null, b.last == null),
        first(_of(a.lane).column != null, _of(b.lane).column != null),
        from(a) - from(b),
      ]) {
        if (order != 0) return order;
      }
      return a.lane.key.compareTo(b.lane.key);
    });
    for (final picture in open) {
      final memory = _of(picture.lane);
      final wanted = picture.before ?? memory.column;
      bool isFree(int c) => busy[c].intersection(picture.rows).isEmpty;
      picture.column = wanted == maxColumns
          ? maxColumns
          : [
                  ?wanted,
                  for (var c = 1; c < maxColumns; c++) c,
                ].where(isFree).firstOrNull ??
                maxColumns;
      if (picture.column == maxColumns) continue;
      busy[picture.column].addAll(picture.rows);
      if (!picture.isSame) memory.column ??= picture.column;
    }
    for (final MapEntry(key: lane, value: memory) in _lanes.entries) {
      final last = memory.pictures.lastOrNull;
      if (last == null) continue;
      memory.column = last.column == maxColumns && !memory.isOpen
          ? null
          : last.column;
      if (!memory.isOpen || last.column == maxColumns) continue;
      if (memory.note?.column == last.column) continue;
      memory.note = LaneNote(
        lane,
        column: last.column,
        finishedAfter: memory.note?.finishedAfter,
      );
      _toStore.add(lane);
    }
  }

  List<String> _describe(Map<String?, int> unread) {
    final lanes = [
      for (final MapEntry(:key, :value) in _lanes.entries)
        if (value.isLane) key,
    ];
    LaneId standing(int i) {
      final lane = laneOf(rows[i]);
      return !lane.isMain && _of(lane).isLane && _own(lane).contains(i)
          ? lane
          : main;
    }

    bool forksAt(LaneId lane, int i) =>
        _root(lane) == i && _crosses(lane, i) && !_crosses(lane, i - 1);
    final shown = <int, LaneId>{};
    for (var i = 0; i < rows.length; i++) {
      final own = standing(i);
      if (filter.shows(own)) {
        shown[i] = own;
        continue;
      }
      for (final lane in lanes) {
        if (!filter.shows(main) && filter.shows(lane) && forksAt(lane, i)) {
          shown[i] = lane;
        }
      }
    }
    final lines = <String>[
      'shown ${[for (final i in shown.keys) rows[i].id]}',
    ];
    if (lanes.isNotEmpty) {
      final order = shown.keys.toList();
      for (final (n, i) in order.indexed) {
        final older = n == 0 ? null : order[n - 1];
        final newer = n + 1 == order.length ? null : order[n + 1];
        final drawn = <RowLane>[];
        for (final lane in [main, ...lanes]) {
          if (!filter.shows(lane)) continue;
          final pictures = lane.isMain ? <_Picture>[] : _of(lane).pictures;
          if (!lane.isMain && !pictures.any((p) => p.rows.contains(i))) {
            continue;
          }
          final above = older == null
              ? hasOlder &&
                    [for (var j = -1; j < i; j++) _crosses(lane, j)]
                        .every((c) => c)
              : [for (var j = older; j < i; j++) _crosses(lane, j)]
                    .every((c) => c);
          final below = newer == null
              ? [for (var j = i; j < rows.length; j++) _crosses(lane, j)]
                    .every((c) => c)
              : [for (var j = i; j < newer; j++) _crosses(lane, j)]
                    .every((c) => c);
          final own = standing(i);
          final fork = !lane.isMain && forksAt(lane, i) && filter.shows(own);
          final forkFrom = !fork
              ? null
              : own.isMain
              ? 0
              : _of(own).pictures.firstWhere((p) => p.rows.contains(i)).column;
          final isOver =
              !below &&
              !lane.isMain &&
              (_own(lane).last != i ||
                  _of(lane).only == null ||
                  rows[i].id == _of(lane).note?.finishedAfter ||
                  _rested(rows[i]));
          final at = lane.isMain
              ? 0
              : pictures.firstWhere((p) => p.rows.contains(i)).column;
          drawn.add(
            RowLane(
              lane: at == maxColumns ? null : lane,
              column: at,
              above: above,
              below: below,
              isNode: shown[i] == lane,
              isStart: !above && !fork,
              isEnd: isOver,
              forkFrom: forkFrom,
              mergeInto: isOver && filter.shows(main) ? 0 : null,
            ),
          );
        }
        final own = [
          for (final l in drawn)
            if (l.column < maxColumns) l,
        ]..sort((a, b) => a.column - b.column);
        final shared = [
          for (final l in drawn)
            if (l.column == maxColumns) l,
        ];
        if (shared.isNotEmpty) {
          own.add(
            RowLane(
              lane: null,
              column: maxColumns,
              above: shared.any((l) => l.above),
              below: shared.any((l) => l.below),
              isNode: shared.any((l) => l.isNode),
              isStart: shared.any((l) => l.isStart),
              isEnd: shared.any((l) => l.isEnd),
              forkFrom: shared.map((l) => l.forkFrom).nonNulls.firstOrNull,
              mergeInto: shared.map((l) => l.mergeInto).nonNulls.firstOrNull,
            ),
          );
        }
        lines.add('${rows[i].id} ${RowGraph(own, own: shown[i]!)}');
      }
      final used = {
        for (final lane in [main, ...lanes])
          if (filter.shows(lane)) ...[
            if (lane.isMain)
              0
            else
              for (final p in _of(lane).pictures) p.column,
          ],
      }.toList()..sort();
      lines.add('columns $used');
      final open = [
        for (final lane in lanes)
          if (_of(lane).isOpen) lane,
      ];
      if (open.isNotEmpty) {
        var rest = unread.values.fold(0, (a, b) => a + b);
        final tabs = <String>[];
        for (final lane in open) {
          final count = unread[source.rootOf(lane)] ?? 0;
          rest -= count;
          tabs.add(
            'tab ${_of(lane).pictures.last.column} $lane $count '
            '${filter.shows(lane)}',
          );
        }
        lines.addAll([
          'tab 0 $main $rest ${filter.shows(main)}',
          ...tabs..sort(),
        ]);
      }
    }
    final stored = [
      for (final lane in _toStore)
        if (rows
            .where((m) => m.id == source.rootOf(lane))
            .every((m) => !_isUnsent(m)))
          lane,
    ];
    _toStore.removeAll(stored);
    lines.addAll([for (final lane in stored) '${_of(lane).note}']..sort());
    return lines;
  }
}

final class _Memory {
  bool isLane = false;
  bool isOpen = false;

  /// Whether there was a reason to keep it open once.
  bool isAwake = false;
  LaneNote? note;
  int? column;

  /// The keys of its messages that stand in it, if it became a lane with older
  /// messages when later rows were there already.
  Set<String>? only;

  /// By the key of the later message.
  final apart = <String, bool>{};
  List<_Picture> pictures = [];
}

/// One stretch of a lane.
final class _Picture {
  _Picture(this.lane, this.rows, this.keys, {this.first, this.last});

  final LaneId lane;

  /// In order.
  final Set<int> rows;
  final Set<String> keys;

  /// Null if it runs on above the oldest row, or to its tab.
  final String? first, last;
  bool isSame = false;
  int? before;
  int column = 0;
}
