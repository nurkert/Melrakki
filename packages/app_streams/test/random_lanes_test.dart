// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:test/test.dart';

import 'support/history.dart';
import 'support/messages.dart';
import 'support/slow_lanes.dart';

const seeds = 5000;
const source = ThreadSource(chatId);

final _happened = <String, int>{};
void _note(String what) =>
    _happened.update(what, (n) => n + 1, ifAbsent: () => 1);

/// Splits the seeds, so that a failure or a slow computer shows early.
void forSeeds(String name, void Function(int seed) body) {
  const parts = 5;
  for (var part = 0; part < parts; part++) {
    final from = part * seeds ~/ parts, to = (part + 1) * seeds ~/ parts;
    test('$name, seeds $from to ${to - 1}', () {
      for (var seed = from; seed < to; seed++) {
        body(seed);
      }
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}

/// The same lines as [SlowLanes.next] gives.
List<String> describe(LanesState state) => [
  'shown ${[for (final m in state.shown.reversed) m.id]}',
  if (state.columns.isNotEmpty) ...[
    for (final m in state.shown.reversed) '${m.id} ${state.graphOf(m.id)}',
    'columns ${state.columns}',
    ...[
      for (final t in state.open)
        'tab ${t.column} ${t.lane} ${t.unread} ${t.isShown}',
    ]..sort(),
  ],
  ...[for (final note in state.changedNotes) '$note']..sort(),
];

/// The lanes of every row and where each starts, ends, forks and merges, but
/// not in which column.
Map<String, Set<String>> shapes(LanesState state) => {
  for (final m in state.shown)
    m.id: {
      for (final l in state.graphOf(m.id)?.lanes ?? const <RowLane>[])
        if (l.lane != mainLane)
          '${l.lane} ${l.above} ${l.below} ${l.isNode} ${l.isStart} '
              '${l.isEnd} ${l.forkFrom != null} ${l.mergeInto != null}',
    },
};

/// Every line that leaves a row at the bottom enters the next one at the top,
/// no column holds two lanes, and each row has one node, in its own lane.
void expectWhole(LanesState state, String reason) {
  // A lane can be shown alone before any of its messages is loaded.
  if (state.columns.isEmpty || state.shown.isEmpty) return;
  Set<(int, LaneId?)>? leaving;
  for (final m in state.shown.reversed) {
    final row = state.graphOf(m.id)!;
    final where = '$reason, ${m.id}: $row';
    final entering = {
      for (final l in row.lanes)
        if (l.above) (l.column, l.lane),
    };
    if (leaving != null) expect(entering, leaving, reason: where);
    leaving = {
      for (final l in row.lanes)
        if (l.below) (l.column, l.lane),
    };
    final columns = [for (final l in row.lanes) l.column];
    expect(columns, columns.toSet().toList()..sort(), reason: where);
    expect(state.columns, containsAll(columns), reason: where);
    final node = row.lanes.singleWhere((l) => l.isNode);
    expect(node.lane, anyOf(row.own, isNull), reason: where);
    for (final l in row.lanes) {
      // In the shared column one lane can start beside another.
      if (l.lane != null) {
        expect(l.above, !l.isStart && l.forkFrom == null, reason: where);
        expect(l.isEnd && l.below, isFalse, reason: where);
      }
      expect(l.mergeInto == null || l.isEnd, isTrue, reason: where);
    }
  }
  // What reaches the end are the open lanes, each with its tab.
  expect(
    {for (final (column, _) in leaving ?? const <(int, LaneId?)>{}) column},
    {
      if (state.filter.shows(mainLane)) 0,
      for (final t in state.open)
        if (t.isShown) t.column,
    },
    reason: reason,
  );
}

Lanes lanesOf(
  History history, {
  int maxColumns = 4,
  Iterable<LaneNote> notes = const [],
}) => Lanes(
  source: source,
  maxColumns: maxColumns,
  openedAt: history.openedAt,
  notes: notes,
);

void main() {
  forSeeds('every step gives what the slow rules give', (seed) {
    final history = History(seed);
    final random = Random(seed);
    final notes = [
      for (var i = random.nextInt(4); i > 0; i--)
        LaneNote(
          threadOf('m${random.nextInt(30)}'),
          column: random.nextInt(6) - 1,
          finishedAfter: random.nextBool() ? 'm${random.nextInt(60)}' : null,
        ),
    ];
    final maxColumns = 1 + random.nextInt(4);
    final lanes = lanesOf(history, maxColumns: maxColumns, notes: notes);
    final slow = SlowLanes(
      source: source,
      maxColumns: maxColumns,
      openedAt: history.openedAt,
      notes: notes,
    );
    for (var i = 0; i < 10; i++) {
      final reason = 'seed $seed, step $i ${history.happened}';
      final TimelineState state = history.state;
      final held = {...history.held};
      final slowly = slow.next(state, history.filter, held: held);
      final fast = lanes.next(state, history.filter, held: held);
      final found = describe(fast);
      final wrong = [
        for (var i = 0; i < max(found.length, slowly.length); i++)
          if (found.elementAtOrNull(i) != slowly.elementAtOrNull(i))
            'fast ${found.elementAtOrNull(i)}\n'
                'slow ${slowly.elementAtOrNull(i)}',
      ];
      expect(wrong, isEmpty, reason: reason);
      history.happened.forEach(_note);
      if (fast.open.length > 3) _note('three threads open');
      if (fast.columns.contains(maxColumns)) _note('shared column');
      if (!fast.filter.isAll) _note('filtered');
      if (random.nextInt(6) == 0 && fast.open.isNotEmpty) {
        final lane = fast.open[random.nextInt(fast.open.length)].lane;
        final isFinished = lanes.finish(lane);
        expect(isFinished, slow.finish(lane), reason: reason);
        if (isFinished) _note('finish');
      }
      history.step();
    }
  });

  forSeeds('lines are whole, nothing is moved or lost, tabs stay', (seed) {
    final history = History(seed);
    final lanes = lanesOf(history, maxColumns: 2 + seed % 3);
    LanesState? before;
    for (var i = 0; i < 10; i++) {
      final reason = 'seed $seed, step $i ${history.happened}';
      final messages = history.loaded;
      final now = lanes.next(
        history.state,
        history.filter,
        held: {...history.held},
      );
      expectWhole(now, reason);
      if (now.filter.isAll) {
        expect(now.shown, messages.reversed, reason: reason);
      } else {
        final places = [for (final m in now.shown) messages.indexOf(m)];
        expect(places, [...places]..sort((a, b) => b - a), reason: reason);
      }
      if (now.open.isNotEmpty) {
        expect(
          now.open.fold(0, (sum, t) => sum + t.unread),
          history.unread.values.fold(0, (sum, n) => sum + n),
          reason: reason,
        );
      }
      // Nobody finished a lane, so only one that is wholly deleted can go.
      for (final OpenLane(:lane, :column, :isShared) in [...?before?.open]) {
        final after = now.open
            .where((t) => t.lane == lanes.current(lane))
            .firstOrNull;
        if (after == null) {
          expect(
            messages
                .where((m) => source.laneOf(m) == lanes.current(lane))
                .every((m) => m.content is RedactedContent),
            lane == mainLane ? anything : isTrue,
            reason: '$reason, $lane',
          );
        } else if (isShared) {
          expect(after.column, column, reason: '$reason, $lane');
        } else if (after.column != column) {
          _note('open lane moved');
        }
      }
      before = now;
      history.step();
    }
  });

  forSeeds('every set of up to four lanes keeps order and rules', (seed) {
    final history = History(seed);
    final lanes = lanesOf(history);
    var state = lanes.next(history.state, const LaneFilter.all());
    history.step();
    state = lanes.next(history.state, const LaneFilter.all());
    final all = [for (final t in state.open.take(4)) t.lane];
    final forks = {
      for (final m in state.shown)
        if (state.graphOf(m.id)?.lanes.any((l) => l.forkFrom != null) ?? false)
          m.id,
    };
    final own = {for (final m in state.shown) m.id: state.graphOf(m.id)?.own};
    for (var set = 1; set < 1 << all.length; set++) {
      var filter = const LaneFilter.all();
      for (final (i, lane) in all.indexed) {
        if (set & 1 << i == 0) filter = filter.toggle(lane, all);
      }
      final shown = lanes.next(history.state, filter);
      final reason = 'seed $seed, set $set of $all';
      expectWhole(shown, reason);
      final expected = [
        for (final m in state.shown)
          if (filter.shows(own[m.id]!) ||
              !filter.shows(mainLane) &&
                  filter.shows(threadOf(m.id)) &&
                  forks.contains(m.id))
            m.id,
      ];
      expect(shown.shown.map((m) => m.id), expected, reason: reason);
      for (final m in shown.shown) {
        expect(filter.shows(shown.graphOf(m.id)!.own), isTrue, reason: reason);
      }
      expect(all.any(shown.filter.shows), isTrue, reason: reason);
      _note('set of lanes');
    }
    final again = lanes.next(history.state, const LaneFilter.all());
    expect(again.shown, state.shown);
  });

  forSeeds('older messages change nothing in the rows below', (seed) {
    final history = History(seed);
    final lanes = lanesOf(history, maxColumns: 2 + seed % 3);
    var before = lanes.next(history.state, const LaneFilter.all());
    for (var i = 0; i < 8; i++) {
      final reason = 'seed $seed, page $i';
      final rows = {for (final m in before.shown) m.id: before.graphOf(m.id)};
      history.page();
      final after = lanes.next(history.state, const LaneFilter.all());
      expectWhole(after, reason);
      if (after.shown.length > rows.length) {
        for (final MapEntry(key: id, value: row) in rows.entries) {
          // Without lanes nothing is drawn; with some further up, the line of
          // the main lane is there.
          final now = after.graphOf(id);
          if (row == null && now != null) {
            expect(now.lanes.single.lane, mainLane, reason: '$reason, $id');
            _note('first lane further up');
          } else {
            expect(now, row, reason: '$reason, $id');
          }
        }
        expect(after.open, hasLength(before.open.length), reason: reason);
        _note('page of older messages');
      }
      if (seed.isEven) history.step(canPage: false);
      before = lanes.next(history.state, const LaneFilter.all());
    }
  });

  forSeeds('any order of arrival gives the same lanes', (seed) {
    final history = History(seed);
    final loaded = history.loaded;
    if (loaded.length < 3) return;
    final random = Random(seed);
    final later = {
      for (final m in loaded.skip(1))
        if (random.nextInt(3) == 0) m,
    };
    final first = [
      for (final m in loaded)
        if (!later.contains(m)) m,
    ];
    // Wide enough that no lane has to share.
    final atOnce = lanesOf(history, maxColumns: 60)
      ..next(chat(first), const LaneFilter.all());
    final oneByOne = lanesOf(history, maxColumns: 60)
      ..next(chat(first), const LaneFilter.all());
    final expected = atOnce.next(chat(loaded), const LaneFilter.all());
    final there = {...first};
    late LanesState last;
    for (final m in [...later]..shuffle(random)) {
      there.add(m);
      last = oneByOne.next(
        chat(loaded.where(there.contains).toList()),
        const LaneFilter.all(),
      );
      _note('single arrival');
    }
    if (later.isEmpty) return;
    expect(shapes(last), shapes(expected), reason: 'seed $seed');
  });

  forSeeds('removing a message undoes its coming', (seed) {
    final history = History(seed);
    final lanes = lanesOf(history, maxColumns: 60);
    lanes.next(history.state, const LaneFilter.all());
    history.step();
    final messages = history.state;
    final before = lanes.next(messages, const LaneFilter.all());
    final lines = shapes(before);
    final drawn = describe(before)..removeWhere((l) => l.startsWith('Lane'));
    final ownBefore = {
      for (final m in before.shown) m.id: before.graphOf(m.id)?.own,
    };
    seed.isEven ? history.add() : history.insert();
    final between = lanes.next(
      chat(
        history.loaded,
        hasOlder: messages.hasOlder,
        unread: messages.unreadOf,
      ),
      const LaneFilter.all(),
    );
    // A new lane or a new tab stays while the chat is open.
    final sameTabs =
        '${[for (final t in between.open) t.lane]}' ==
        '${[for (final t in before.open) t.lane]}';
    final sameLanes = ownBefore.entries.every(
      (e) => between.graphOf(e.key)?.own == e.value,
    );
    final after = lanes.next(messages, const LaneFilter.all());
    expectWhole(after, 'seed $seed');
    if (!sameTabs || !sameLanes) return;
    expect(shapes(after), lines, reason: 'seed $seed');
    _note('undone');
    // Only where it had joined two stretches, or crossed another lane.
    if (!sameItems(describe(after), drawn)) _note('undone in other columns');
  });

  forSeeds('nothing read for five days leaves every unread lane open', (seed) {
    final history = History(seed, isOdd: false);
    final all = history.everything;
    final unread = <String?, int>{};
    for (final m in all.skip(Random(seed).nextInt(all.length))) {
      if (m.isMine || m.content is RedactedContent) continue;
      unread.update(m.threadId, (n) => n + 1, ifAbsent: () => 1);
    }
    final lanes = Lanes(
      source: source,
      maxColumns: 4,
      openedAt: all.last.time.add(const Duration(days: 5)),
    );
    final answers = <String, int>{};
    for (final m in all) {
      if (m.threadId case final root?) {
        answers.update(root, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final loaded = history.loaded;
    var state = lanes.next(
      chat(loaded, hasOlder: true, unread: unread),
      const LaneFilter.all(),
    );
    void check(String when) {
      final open = {for (final t in state.open) t.rootId: t.unread};
      final here = {for (final m in state.shown) m.id};
      for (final MapEntry(key: root, value: count) in unread.entries) {
        if (root == null) continue;
        final known = state.shown.where((m) => m.threadId == root).length;
        // Two are known to be there: loaded, or by the count.
        final isLane = known > 1 || count > 1 && !here.contains(root);
        if (isLane && answers[root]! > 1) {
          expect(open[root], count, reason: 'seed $seed $when, $root');
          _note('unread lane');
        }
      }
      // All others have rested.
      for (final root in open.keys.nonNulls) {
        expect(unread, contains(root), reason: 'seed $seed $when');
      }
    }

    check('at first');
    state = lanes.next(chat(all, unread: unread), const LaneFilter.all());
    final wasOpen = {for (final t in state.open) t.lane};
    // Reading takes no tab away while the chat is open.
    state = lanes.next(chat(all), const LaneFilter.all());
    expect({for (final t in state.open) t.lane}, wasOpen);
  });

  // Otherwise the histories above would prove less than they say.
  tearDownAll(() {
    for (final name in [
      ...['add', 'page', 'insert', 'delete', 'remove', 'thread', 'sent'],
      ...['hold', 'read', 'filter', 'filtered', 'finish', 'shared column'],
      ...['three threads open', 'set of lanes', 'first lane further up'],
      ...['page of older messages', 'single arrival', 'undone', 'unread lane'],
    ]) {
      expect(_happened[name] ?? 0, greaterThan(500), reason: name);
    }
  });
}
