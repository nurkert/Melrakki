// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/chat_screen.dart';
import 'package:graphics_prototype/src/glass/glass_surface.dart';
import 'package:graphics_prototype/src/lanes/lane_row.dart';
import 'package:graphics_prototype/src/lanes/model.dart';
import 'package:graphics_prototype/src/lanes/timeline.dart';
import 'package:graphics_prototype/src/sample.dart';

import 'support/seams.dart';

class Chat {
  Chat(this.tester, {int count = 2000, this.live = 200})
    : sample = SampleChat(count) {
    sample.messages.skip(count - live).forEach(timeline.insert);
    loaded = count - live;
  }

  final WidgetTester tester;
  final int live;
  final SampleChat sample;
  final timeline = Timeline(maxColumns: 4, trunk: SampleChat.trunk.id);
  late int loaded;
  final screen = GlobalKey<ChatScreenState>();

  Future<void> pump({bool paging = true, bool glass = true}) async {
    tester.view
      ..physicalSize = const Size(1440, 900) * 2
      ..devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery.fromView(
          view: tester.view,
          child: RepaintBoundary(
            child: ChatScreen(
              key: screen,
              timeline: timeline,
              glass: GlassLevel.solid,
              showGlass: glass,
              loadOlder: paging ? older : null,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<List<Message>> older() async {
    final from = max(0, loaded - 100);
    final page = sample.messages.sublist(from, loaded);
    loaded = from;
    return page;
  }

  ScrollPosition get position =>
      screen.currentState!.list.currentState!.controller.position;

  /// Upper edges of the visible messages.
  Map<String, double> tops() => {
    for (final row in screen.currentState!.rows.all)
      if (!row.isGap) row.id: row.localToGlobal(Offset.zero).dy,
  }..removeWhere((_, y) => y < 0 || y > 900);

  Message late_(int index, String id) {
    final before = timeline.items[index].message;
    final lane = before.lane;
    return sample.message(id, before.key.justAfter(id), lane);
  }
}

void main() {
  testWidgets('opens at the newest row, directly above the lane ends', (
    tester,
  ) async {
    final chat = Chat(tester);
    await chat.pump();
    expect(chat.position.extentAfter, 0);
    expect(chat.tops(), contains(chat.timeline.items.last.id));
  });

  testWidgets('paging through the whole history never moves a visible row', (
    tester,
  ) async {
    final chat = Chat(tester);
    await chat.pump();
    var steps = 0;
    while (chat.position.extentBefore > 0 && steps++ < 2000) {
      final before = chat.tops();
      final pixels = chat.position.pixels;
      chat.position.jumpTo(
        max(chat.position.minScrollExtent, chat.position.pixels - 300),
      );
      await tester.pump();
      // Offsets may be measured from a new anchor, so a step is what the rows
      // moved. It must be the same for all of them.
      final after = chat.tops();
      final common = before.keys.where(after.containsKey);
      final moved = {
        for (final id in common) (after[id]! - before[id]!).toStringAsFixed(3),
      };
      expect(moved.length, lessThanOrEqualTo(1), reason: 'at $pixels');
      if (moved.isNotEmpty) {
        expect(double.parse(moved.single), lessThanOrEqualTo(300.001));
      }
    }
    expect(chat.loaded, 0);
    expect(chat.position.extentBefore, 0);
  });

  testWidgets('late messages anywhere leave the reading position alone', (
    tester,
  ) async {
    final chat = Chat(tester, count: 1500, live: 1500);
    await chat.pump(paging: false);
    final random = Random(3);
    for (var i = 0; i < 300; i++) {
      if (i % 10 == 0) {
        final any = chat.timeline.items[random.nextInt(1500)];
        chat.screen.currentState!.list.currentState!.jumpTo(any);
        await tester.pump();
      }
      final before = chat.tops();
      final index = random.nextInt(chat.timeline.items.length);
      chat.screen.currentState!.insert(chat.late_(index, 'late$i'));
      await tester.pump();
      final after = chat.tops();
      final lowest = before.entries.reduce((a, b) => a.value > b.value ? a : b);
      expect(after[lowest.key], closeTo(lowest.value, .001), reason: 'late$i');
      final others = before.keys.where((id) => after[id] != null);
      final moved = others.where(
        (id) => (after[id]! - before[id]!).abs() > .001,
      );
      // Only a message that lands between visible rows may move those above.
      if (!after.containsKey('late$i')) {
        final gapGone = before.length > after.length;
        expect(moved.isEmpty || gapGone, isTrue, reason: 'late$i: $moved');
      }
    }
  });

  testWidgets('a fling goes on at the same speed when a late message arrives', (
    tester,
  ) async {
    final chat = Chat(tester, count: 1500, live: 1500);
    await chat.pump(paging: false);
    final list = chat.screen.currentState!.list.currentState!;
    list.jumpTo(chat.timeline.items[900]);
    await tester.pump();
    await tester.fling(find.byType(ChatScreen), const Offset(0, 600), 6000);
    const frame = Duration(milliseconds: 8);
    await tester.pump(frame);
    double? last;
    var checked = 0;
    for (var i = 0; i < 60; i++) {
      final before = chat.tops();
      if (i % 5 == 4) {
        // Just below the view, on the way back to the anchor.
        final lowest = before.keys.map(chat.timeline.indexOfId).reduce(max);
        chat.screen.currentState!.insert(chat.late_(lowest + 2, 'late$i'));
      }
      await tester.pump(frame);
      final after = chat.tops();
      final id = before.keys.where(after.containsKey).first;
      final step = after[id]! - before[id]!;
      if (last != null) {
        expect(step, greaterThan(0));
        expect(step, closeTo(last, last * .15 + .5), reason: 'frame $i');
        checked++;
      }
      last = step;
    }
    expect(checked, greaterThan(50));
  });

  testWidgets('scrolling, paging and late messages in the same frame add up', (
    tester,
  ) async {
    final chat = Chat(tester, count: 500, live: 200);
    await chat.pump();
    final random = Random(4);
    for (var i = 0; i < 2000 && chat.position.extentBefore > 100; i++) {
      final before = chat.tops();
      chat.position.jumpTo(chat.position.pixels - 60);
      if (i % 3 == 0) {
        final shown = chat.timeline.indexOfId(before.keys.first);
        final index = shown + random.nextInt(80) - 40;
        final last = chat.timeline.items.length - 1;
        chat.screen.currentState!.insert(
          chat.late_(index.clamp(0, last), 'late$i'),
        );
      }
      await tester.pump();
      final after = chat.tops();
      final stayed = before.keys.where(after.containsKey);
      final id = stayed.reduce((a, b) => before[a]! > before[b]! ? a : b);
      expect(after[id]! - before[id]!, closeTo(60, .001), reason: 'step $i');
    }
    expect(chat.loaded, 0);
  });

  testWidgets('jumping across the chat lays out only the rows it shows', (
    tester,
  ) async {
    final chat = Chat(tester, count: 10000, live: 10000);
    await chat.pump(paging: false);
    final target = chat.timeline.items[1234];
    RenderLaneRow.layouts = 0;
    chat.screen.currentState!.list.currentState!.jumpTo(target);
    await tester.pump();
    expect(chat.tops(), contains(target.id));
    expect(RenderLaneRow.layouts, lessThan(80));
  });

  testWidgets('selecting, isolating, growing and sending never lay out', (
    tester,
  ) async {
    final chat = Chat(tester);
    await chat.pump(glass: false);
    final motion = chat.screen.currentState!.motion;
    final lanes = chat.timeline.lanes.open.map((s) => s.lane.id).toList();
    RenderLaneRow.layouts = 0;
    motion.grow();
    motion.send(lanes.first, chat.timeline.items.last.id);
    motion.select(lanes[1]);
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    motion.select(lanes[1]);
    await tester.pumpAndSettle();
    expect(motion.opacity(lanes.first), closeTo(.2, .001));
    expect(RenderLaneRow.layouts, 0);
  });

  testWidgets('no seam between rows at fractional scroll offsets', (
    tester,
  ) async {
    final chat = Chat(tester);
    await chat.pump(glass: false);
    for (final offset in [0.0, .13, .25, .37, .5, .77]) {
      chat.position.jumpTo(chat.position.pixels - 400 - offset);
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      final rows = chat.screen.currentState!.rows.all;
      final result = await tester.runAsync(
        () async => findSeams(await boundary.toImage(pixelRatio: 2), 2, rows),
      );
      expect(result!.checked, greaterThan(2));
      expect(result.seams, isEmpty, reason: 'offset $offset');
    }
  });
}
