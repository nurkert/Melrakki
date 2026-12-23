// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/lanes/model.dart';
import 'package:graphics_prototype/src/lanes/row_graph.dart';
import 'package:graphics_prototype/src/lanes/timeline.dart';
import 'package:graphics_prototype/src/sample.dart';

const main_ = Lane(id: 'main', label: 'Signal', color: 0);
Lane topic(String id) => Lane(id: id, label: id, color: 1);
Lane thread(String id, String root) =>
    Lane(id: id, label: id, color: 2, parent: 'main', root: root);

Message at(int time, Lane lane, {bool first = false, bool last = false}) =>
    Message(
      id: 'm$time',
      key: RowKey(time, 'm$time'),
      lane: lane,
      text: '',
      opensLane: first,
      finishesLane: last,
    );

Map<String, RowGraph> graphs(Timeline t) => {
  for (final item in t.items) item.id: t.graphOf(item),
};

/// Where every lane starts and ends, whatever column it got.
Map<String, List<String>> stretches(Timeline t) {
  final found = <String, List<String>>{};
  for (final item in t.items) {
    for (final l in t.graphOf(item).lanes) {
      if (item.isGap) continue;
      if (!l.above) (found[l.lane] ??= []).add('from ${item.id}');
      if (!l.below) (found[l.lane] ??= []).add('to ${item.id}');
    }
  }
  return found;
}

/// Every line that leaves a row at the bottom enters the next one at the top,
/// no column holds two lanes, except the shared one, and every message has
/// exactly one node, in its own lane. Separators have none.
void expectContinuous(Timeline t) {
  Set<(int, String)>? leaving;
  for (final item in t.items) {
    final row = t.graphOf(item);
    expect(
      [
        for (final l in row.lanes)
          if (l.node) l.lane,
      ],
      [if (!item.isGap) item.message.lane.id],
      reason: 'nodes of ${item.id}',
    );
    final entering = {
      for (final l in row.lanes)
        if (l.above) (l.column, l.lane),
    };
    if (leaving != null) expect(entering, leaving, reason: item.id);
    leaving = {
      for (final l in row.lanes)
        if (l.below) (l.column, l.lane),
    };
    final columns = [
      for (final l in row.lanes)
        if (l.column != t.lanes.overflowColumn) l.column,
    ];
    expect(columns.toSet().length, columns.length, reason: item.id);
  }
  final tail = {for (final l in t.lanes.tail.lanes) (l.column, l.lane)};
  expect(tail, leaving);
}

void main() {
  test('a thread forks at its root and merges back, then frees its column', () {
    final t = Timeline(maxColumns: 4);
    for (final m in [
      at(1, main_, first: true),
      at(2, main_),
      at(3, thread('t', 'm1')),
      at(4, thread('t', 'm1'), last: true),
      at(5, topic('b'), first: true),
    ]) {
      t.insert(m);
    }
    final rows = graphs(t);
    final fork = rows['m1']!.lanes[1];
    expect((fork.forkFrom, fork.above, fork.below), (0, false, true));
    expect(rows['m2']!.lanes[1].node, isFalse);
    final merge = rows['m4']!.lanes[1];
    expect((merge.mergeInto, merge.node, merge.below), (0, true, false));
    expect((rows['m5']!.own!.column, rows['m5']!.own!.head), (1, true));
    expectContinuous(t);
  });

  test('a finished topic ends with a check', () {
    final t = Timeline(maxColumns: 4)
      ..insert(at(1, main_, first: true))
      ..insert(at(2, topic('a'), first: true))
      ..insert(at(3, topic('a'), last: true));
    expect(graphs(t)['m3']!.own!.check, isTrue);
  });

  test('a lane with an unknown start reaches the oldest loaded row', () {
    final t = Timeline(maxColumns: 4)
      ..insert(at(10, main_))
      ..insert(at(11, thread('t', 'm5')));
    final before = graphs(t);
    expect(before['m10']!.lanes.length, 2);
    t.prepend([at(4, main_, first: true), at(5, main_), at(6, main_)]);
    expect(graphs(t)['m5']!.lanes[1].forkFrom, 0);
    for (final id in before.keys) {
      expect(graphs(t)[id], before[id]);
    }
  });

  test('a message older than its lane keeps the lane where it is', () {
    final t = Timeline(maxColumns: 4)
      ..insert(at(1, main_, first: true))
      ..insert(at(5, topic('a'), first: true))
      ..insert(at(6, main_));
    t.insert(at(3, topic('a')));
    expect(t.items.map((i) => i.id), ['m1', 'm5', 'm3', 'm6']);
    expectContinuous(t);
  });

  test('lanes beyond the limit share one neutral column', () {
    final t = Timeline(maxColumns: 2)..insert(at(1, main_, first: true));
    for (var i = 2; i < 6; i++) {
      t.insert(at(i, topic('t$i'), first: true));
    }
    final shared = t.lanes.tail.lanes.where((l) => l.column == 2);
    expect(shared.length, 3);
    expect(shared.every((l) => l.color == RowLane.neutral), isTrue);
  });

  test('separators follow late messages', () {
    const hour = 3600000;
    final t = Timeline(maxColumns: 4)
      ..insert(at(0, main_, first: true))
      ..insert(at(10 * hour, main_));
    expect(t.items.where((i) => i.isGap).length, 1);
    t.insert(at(5 * hour, main_));
    expect(t.items.where((i) => i.isGap), isEmpty);
  });

  group('late messages', () {
    test('a late finish leaves a lane open that has later messages', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(1, main_, first: true))
        ..insert(at(2, topic('a'), first: true))
        ..insert(at(5, topic('a')))
        ..insert(at(3, topic('a'), last: true));
      expectContinuous(t);
      expect(graphs(t)['m3']!.own!.check, isFalse);
      expect(t.lanes.open.map((s) => s.lane.id), ['main', 'a']);
      t.insert(at(6, topic('a'), last: true));
      expect(graphs(t)['m6']!.own!.check, isTrue);
      expectContinuous(t);
    });

    test('a late finish after the last message closes the lane', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(1, main_, first: true))
        ..insert(at(2, topic('a'), first: true))
        ..insert(at(3, topic('a')))
        ..insert(at(9, main_))
        ..insert(at(5, topic('a'), last: true));
      expect(graphs(t)['m5']!.own!.check, isTrue);
      expect(graphs(t)['m9']!.lanes.length, 1);
      expectContinuous(t);
    });

    test('a late finish continues a lane known only from history', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(9, main_))
        ..prepend([
          at(1, main_, first: true),
          at(2, topic('a'), first: true),
          at(3, topic('a')),
          at(4, main_),
        ])
        ..insert(at(6, topic('a'), last: true));
      expect(stretches(t)['a'], ['from m2', 'to m6']);
      expect(graphs(t)['m6']!.own!.check, isTrue);
      expectContinuous(t);
    });

    test('a thread forks from a root that arrives after it', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(1, main_, first: true))
        ..insert(at(2, main_))
        ..insert(at(6, thread('t', 'm4')))
        ..insert(at(7, thread('t', 'm4'), last: true))
        ..insert(at(4, main_));
      expect(stretches(t)['t'], ['from m4', 'to m7']);
      expect(graphs(t)['m4']!.lanes[1].forkFrom, 0);
      expect(graphs(t)['m2']!.lanes.length, 1);
      expectContinuous(t);
    });

    test('a late opening message ends the lane at the top', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(1, main_, first: true))
        ..insert(at(2, main_))
        ..insert(at(6, topic('a')))
        ..insert(at(4, topic('a'), first: true));
      expect(stretches(t)['a'], ['from m4']);
      expect(graphs(t)['m4']!.own!.head, isTrue);
      expectContinuous(t);
    });

    test('an opening message or root with a later time than its lane never '
        'cuts off an older message', () {
      final opening = Timeline(maxColumns: 4)
        ..insert(at(9, topic('a')))
        ..prepend([at(1, main_, first: true), at(3, topic('a'))])
        ..insert(at(5, topic('a'), first: true));
      expect(stretches(opening)['a'], ['from m3']);
      expectContinuous(opening);
      final late_ = Timeline(maxColumns: 4)
        ..insert(at(1, main_, first: true))
        ..insert(at(3, thread('t', 'm5')))
        ..insert(at(5, main_));
      expect(stretches(late_)['t'], ['from m3']);
      expectContinuous(late_);
      final known = Timeline(maxColumns: 4)
        ..insert(at(1, main_, first: true))
        ..insert(at(5, main_))
        ..insert(at(3, thread('t', 'm5')));
      expect(known.items.map((i) => i.id), ['m1', 'm5', 'm3']);
      expectContinuous(known);
    });

    test('a page with an opening message or root after its lane', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(20, main_))
        ..insert(at(21, thread('t', 'm14')))
        ..insert(at(22, topic('a')))
        ..prepend([
          at(10, thread('t', 'm14')),
          at(11, topic('a')),
          at(12, topic('b')),
          at(13, thread('u', 'm14')),
          at(14, main_),
          at(15, topic('a'), first: true),
          at(16, topic('b'), first: true),
        ]);
      expectContinuous(t);
      t.prepend([
        at(6, thread('t', 'm14')),
        at(7, topic('a')),
        at(8, main_, first: true),
      ]);
      expectContinuous(t);
    });

    test('a lane that runs on where another one took its column moves', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(9, topic('b'), first: true))
        ..prepend([at(3, topic('a'), first: true)]);
      expect(graphs(t)['m3']!.own!.column, 0);
      t.insert(at(12, topic('a'), last: true));
      expect(graphs(t)['m3']!.own!.column, 1);
      expect(stretches(t), {
        'a': ['from m3', 'to m12'],
        'b': ['from m9'],
      });
      expectContinuous(t);
    });

    test('a finished lane reopens as a new stretch, even with older rows', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(5, topic('a'), first: true))
        ..insert(at(9, topic('a'), last: true))
        ..prepend([at(3, topic('a'))])
        ..insert(at(12, topic('a')));
      expect(stretches(t)['a'], [
        ...['from m3', 'to m3', 'from m5', 'to m9', 'from m12'],
      ]);
      expectContinuous(t);
    });

    test('a message older than a stretch of one row does not reopen it', () {
      final t = Timeline(maxColumns: 4)
        ..insert(at(1, main_, first: true))
        ..insert(
          Message(
            id: 'm5',
            key: const RowKey(5, 'm5'),
            lane: topic('a'),
            text: '',
            opensLane: true,
            finishesLane: true,
          ),
        )
        ..insert(at(8, main_))
        ..insert(at(3, topic('a')))
        ..insert(at(4, topic('a')));
      expect(t.lanes.open.map((s) => s.lane.id), ['main']);
      expect(graphs(t)['m4']!.own!.check, isTrue);
      expectContinuous(t);
    });
  });

  for (final sideLanes in [3, 6]) {
    test('random history with $sideLanes side lanes: paging changes no '
        'existing row, late messages leave no loose end', () {
      final sample = SampleChat(3000, sideLanes: sideLanes, seed: sideLanes);
      final random = Random(1);
      final roots = {for (final m in sample.messages) m.lane.root};
      final late_ = <Message>[];
      final onTime = <Message>[];
      var openings = 0, finishes = 0, lateRoots = 0;
      for (final m in sample.messages) {
        // These three shape a lane, so more of them come late.
        final shapes = m.opensLane || m.finishesLane || roots.contains(m.id);
        final late = random.nextInt(shapes ? 3 : 20) == 0;
        (late ? late_ : onTime).add(m);
        if (!late) continue;
        if (m.opensLane) openings++;
        if (m.finishesLane) finishes++;
        if (roots.contains(m.id)) lateRoots++;
      }
      expect(min(openings, min(finishes, lateRoots)), greaterThan(10));
      final t = Timeline(maxColumns: 4);
      onTime.skip(onTime.length - 100).forEach(t.insert);
      for (var end = onTime.length - 100; end > 0; end -= 100) {
        final before = graphs(t);
        t.prepend(onTime.sublist(max(0, end - 100), end));
        final after = graphs(t);
        for (final id in before.keys) {
          expect(after[id], before[id], reason: id);
        }
      }
      expectContinuous(t);
      late_.shuffle(random);
      for (final (i, message) in late_.indexed) {
        t.insert(message);
        if (i % 20 == 0) expectContinuous(t);
      }
      expectContinuous(t);
      expect(t.items.where((i) => !i.isGap).length, 3000);
      final inOrder = Timeline(maxColumns: 4);
      sample.messages.forEach(inOrder.insert);
      expect(stretches(t), stretches(inOrder));
    });
  }

  test('any order of arrival gives every lane the same start and end', () {
    for (var seed = 0; seed < 15; seed++) {
      final sample = SampleChat(150, sideLanes: 4, seed: seed);
      final inOrder = Timeline(maxColumns: 4);
      sample.messages.forEach(inOrder.insert);
      final t = Timeline(maxColumns: 4);
      for (final message in [...sample.messages]..shuffle(Random(seed))) {
        t.insert(message);
        expectContinuous(t);
      }
      for (final MapEntry(:key, :value) in stretches(inOrder).entries) {
        expect(stretches(t)[key], value, reason: 'seed $seed, $key');
      }
    }
  });

  test('contradicting messages in any order still leave no loose end', () {
    for (var seed = 0; seed < 60; seed++) {
      final random = Random(seed);
      final lanes = [
        main_,
        topic('a'),
        topic('b'),
        for (final id in ['t', 'u']) thread(id, 'm${random.nextInt(60)}'),
      ];
      final used = 1 + random.nextInt(lanes.length);
      // Anything can claim to open or finish its lane, and a root can be newer
      // than its thread or belong to another lane.
      final messages = [
        for (var i = 0; i < 60; i++)
          at(
            i,
            lanes[random.nextInt(used)],
            first: random.nextInt(6) == 0,
            last: random.nextInt(6) == 0,
          ),
      ];
      final history = messages.sublist(0, 40);
      final late_ = [
        for (final m in history)
          if (random.nextInt(4) == 0) m,
      ];
      history.removeWhere(late_.contains);
      final t = Timeline(maxColumns: 1 + random.nextInt(4));
      (messages.sublist(40)..shuffle(random)).forEach(t.insert);
      expectContinuous(t);
      while (history.isNotEmpty) {
        final from = max(0, history.length - 10);
        final before = graphs(t);
        t.prepend(history.sublist(from));
        history.removeRange(from, history.length);
        final after = graphs(t);
        for (final id in before.keys) {
          expect(after[id], before[id], reason: 'seed $seed, $id');
        }
        expectContinuous(t);
      }
      for (final message in late_..shuffle(random)) {
        t.insert(message);
        expectContinuous(t);
      }
    }
  });
}
