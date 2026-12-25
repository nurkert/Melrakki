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
  LaneFilter? _wanted;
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
    _of(lane).isFinished = true;
    for (final i in _all(lane)) {
      if (_isUnsent(rows[i])) _waited.add(rows[i].key);
    }
    _finished.add(lane);
    return true;
  }

  Message? _lastSent(LaneId lane) =>
      _all(lane).map((i) => rows[i]).where((m) => !_isUnsent(m)).lastOrNull;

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
    final hasStayed = oldest >= 0;
    // Lanes of which nothing sent was here before the page.
    final found = {
      for (final lane in page.map(laneOf))
        if (!lane.isMain && _lastSent(lane) == null) lane,
    };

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
    final paged = <LaneId>{
      for (final m in page) ...[
        laneOf(m),
        for (final lane in _lanes.keys)
          if (source.rootOf(lane) == m.id) lane,
      ],
    };
    final touched = <LaneId>{..._finished};
    _finished.clear();
    for (final key in gone) {
      final lane = _name(old[key]!.$2);
      touched.add(lane);
      if (!lane.isMain) _of(lane).apart.remove(key);
    }

    // What is newer than all that stayed stands beyond the lines that wait
    // for the next row.
    final stayed = after.lastIndexWhere((m) => old.containsKey(m.key));
    final top = {
      if (hasStayed)
        for (final m in after.skip(stayed + 1)) m.key,
    };
    for (final MapEntry(key: lane, value: memory) in _lanes.entries) {
      memory.beyond
        ?..removeAll(gone)
        ..addAll(top);
      if (hasStayed || memory.only == null && memory.beyond == null) continue;
      memory.only = memory.beyond = null;
      touched.add(lane);
    }

    final grown = <LaneId>{};
    final woken = <LaneId>{};
    final lost = <LaneId>{};
    for (final m in after) {
      if (inPage.contains(m.key)) continue;
      final lane = laneOf(m), was = old[m.key];
      final wasIn = was == null ? null : _name(was.$2);
      if (wasIn == lane) {
        if (was!.$1 != m) touched.add(lane);
      } else {
        if (wasIn != null) {
          touched.add(wasIn);
          lost.add(wasIn);
          if (!wasIn.isMain) _of(wasIn).apart.remove(m.key);
        }
        touched.add(lane);
        grown.add(lane);
        if (!lane.isMain) _of(lane).only = _of(lane).beyond = null;
      }
      if (lane.isMain) continue;
      final memory = _of(lane);
      if (was != null && _isUnsent(was.$1) && !_isUnsent(m)) {
        if (!_waited.contains(m.key)) woken.add(lane);
      }
      if (wasIn == lane || _lastSent(lane)?.key != m.key) continue;
      if (m.id == memory.note?.finishedAfter || _waited.contains(m.key)) {
        continue;
      }
      final isNewest =
          was == null &&
          after.any((o) => old.containsKey(o.key) && !_isUnsent(o)) &&
          !after
              .skip(after.indexOf(m))
              .any((o) => old.containsKey(o.key) && !_isUnsent(o));
      if (isNewest || !_rested(m)) woken.add(lane);
    }
    for (final lane in woken) {
      _of(lane)
        ..isAwake = true
        ..isFinished = false;
    }
    final isCut = before.isNotEmpty && gone.contains(before.first.key);
    for (final MapEntry(key: lane, value: memory) in _lanes.entries) {
      final hadRows = old.values.any((o) => _name(o.$2) == lane);
      if (!hadRows || _all(lane).isNotEmpty) continue;
      if (isCut && !lost.contains(lane)) memory.hasMore = true;
      if (!memory.hasMore) memory.isAwake = false;
    }

    final now = {for (final lane in held) _name(lane)};
    final heldBefore = {for (final lane in _held) _name(lane)};
    touched
      ..addAll(now.difference(heldBefore))
      ..addAll(heldBefore.difference(now));
    _held = now;
    for (final root in {..._unread.keys, ...state.unreadOf.keys}) {
      if (root != null && _unread[root] != state.unreadOf[root]) {
        touched.add(_name(source.laneFrom(root)!));
      }
    }
    _unread = state.unreadOf;
    for (final MapEntry(key: lane, value: wasThere) in roots.entries) {
      if (_lanes.containsKey(lane) && (_root(lane) != null) != wasThere) {
        touched.add(lane);
      }
    }
    final wish = wanted.renamed(_name);
    if (_wanted != null && _wanted != wish) {
      for (final MapEntry(key: lane, value: memory) in _lanes.entries) {
        if (memory.only == null) continue;
        memory.only = memory.beyond = null;
        touched.add(lane);
      }
    }
    _wanted = wish;
    final started = <LaneId>[];
    for (final lane in {...touched, ...paged}) {
      if (lane.isMain) continue;
      final wasLane = _of(lane).isLane, wasOpen = _of(lane).isOpen;
      _decide(lane, isFound: found.contains(lane));
      final memory = _of(lane);
      if (!memory.isLane) continue;
      if (wasOpen && !touched.contains(lane)) memory.isOpen = true;
      if (!wasLane) started.add(lane);
      if (!memory.isOpen) memory.beyond = null;
      if (hasStayed && !grown.contains(lane)) {
        if (!wasLane || found.contains(lane) && memory.isOpen && !wasOpen) {
          memory.only ??= {...inPage};
        }
        if (memory.isOpen && !wasOpen) memory.beyond = {};
      }
    }
    int start(LaneId lane) => _all(lane).firstOrNull ?? rows.length;
    started.sort((a, b) {
      final byRow = start(a) - start(b);
      return byRow != 0 ? byRow : a.key.compareTo(b.key);
    });
    for (final lane in started) {
      _of(lane).age = _ages++;
    }
    _arrange();

    filter = wish;
    if (!filter.shows(main) &&
        !_lanes.keys.any((l) => _lanes[l]!.isLane && filter.shows(l))) {
      filter = const LaneFilter.all();
    }
    return _describe(state.unreadOf);
  }

  var _ages = 0;

  /// The keys of messages that waited to be sent when their lane was finished.
  final _waited = <String>{};

  static const main = LaneId.main();

  bool _isKnown(LaneId lane, int unread) {
    final own = _all(lane).length;
    if (own >= source.least) return true;
    if (_root(lane) != null) return false;
    final wasOne = _of(lane).note != null;
    return (wasOne || unread >= source.least) &&
        (own > 0 || unread > 0 || _held.contains(lane));
  }

  void _decide(LaneId lane, {required bool isFound}) {
    final memory = _of(lane);
    final unread = _unread[source.rootOf(lane)] ?? 0;
    final wasLane = memory.isLane;
    if (!wasLane && _isKnown(lane, unread)) {
      memory.isLane = true;
      if (_all(lane).length < source.least) memory.hasMore = true;
    }
    if (!memory.isLane) return;
    final last = _lastSent(lane);
    final noted = memory.note?.finishedAfter;
    if (last != null &&
        (!wasLane || isFound && (!memory.isAwake || memory.isFinished)) &&
        !(memory.isFinished && noted == null)) {
      memory.isFinished = last.id == noted || _waited.contains(last.key);
      if (!_rested(last)) memory.isAwake = true;
    }
    if (unread > 0 && !memory.isFinished) memory.isAwake = true;
    final own = [for (final i in _all(lane)) rows[i]];
    final isDeleted =
        own.isNotEmpty && own.every((m) => m.content is RedactedContent);
    final isHeld = _held.contains(lane) || unread > 0 || own.any(_isUnsent);
    memory
      ..isOpen = isHeld || memory.isAwake && !memory.isFinished && !isDeleted
      ..lastSent = last?.id ?? memory.lastSent;
    final end = memory.lastSent;
    if (!memory.isFinished || end == null || end == noted) return;
    memory.note = LaneNote(
      lane,
      column: memory.note?.column,
      finishedAfter: end,
    );
    _toStore.add(lane);
  }

  bool _rested(Message m) => openedAt.difference(m.time) >= source.rest!;

  bool _isApart(LaneId lane, int a, int b) =>
      _of(lane).apart[rows[b].key] ??
      (rows[a].id == _of(lane).note?.finishedAfter &&
              !_waited.contains(rows[b].key) ||
          rows[b].time.difference(rows[a].time) >= source.rest!);

  /// Whether the line of [lane] runs from row [i] to the next newer one. Below
  /// zero: whether its start is not loaded.
  bool _crosses(LaneId lane, int i) {
    if (lane.isMain) return true;
    final isWaiting = _of(lane).beyond != null;
    if (isWaiting && i >= _firstBeyond(lane)) return true;
    final isRunning = _of(lane).isOpen && !isWaiting;
    final own = _own(lane);
    final a = own.where((o) => o <= i).lastOrNull;
    final b = own.where((o) => o > i).firstOrNull;
    final root = _root(lane);
    if (a != null && b != null) {
      if (!_isApart(lane, a, b)) return true;
      return root != null && a < root && root <= i;
    }
    if (a != null) return isRunning;
    if (b != null) return root == null || root <= i;
    return isRunning && (root == null || root <= i);
  }

  /// The first row that came after [lane] opened without a new message of its
  /// own. If there is none, the end of the chat.
  int _firstBeyond(LaneId lane) {
    final row = rows.indexWhere((m) => _of(lane).beyond!.contains(m.key));
    return row < 0 ? rows.length : row;
  }

  /// The rows of each stretch of [lane]. The end of the chat, where the tabs
  /// are, counts as one more row.
  List<Set<int>> _touching(LaneId lane) {
    final own = _own(lane);
    final found = <Set<int>>[];
    var isRunning = false;
    final isWaiting = _of(lane).beyond != null;
    for (var i = 0; i <= rows.length; i++) {
      final isTab = i == rows.length;
      final above = _crosses(lane, i - 1), below = !isTab && _crosses(lane, i);
      if (above && isRunning) {
        found.last.add(i);
      } else if (above ||
          below ||
          own.contains(i) ||
          isTab && isWaiting && _firstBeyond(lane) == i) {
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
        final keys = [
          for (final i in touched) i == rows.length ? 'tab' : rows[i].key,
        ];
        final picture = _Picture(
          lane,
          touched,
          keys.toSet(),
          first: isOpen && memory.beyond != null
              ? 'later'
              : touched.first == 0 && _crosses(lane, -1)
              ? null
              : keys.first,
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
      if (memory.beyond != null) continue;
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
        _root(lane) == i &&
        _crosses(lane, i) &&
        !_crosses(lane, i - 1) &&
        !(_of(lane).beyond != null && _firstBeyond(lane) == i);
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
      open.sort((a, b) {
        final byColumn =
            _of(a).pictures.last.column - _of(b).pictures.last.column;
        return byColumn != 0 ? byColumn : _of(a).age - _of(b).age;
      });
      if (open.isNotEmpty || !filter.isAll) {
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
        lines.addAll(['tab 0 $main $rest ${filter.shows(main)}', ...tabs]);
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

  /// Whether there was a reason to keep it open once, and whether the user
  /// finished it since.
  bool isAwake = false;
  bool isFinished = false;

  /// Whether some of its messages were never here, or are gone after a gap.
  bool hasMore = false;
  int age = 0;

  String? lastSent;

  /// Only while it is open without a new message of its own: the keys of the
  /// rows at the end that came since. Its line is only in them.
  Set<String>? beyond;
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
