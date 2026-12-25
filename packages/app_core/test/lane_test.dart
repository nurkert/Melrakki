// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('the names of the kinds are stored and never change', () {
    expect(LaneKind.values.map((k) => k.name), [
      ...['main', 'service', 'thread', 'sender', 'topic', 'order'],
    ]);
  });

  test('lanes, notes and rows are equal if all they say is', () {
    const thread = LaneId(LaneKind.thread, 'a');
    expect(thread, isNot(const LaneId(LaneKind.topic, 'a')));
    expect(thread, isNot(const LaneId(LaneKind.thread, 'b')));
    expect(thread.isMain, isFalse);
    expect(const LaneId.main().isMain, isTrue);

    final notes = {
      const LaneNote(thread),
      const LaneNote(thread, column: 1),
      const LaneNote(thread, finishedAfter: 'm'),
      const LaneNote(LaneId.main()),
    };
    expect(notes, hasLength(4));
    expect(notes, contains(LaneNote(thread, column: [1].single)));

    RowLane row({
      LaneId? lane = thread,
      int column = 1,
      bool above = false,
      bool below = false,
      bool isNode = false,
      bool isStart = false,
      bool isEnd = false,
      int? forkFrom,
      int? mergeInto,
    }) => RowLane(
      lane: lane,
      column: column,
      above: above,
      below: below,
      isNode: isNode,
      isStart: isStart,
      isEnd: isEnd,
      forkFrom: forkFrom,
      mergeInto: mergeInto,
    );
    final rows = [
      row(),
      row(lane: null),
      row(column: 2),
      row(above: true),
      row(below: true),
      row(isNode: true),
      row(isStart: true),
      row(isEnd: true),
      row(forkFrom: 0),
      row(mergeInto: 0),
    ];
    expect(rows.toSet(), hasLength(rows.length));
    expect({for (final r in rows) '$r'}, hasLength(rows.length));
    expect(rows.first, row());

    final graph = RowGraph([row()], own: thread);
    expect(graph, RowGraph([row()], own: thread));
    expect(graph.hashCode, RowGraph([row()], own: thread).hashCode);
    expect(graph, isNot(RowGraph([row()], own: const LaneId.main())));
    expect(graph, isNot(RowGraph([row(), row()], own: thread)));
    expect('$graph', 'thread(a): 1:thread(a)');
    expect(graph.lanes.clear, throwsUnsupportedError);
    expect('${const LaneNote(thread, column: 1)}', contains('thread(a), 1'));
  });
}
