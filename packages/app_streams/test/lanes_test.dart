// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:test/test.dart';

import 'support/messages.dart';

const all = LaneFilter.all();

/// Hours after the first message.
DateTime opened(num hours) =>
    start.add(Duration(minutes: (hours * 60).round()));

Lanes open(num hours, {int maxColumns = 4, List<LaneNote> notes = const []}) =>
    Lanes(
      source: const ThreadSource(chatId),
      maxColumns: maxColumns,
      openedAt: opened(hours),
      notes: notes,
    );

/// What each row draws beside the main lane, from the oldest to the newest.
/// Threads are named by their first message.
Map<String, String> drawn(LanesState state) => {
  for (final m in state.shown.reversed)
    m.id: [
      for (final l in state.graphOf(m.id)?.lanes ?? const <RowLane>[])
        if (l.lane != mainLane) '$l'.replaceAll('thread($chatId ', '('),
    ].join(' | '),
};

/// The tabs as root and column.
Map<String?, int> tabs(LanesState state) => {
  for (final t in state.open) t.rootId: t.column,
};

void main() {
  test('one answer gives no lane, the second gives one from the first message '
      'on', () {
    final lanes = open(3);
    final messages = [at(0, 'a'), at(1, 'b'), at(2, 'c', thread: 'a')];
    final one = lanes.next(chat(messages), all);
    expect(one.open, isEmpty);
    expect(one.columns, isEmpty);
    expect(one.graphOf('c'), isNull);
    messages.add(at(3, 'd', thread: 'a'));
    final two = lanes.next(chat(messages), all);
    expect(tabs(two), {null: 0, 'a': 1});
    expect(two.columns, [0, 1]);
    expect(drawn(two), {
      'a': '1:(a) below from 0',
      'b': '1:(a) above below',
      'c': '1:(a) above below node',
      'd': '1:(a) above below node',
    });
    expect(two.graphOf('a')!.own, mainLane);
    expect(two.graphOf('c')!.own, threadOf('a'));
    expect(two.open.last.root, messages.first);
    expect(two.changedNotes, [LaneNote(threadOf('a'), column: 1)]);
    // Taking the second one back leaves the lane while the chat is open.
    messages.removeLast();
    final back = lanes.next(chat(messages), all);
    expect(tabs(back), {null: 0, 'a': 1});
    expect(back.changedNotes, isEmpty);
  });

  group('three days', () {
    final messages = [
      at(0, 'a'),
      at(1, 'b', thread: 'a'),
      at(2, 'c', thread: 'a'),
      at(2, 'd'),
    ];

    test('a lane is over exactly three days after its last message', () {
      final before = open(2 + 72 - 0.1).next(chat(messages), all);
      expect(tabs(before), {null: 0, 'a': 1});
      final after = open(2 + 72).next(chat(messages), all);
      expect(after.open, isEmpty);
      expect(drawn(after), {
        'a': '1:(a) below from 0',
        'b': '1:(a) above below node',
        'c': '1:(a) above node end into 0',
        'd': '',
      });
    });

    test('a later message opens a new stretch in the old column', () {
      final lanes = open(100);
      final later = [...messages, at(101, 'e', thread: 'a'), at(102, 'f')];
      lanes.next(chat(messages), all);
      final state = lanes.next(chat(later), all);
      expect(tabs(state), {null: 0, 'a': 1});
      expect(drawn(state), containsPair('c', '1:(a) above node end into 0'));
      expect(drawn(state), containsPair('d', ''));
      expect(drawn(state), containsPair('e', '1:(a) below node start'));
      expect(drawn(state), containsPair('f', '1:(a) above below'));
    });

    test('between two messages exactly three days end it, less does not', () {
      List<Message> apart(double hours) => [
        at(0, 'a'),
        at(1, 'b', thread: 'a'),
        at(1 + hours, 'c', thread: 'a'),
      ];
      final less = open(80).next(chat(apart(71.9)), all);
      expect(drawn(less)['b'], '1:(a) above below node');
      final exact = open(80).next(chat(apart(72)), all);
      expect(drawn(exact)['b'], '1:(a) above node end into 0');
      expect(drawn(exact)['c'], '1:(a) below node start');
    });

    test('unread, held and unsent lanes do not rest', () {
      final unread = open(200).next(chat(messages, unread: {'a': 1}), all);
      expect(tabs(unread), {null: 0, 'a': 1});
      expect(unread.open.last.unread, 1);
      final held = open(200).next(chat(messages), all, held: {threadOf('a')});
      expect(tabs(held), {null: 0, 'a': 1});
      for (final delivery in [Delivery.sending, Delivery.failed]) {
        final unsent = [
          ...messages,
          at(3, 'e', thread: 'a', delivery: delivery),
        ];
        expect(tabs(open(200).next(chat(unsent), all)), {null: 0, 'a': 1});
      }
      final sent = [
        ...messages,
        at(3, 'e', thread: 'a', delivery: Delivery.sent),
      ];
      expect(open(200).next(chat(sent), all).open, isEmpty);
    });

    test('reading it does not take the tab away, a draft brings it only for '
        'itself', () {
      final lanes = open(200)..next(chat(messages, unread: {'a': 1}), all);
      expect(tabs(lanes.next(chat(messages), all)), {null: 0, 'a': 1});
      final other = open(200);
      expect(other.next(chat(messages), all).open, isEmpty);
      final before = drawn(other.next(chat(messages), all));
      final held = other.next(chat(messages), all, held: {threadOf('a')});
      expect(tabs(held), {null: 0, 'a': 1});
      // No row changes, and a line begins at the next one.
      expect(drawn(held), before);
      final more = other.next(
        chat([...messages, at(200, 'e'), at(201, 'f')]),
        all,
        held: {threadOf('a')},
      );
      expect(drawn(more), {
        ...before,
        'e': '1:(a) below start',
        'f': '1:(a) above below',
      });
      final gone = other.next(chat(messages), all);
      expect(gone.open, isEmpty);
      expect(drawn(gone), before);
    });

    test('a message with a clock that is years late still opens its lane', () {
      final lanes = open(5)..next(chat(messages.sublist(0, 2)), all);
      final wrong = [...messages.sublist(0, 2), at(-9000, 'x', thread: 'a')];
      final state = lanes.next(chat(wrong), all);
      expect(tabs(state), {null: 0, 'a': 1});
      expect(state.shown.first.id, 'x');
    });
  });

  group('finished by hand', () {
    final messages = [
      at(0, 'a'),
      at(1, 'b', thread: 'a'),
      at(2, 'c', thread: 'a'),
      at(3, 'd'),
    ];

    test('it ends at its last message, and the next one opens it again', () {
      final lanes = open(4)..next(chat(messages), all);
      expect(lanes.finish(threadOf('a')), isTrue);
      final done = lanes.next(chat(messages), all);
      expect(done.open, isEmpty);
      expect(drawn(done)['c'], '1:(a) above node end into 0');
      final note = LaneNote(threadOf('a'), column: 1, finishedAfter: 'c');
      expect(done.changedNotes, [note]);
      expect(lanes.finish(threadOf('a')), isFalse);
      // The same after opening the chat again.
      final again = open(4, notes: [note]);
      final same = again.next(chat(messages), all);
      expect(drawn(same), drawn(done));
      expect(same.changedNotes, isEmpty);
      for (final lanes in [lanes, again]) {
        final more = [...messages, at(4, 'e', thread: 'a')];
        final state = lanes.next(chat(more), all);
        expect(tabs(state), {null: 0, 'a': 1});
        expect(drawn(state)['c'], '1:(a) above node end into 0');
        expect(drawn(state)['e'], '1:(a) below node start');
      }
    });

    test('it stays while something in it is unread or being written', () {
      for (final (unread, held) in [
        ({'a': 1}, <LaneId>{}),
        (<String, int>{}, {threadOf('a')}),
      ]) {
        final lanes = open(4);
        lanes.next(chat(messages, unread: unread), all, held: held);
        expect(lanes.finish(threadOf('a')), isTrue);
        final kept = lanes.next(
          chat(messages, unread: unread),
          all,
          held: held,
        );
        expect(tabs(kept), {null: 0, 'a': 1});
        expect(lanes.next(chat(messages), all).open, isEmpty);
      }
    });

    test('what waited when it was finished is sent and ends it', () {
      final lanes = open(4);
      List<Message> chatWith(Message last) => [...messages, last];
      final unsent = at(4, 'x', thread: 'a', delivery: Delivery.sending);
      final sent = at(5, 's', key: 'x', thread: 'a', delivery: Delivery.sent);
      lanes.next(chat(chatWith(unsent)), all);
      expect(lanes.finish(threadOf('a')), isTrue);
      final waits = lanes.next(chat(chatWith(unsent)), all);
      expect(tabs(waits), {null: 0, 'a': 1});
      expect(drawn(waits)['c'], '1:(a) above below node');
      final done = lanes.next(chat(chatWith(sent)), all);
      expect(done.open, isEmpty);
      expect(drawn(done)['c'], '1:(a) above below node');
      expect(drawn(done)['s'], '1:(a) above node end into 0');
      expect(done.changedNotes, [
        LaneNote(threadOf('a'), column: 1, finishedAfter: 's'),
      ]);
      final more = [...chatWith(sent), at(6, 'y', thread: 'a')];
      expect(tabs(lanes.next(chat(more), all)), {null: 0, 'a': 1});
    });

    test('what is written after the finish opens it again', () {
      final lanes = open(4)..next(chat(messages), all);
      lanes.finish(threadOf('a'));
      expect(lanes.next(chat(messages), all).open, isEmpty);
      final unsent = at(4, 'x', thread: 'a', delivery: Delivery.sending);
      expect(tabs(lanes.next(chat([...messages, unsent]), all)), {
        ...{null: 0, 'a': 1},
      });
      // Taken back it was nothing.
      expect(lanes.next(chat(messages), all).open, isEmpty);
      lanes.next(chat([...messages, unsent]), all);
      final sent = at(5, 's', key: 'x', thread: 'a', delivery: Delivery.sent);
      expect(tabs(lanes.next(chat([...messages, sent]), all)), {
        ...{null: 0, 'a': 1},
      });
    });

    test('a draft that is sent after the finish opens it, one that is thrown '
        'away does not', () {
      final held = {threadOf('a')};
      final lanes = open(4)..next(chat(messages), all, held: held);
      lanes.finish(threadOf('a'));
      expect(tabs(lanes.next(chat(messages), all, held: held)), {
        ...{null: 0, 'a': 1},
      });
      expect(lanes.next(chat(messages), all).open, isEmpty);
    });

    test('it stays finished over a gap, and until something new comes', () {
      final lanes = open(4)..next(chat(messages), all);
      lanes.finish(threadOf('a'));
      final before = drawn(lanes.next(chat(messages), all));
      final later = [at(5, 'n'), at(6, 'o')];
      expect(lanes.next(chat(later, hasOlder: true), all).open, isEmpty);
      final again = lanes.next(chat([...messages, ...later]), all);
      expect(again.open, isEmpty);
      expect(drawn(again), {...before, 'n': '', 'o': ''});
      final more = [...messages, ...later, at(7, 'p', thread: 'a')];
      expect(tabs(lanes.next(chat(more), all)), {null: 0, 'a': 1});
    });

    test('what came during a gap opens it when it is loaded', () {
      final lanes = open(4)..next(chat(messages), all);
      lanes.finish(threadOf('a'));
      lanes.next(chat(messages), all);
      final later = [at(5, 'n'), at(6, 'o')];
      lanes.next(chat(later, hasOlder: true), all);
      final missed = [at(4, 'm', thread: 'a'), ...later];
      final state = lanes.next(chat(missed, hasOlder: true), all);
      expect(tabs(state), {null: 0, 'a': 1});
      expect(drawn(state)['n'], '');
      // The line of 'm' ran up to the oldest row, so it goes on there.
      final whole = lanes.next(chat([...messages, ...missed]), all);
      expect(drawn(whole)['c'], '1:(a) above below node');
    });

    test('a lane whose messages a gap took away stays and can be finished', () {
      final lanes = open(4)..next(chat(messages), all);
      final later = [at(5, 'n'), at(6, 'o')];
      expect(tabs(lanes.next(chat(later, hasOlder: true), all)), {
        ...{null: 0, 'a': 1},
      });
      expect(lanes.finish(threadOf('a')), isTrue);
      final done = lanes.next(chat(later, hasOlder: true), all);
      expect(done.open, isEmpty);
      expect(done.changedNotes.single.finishedAfter, 'c');
      expect(lanes.next(chat([...messages, ...later]), all).open, isEmpty);
    });

    test('a lane that is known only by its unread messages can be finished, '
        'and is noted once they are here', () {
      final lanes = open(4);
      final last = [at(3, 'd')];
      lanes.next(chat(last, hasOlder: true, unread: {'a': 2}), all);
      expect(lanes.finish(threadOf('a')), isTrue);
      final read = lanes.next(chat(last, hasOlder: true), all);
      expect(read.open, isEmpty);
      expect(read.changedNotes, isEmpty);
      final whole = lanes.next(chat(messages), all);
      expect(whole.open, isEmpty);
      expect(whole.changedNotes.single.finishedAfter, 'c');
    });

    test('a message that is not sent is not named, its ID changes', () {
      final lanes = open(4);
      final unsent = at(4, 'x', thread: 'a', delivery: Delivery.sending);
      lanes.next(chat([...messages, unsent]), all);
      expect(lanes.finish(threadOf('a')), isTrue);
      final state = lanes.next(chat([...messages, unsent]), all);
      expect(state.changedNotes.single.finishedAfter, 'c');
      expect(tabs(state), {null: 0, 'a': 1});
    });

    test('only an open lane can be finished, and never the main one', () {
      final lanes = open(4)..next(chat(messages), all);
      expect(lanes.finish(mainLane), isFalse);
      expect(lanes.finish(threadOf('q')), isFalse);
      expect(lanes.finish(threadOf('a')), isTrue);
      lanes.next(chat(messages), all);
      expect(lanes.finish(threadOf('a')), isFalse);
    });

    test('two answers that were never sent leave nothing', () {
      final lanes = open(4);
      final waiting = [
        at(0, 'a'),
        for (final id in ['x', 'y'])
          at(1, id, thread: 'a', delivery: Delivery.sending),
      ];
      expect(tabs(lanes.next(chat(waiting), all)), {null: 0, 'a': 1});
      final gone = lanes.next(chat([at(0, 'a')]), all);
      expect(gone.open, isEmpty);
      expect(drawn(gone), {'a': ''});
      final more = lanes.next(chat([at(0, 'a'), at(2, 'n')]), all);
      expect(drawn(more), {'a': '', 'n': ''});
    });
  });

  group('what is not loaded', () {
    final later = [
      at(10, 'm'),
      at(11, 'n', thread: 'a'),
      at(12, 'o', thread: 'a'),
    ];
    final earlier = [
      at(0, 'z'),
      at(1, 'a'),
      at(2, 'b', thread: 'a'),
      at(3, 'k'),
    ];

    test('a lane runs up to the oldest row until its first message comes', () {
      final lanes = open(13);
      final state = lanes.next(chat(later, hasOlder: true), all);
      expect(drawn(state)['m'], '1:(a) above below');
      expect(state.open.last.root, isNull);
      expect(state.open.last.rootId, 'a');
      final before = drawn(state);
      final full = lanes.next(chat([...earlier, ...later]), all);
      expect(drawn(full), {
        'z': '',
        'a': '1:(a) below from 0',
        'b': '1:(a) above below node',
        'k': '1:(a) above below',
        ...before,
      });
    });

    test('a first message that never comes: the lane starts with the chat', () {
      final state = open(13).next(chat(later), all);
      expect(drawn(state)['m'], '1:(a) below start');
      expect('${state.graphOf('m')!.lanes.first}', '0:main() below node start');
    });

    test('a quiet time further up does not cut a line that was drawn', () {
      final lanes = open(200);
      final messages = [
        at(150, 'm'),
        at(190, 'n', thread: 'a'),
        at(191, 'o', thread: 'a'),
      ];
      final before = drawn(lanes.next(chat(messages, hasOlder: true), all));
      final state = lanes.next(chat([...earlier, ...messages]), all);
      expect(drawn(state), containsPair('b', '1:(a) above below node'));
      for (final id in before.keys) {
        expect(drawn(state)[id], before[id]);
      }
      // Opened anew with everything here, the quiet time shows.
      final anew = open(200).next(chat([...earlier, ...messages]), all);
      expect(drawn(anew)['b'], '1:(a) above node end into 0');
      expect(drawn(anew)['m'], '');
    });

    test('a lane found in older history ends there without being over', () {
      final lanes = open(13)..next(chat([at(12, 'p')], hasOlder: true), all);
      final messages = [...earlier, at(4, 'l', thread: 'a'), at(12, 'p')];
      final state = lanes.next(chat(messages), all);
      expect(tabs(state), {null: 0, 'a': 1});
      expect(drawn(state)['l'], '1:(a) above node');
      expect(drawn(state)['p'], '');
      // The line begins at the next row, whatever comes above it.
      final next = [...messages, at(13, 'r')];
      expect(drawn(lanes.next(chat(next), all)), {
        ...drawn(open(13).next(chat(messages), all)),
        ...{'l': '1:(a) above node', 'p': '', 'r': '1:(a) below start'},
      });
      final between = [...messages, at(12, 'q'), at(13, 'r')];
      expect(drawn(lanes.next(chat(between), all)), containsPair('q', ''));
      lanes.next(chat(messages), all);
      // Its next message joins what belongs together.
      messages.add(at(13, 'q', thread: 'a'));
      final joined = lanes.next(chat(messages), all);
      expect(tabs(joined), {null: 0, 'a': 1});
      expect(drawn(joined)['l'], '1:(a) above below node');
      expect(drawn(joined)['p'], '1:(a) above below');
    });

    test('an answer that stood alone keeps its row when more are found', () {
      final lanes = open(13);
      final answer = [at(10, 'm'), at(11, 'n', thread: 'a')];
      expect(lanes.next(chat(answer, hasOlder: true), all).columns, isEmpty);
      final state = lanes.next(chat([...earlier, ...answer]), all);
      expect(state.graphOf('n')!.own, mainLane);
      expect(drawn(state)['n'], '');
      expect(drawn(state)['b'], '1:(a) above node');
      expect(tabs(state), {null: 0, 'a': 1});
      // It joins them when the user changes what is shown.
      final only = lanes.next(
        chat([...earlier, ...answer]),
        LaneFilter.only(threadOf('a')),
      );
      expect([for (final m in only.shown) m.id], ['n', 'b', 'a']);
      final back = lanes.next(chat([...earlier, ...answer]), all);
      expect(back.graphOf('n')!.own, threadOf('a'));
      expect(
        drawn(back),
        drawn(open(13).next(chat([...earlier, ...answer]), all)),
      );
    });

    test('a thread found further up that has rested gets no tab, an unread '
        'one does', () {
      for (final (unread, expected) in [
        (<String, int>{}, <String?, int>{}),
        ({'a': 1}, {null: 0, 'a': 1}),
      ]) {
        final lanes = open(500);
        final answer = [at(10, 'm'), at(11, 'n', thread: 'a')];
        final first = lanes.next(
          chat(answer, hasOlder: true, unread: unread),
          all,
        );
        expect(first.open, isEmpty);
        final state = lanes.next(
          chat([...earlier, ...answer], unread: unread),
          all,
        );
        expect(tabs(state), expected);
        expect(drawn(state)['n'], '');
      }
    });

    test('a state left out in between changes no tab', () {
      final later = [at(12, 'p')];
      final page = [at(11, 'z'), ...later];
      final unread = {'a': 3};
      final both = open(13)..next(chat(later, hasOlder: true), all);
      final atOnce = both.next(chat(page, hasOlder: true, unread: unread), all);
      final steps = open(13)
        ..next(chat(later, hasOlder: true), all)
        ..next(chat(page, hasOlder: true), all);
      final last = steps.next(chat(page, hasOlder: true, unread: unread), all);
      expect(atOnce.open, last.open);
      expect(tabs(atOnce), {null: 0, 'a': 1});
      expect(atOnce.open.last.unread, 3);
      expect(drawn(atOnce), drawn(last));
    });

    test('an old thread that becomes known late has no tab', () {
      List<Message> messages({String? thread}) => [
        at(0, 'a'),
        at(1, 'b', thread: thread),
        at(2, 'c', thread: thread),
        at(299, 'd'),
      ];
      final lanes = open(300)..next(chat(messages()), all);
      final state = lanes.next(chat(messages(thread: 'a')), all);
      expect(state.open, isEmpty);
      expect(
        drawn(state),
        drawn(open(300).next(chat(messages(thread: 'a')), all)),
      );
    });

    test('nor has one of the days before a gap ended', () {
      final lanes = open(300)..next(chat([at(0, 'q')]), all);
      final state = lanes.next(
        chat([
          at(100, 'a'),
          at(101, 'b', thread: 'a'),
          at(102, 'c', thread: 'a'),
          at(299, 'd'),
        ], hasOlder: true),
        all,
      );
      expect(state.open, isEmpty);
    });

    test('unread messages name a lane before one of them is loaded', () {
      final lanes = open(300);
      final last = [at(12, 'p')];
      final state = lanes.next(
        chat(last, hasOlder: true, unread: {'a': 2, 'q': 1}),
        all,
      );
      expect(tabs(state), {null: 0, 'a': 1});
      expect([for (final t in state.open) t.unread], [1, 2]);
      expect(drawn(state)['p'], '1:(a) above below');
      final full = lanes.next(
        chat([...earlier, at(4, 'l', thread: 'a'), ...last], unread: {'a': 2}),
        all,
      );
      expect(drawn(full)['p'], '1:(a) above below');
      expect(drawn(full)['a'], '1:(a) below from 0');
    });

    test('a lane that was one before is one with a single loaded answer', () {
      final notes = [LaneNote(threadOf('a'), column: 2)];
      final answer = [at(10, 'm'), at(11, 'n', thread: 'a')];
      final state = open(
        12,
        notes: notes,
      ).next(chat(answer, hasOlder: true), all);
      expect(tabs(state), {null: 0, 'a': 2});
    });
  });

  group('columns', () {
    List<Message> threads(int count, {double hours = 0}) => [
      for (var i = 0; i < count; i++) ...[
        at(hours + i, 'r$i'),
        at(hours + i, 'x$i', thread: 'r$i'),
        at(hours + i, 'y$i', thread: 'r$i'),
      ],
    ];

    test('a finished lane frees its column', () {
      final lanes = open(10)..next(chat(threads(2)), all);
      lanes.finish(threadOf('r0'));
      expect(tabs(lanes.next(chat(threads(2)), all)), {null: 0, 'r1': 2});
      expect(tabs(lanes.next(chat(threads(3)), all)), {
        null: 0,
        'r2': 1,
        'r1': 2,
      });
    });

    test('lanes beyond the limit share a column and never leave it', () {
      final lanes = open(10, maxColumns: 3);
      final state = lanes.next(chat(threads(4)), all);
      expect(tabs(state), {null: 0, 'r0': 1, 'r1': 2, 'r2': 3, 'r3': 3});
      expect(
        [for (final t in state.open) t.isShared],
        [
          ...[false, false, false, true, true],
        ],
      );
      expect(state.columns, [0, 1, 2, 3]);
      final row = state.graphOf('r3')!;
      expect('${row.lanes.last}', '3:shared above below from 0');
      expect(state.graphOf('y3')!.own, threadOf('r3'));
      expect(
        {for (final n in state.changedNotes) n.lane},
        {threadOf('r0'), threadOf('r1')},
      );
      lanes.finish(threadOf('r0'));
      expect(tabs(lanes.next(chat(threads(4)), all)), {
        ...{null: 0, 'r1': 2, 'r2': 3, 'r3': 3},
      });
    });

    test('remembered columns come back, unless they do not fit', () {
      final notes = [
        LaneNote(threadOf('r0'), column: 3),
        LaneNote(threadOf('r1'), column: 9),
        LaneNote(threadOf('r2'), column: -1),
        const LaneNote(mainLane, column: 2),
      ];
      final state = open(10, notes: notes).next(chat(threads(3)), all);
      expect(tabs(state), {null: 0, 'r1': 1, 'r2': 2, 'r0': 3});
    });

    test('a draft in a lane whose column is taken moves no row', () {
      final lanes = open(110);
      final messages = [...threads(1), ...threads(1).skip(3)];
      messages.addAll([for (final m in threads(2, hours: 100).skip(3)) m]);
      final before = lanes.next(chat(messages), all);
      expect(tabs(before), {null: 0, 'r1': 1});
      final rows = drawn(before);
      final held = lanes.next(chat(messages), all, held: {threadOf('r0')});
      expect(tabs(held), {null: 0, 'r1': 1, 'r0': 2});
      expect(drawn(held), rows);
      expect(held.changedNotes, isEmpty);
      final gone = lanes.next(chat(messages), all);
      expect(tabs(gone), {null: 0, 'r1': 1});
      expect(drawn(gone), rows);
      // The next message has the new column, the old ones keep theirs.
      final more = [...messages, at(102, 'z', thread: 'r0')];
      final state = lanes.next(chat(more), all);
      expect(drawn(state), containsPair('r0', rows['r0']));
      expect(drawn(state)['z'], '1:(r1) above below | 2:(r0) below node start');
    });

    test('more lanes than anyone can follow stay in the main lane', () {
      final watch = Stopwatch()..start();
      final state = open(10).next(
        chat([
          for (var i = 0; i < Lanes.most + 100; i++) ...[
            at(0, 'r$i'),
            at(0, 'x$i', thread: 'r$i'),
            at(0, 'y$i', thread: 'r$i'),
          ],
        ]),
        all,
      );
      expect(state.open, hasLength(Lanes.most + 1));
      expect(state.graphOf(state.shown.first.id), isNotNull);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    });
  });

  group('odd messages', () {
    test('deleted ones keep their place, a wholly deleted lane its line but no '
        'tab', () {
      final lanes = open(3);
      final messages = [
        at(0, 'a'),
        at(1, 'b', thread: 'a'),
        at(2, 'c', thread: 'a'),
        at(3, 'd'),
      ];
      lanes.next(chat(messages), all);
      messages[2] = at(2, 'c', thread: 'a', isDeleted: true);
      expect(tabs(lanes.next(chat(messages), all)), {null: 0, 'a': 1});
      messages[1] = at(1, 'b', thread: 'a', isDeleted: true);
      final state = lanes.next(chat(messages), all);
      expect(state.open, isEmpty);
      expect(drawn(state)['c'], '1:(a) above node end into 0');
      final anew = open(3).next(chat(messages), all);
      expect(drawn(anew), drawn(state));
    });

    test('a thread that becomes known late moves the message', () {
      final lanes = open(4);
      final messages = [
        at(0, 'a'),
        at(1, 'b', thread: 'a'),
        at(2, 'c'),
        at(3, 'd'),
      ];
      expect(lanes.next(chat(messages), all).columns, isEmpty);
      messages[2] = at(2, 'c', thread: 'a');
      final state = lanes.next(chat(messages), all);
      expect(drawn(state)['c'], '1:(a) above below node');
    });

    test('an answer before its first message starts the lane itself', () {
      final state = open(4).next(
        chat([
          at(0, 'm'),
          at(1, 'b', thread: 'a'),
          at(2, 'a'),
          at(3, 'c', thread: 'a'),
        ]),
        all,
      );
      expect(drawn(state), {
        'm': '',
        'b': '1:(a) below node start',
        'a': '1:(a) above below',
        'c': '1:(a) above below node',
      });
    });

    test('a first message in another thread stays where it is', () {
      final state = open(9).next(
        chat([
          at(0, 'a'),
          at(1, 'b', thread: 'a'),
          at(2, 'c', thread: 'a'),
          at(3, 'd', thread: 'c'),
          at(4, 'e', thread: 'c'),
        ]),
        all,
      );
      expect(drawn(state)['c'], '1:(a) above below node | 2:(c) below from 1');
    });

    test('a message that names itself is in the main lane', () {
      final state = open(9).next(
        chat([
          at(0, 'a', thread: 'a'),
          at(1, 'b', thread: 'a'),
          at(2, 'c', thread: 'a'),
        ]),
        all,
      );
      expect(state.graphOf('a')!.own, mainLane);
      expect(drawn(state)['a'], '1:(a) below from 0');
    });

    test('a thread on an own message that is not sent keeps its lane', () {
      final lanes = open(9);
      List<Message> messages(String root, Delivery delivery) => [
        at(0, root, key: 'x', delivery: delivery),
        at(1, 'b', thread: root),
        at(2, 'c', thread: root),
      ];
      final before = lanes.next(chat(messages('x', Delivery.sending)), all);
      expect(tabs(before), {null: 0, 'x': 1});
      // The name is not the last one, so nothing is stored under it.
      expect(before.changedNotes, isEmpty);
      final hidden = all.toggle(threadOf('x'), [mainLane, threadOf('x')]);
      final state = lanes.next(chat(messages('s', Delivery.sent)), hidden);
      expect(tabs(state), {null: 0, 's': 1});
      expect(lanes.current(threadOf('x')), threadOf('s'));
      expect(state.changedNotes, [LaneNote(threadOf('s'), column: 1)]);
      expect([for (final m in state.shown) m.id], ['s']);
    });

    test('a gap that brings the ID of a first message leaves no dead lane', () {
      final lanes = open(9);
      final before = [
        at(0, 'q'),
        at(1, 'x', delivery: Delivery.sending),
        at(2, 'b', thread: 'x'),
        at(3, 'c', thread: 'x'),
      ];
      expect(tabs(lanes.next(chat(before), all)), {null: 0, 'x': 1});
      final state = lanes.next(
        chat([
          at(4, 'n'),
          at(2, 'b', thread: 's'),
          at(3, 'c', thread: 's'),
        ], hasOlder: true),
        all,
      );
      expect(tabs(state).keys, [null, 's']);
    });

    test('a first message that moves while it is sent keeps its lane', () {
      final lanes = open(9);
      final before = [
        at(1, 'x', key: 'k', delivery: Delivery.sending),
        at(2, 'b', thread: 'x'),
        at(3, 'c', thread: 'x'),
        at(4, 'd'),
      ];
      lanes.next(chat(before), all);
      final state = lanes.next(
        chat([
          at(4, 'd'),
          at(5, 's', key: 'k', delivery: Delivery.sent),
          at(2, 'b', thread: 's'),
          at(3, 'c', thread: 's'),
        ]),
        all,
      );
      expect(tabs(state), {null: 0, 's': 1});
      expect(lanes.current(threadOf('x')), threadOf('s'));
    });

    test('a name that changes twice is still found', () {
      final lanes = open(9);
      for (final id in ['x', 'y', 'z']) {
        lanes.next(
          chat([
            at(0, id, key: 'x', delivery: Delivery.sending),
            at(1, 'b', thread: id),
            at(2, 'c', thread: id),
          ]),
          all,
        );
      }
      expect(lanes.current(threadOf('x')), threadOf('z'));
      expect(lanes.current(threadOf('y')), threadOf('z'));
    });

    test('a new name that is known already takes over', () {
      final lanes = open(9);
      lanes.next(
        chat([
          at(0, 'x', delivery: Delivery.sending),
          at(1, 'b', thread: 'x'),
          at(2, 'c', thread: 'x'),
          at(3, 'd', thread: 's'),
        ]),
        all,
      );
      final state = lanes.next(
        chat([
          at(0, 's', key: 'x', delivery: Delivery.sent),
          at(1, 'b', thread: 's'),
          at(2, 'c', thread: 's'),
          at(3, 'd', thread: 's'),
        ]),
        all,
      );
      expect(tabs(state).keys, [null, 's']);
      expect(lanes.current(threadOf('x')), threadOf('s'));
    });

    test('a message that moves is drawn in its new place', () {
      final lanes = open(9);
      final messages = [
        at(0, 'a'),
        at(1, 'b', thread: 'a'),
        at(2, 'c', thread: 'a'),
        at(3, 'd'),
      ];
      lanes.next(chat(messages), all);
      final moved = [messages[0], messages[2], messages[3], messages[1]];
      final state = lanes.next(chat(moved), all);
      expect(
        [for (final m in state.shown.reversed) m.id],
        ['a', 'c', 'd', 'b'],
      );
      expect(drawn(state), drawn(open(9).next(chat(moved), all)));
    });

    test('a list that is wholly new is no older history', () {
      final lanes = open(9)..next(chat([at(0, 'q')]), all);
      final state = lanes.next(
        chat([at(1, 'a'), at(2, 'b', thread: 'a'), at(3, 'c', thread: 'a')]),
        all,
      );
      expect(tabs(state), {null: 0, 'a': 1});
    });
  });

  group('showing', () {
    final messages = [
      at(0, 'a'),
      at(1, 'b', thread: 'a'),
      at(2, 'm'),
      at(3, 'c', thread: 'a'),
      at(4, 'n'),
      at(5, 'd', thread: 'm'),
      at(6, 'e', thread: 'm'),
    ];

    test('only a thread keeps the message it answers', () {
      final lanes = open(9);
      final state = lanes.next(chat(messages), LaneFilter.only(threadOf('a')));
      expect(drawn(state), {
        'a': '1:(a) below node start',
        'b': '1:(a) above below node',
        'c': '1:(a) above below node',
      });
      expect(state.graphOf('a')!.own, threadOf('a'));
      expect(state.graphOf('m'), isNull);
      expect(state.graphOf('nobody'), isNull);
      expect(state.columns, [1]);
      expect([for (final t in state.open) t.isShown], [false, true, false]);
    });

    test('hidden lanes leave no gap, and all come back', () {
      final lanes = open(9);
      final before = drawn(lanes.next(chat(messages), all));
      final hidden = all.toggle(threadOf('a'), [mainLane, threadOf('a')]);
      final state = lanes.next(chat(messages), hidden);
      expect(state.columns, [0, 2]);
      expect(
        [for (final m in state.shown.reversed) m.id],
        [
          ...['a', 'm', 'n', 'd', 'e'],
        ],
      );
      final same = lanes.next(chat(messages), hidden);
      expect(same.shown, same.shown);
      expect(identical(same.shown, state.shown), isTrue);
      expect(drawn(lanes.next(chat(messages), all)), before);
    });

    test('the main lane has its tab while it is hidden, also alone', () {
      final lanes = open(9);
      final only = LaneFilter.only(threadOf('a'));
      final chats = messages.sublist(0, 5);
      lanes
        ..next(chat(chats), only)
        ..finish(threadOf('a'));
      final state = lanes.next(
        chat([...chats, at(6, 'z')], unread: {null: 1}),
        only,
      );
      expect(tabs(state), {null: 0});
      expect(state.open.single.unread, 1);
      expect(state.open.single.isShown, isFalse);
      expect([for (final m in state.shown) m.id], ['c', 'b', 'a']);
      expect(lanes.next(chat(chats), all).open, isEmpty);
    });

    test('a filter that would show nothing shows all', () {
      final state = open(9)
          .next(chat(messages), LaneFilter.only(threadOf('q')));
      expect(state.filter, all);
      expect(state.shown, hasLength(messages.length));
    });

    test('an older state cannot be asked for a row', () {
      final lanes = open(9);
      final old = lanes.next(chat(messages), all);
      lanes.next(chat(messages), all);
      expect(() => old.graphOf('a'), throwsA(isA<AssertionError>()));
    });

    test('tabs are equal if they look the same', () {
      final a = open(9).next(chat(messages), all).open;
      final b = open(9).next(chat(messages), all).open;
      expect(a, b);
      expect({...a, ...b}, hasLength(a.length));
      final c = open(9).next(chat(messages, unread: {'a': 1}), all).open;
      expect(c[1] == a[1], isFalse);
    });
  });
}
