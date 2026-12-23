// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphics_prototype/src/chat_screen.dart';
import 'package:graphics_prototype/src/glass/glass_surface.dart';
import 'package:graphics_prototype/src/lanes/lane_geometry.dart';
import 'package:graphics_prototype/src/lanes/model.dart';
import 'package:graphics_prototype/src/lanes/timeline.dart';
import 'package:graphics_prototype/src/sample.dart';
import 'package:graphics_prototype/src/tokens.dart';

import '../test/support/seams.dart';
import 'support.dart';

const rowCount = 10000;
const run = Duration(seconds: int.fromEnvironment('SECONDS', defaultValue: 10));

class Session {
  Session({int live = rowCount}) : loaded = rowCount - live {
    sample.messages.skip(loaded).forEach(timeline.insert);
  }

  final sample = SampleChat(rowCount);
  final timeline = Timeline(maxColumns: 4, trunk: SampleChat.trunk.id);
  final random = Random(5);
  int loaded;
  int added = 0;
  int jumps = 0, checks = 0;
  double largestJump = 0;
  final List<String> firstJumps = [];

  Future<List<Message>> older() async {
    final from = max(0, loaded - 200);
    final page = sample.messages.sublist(from, loaded);
    loaded = from;
    return page;
  }

  Future<void> show(
    WidgetTester tester, {
    bool graph = true,
    Tokens tokens = Tokens.light,
    GlassLevel glass = GlassLevel.solid,
    double? phoneWidth,
  }) async {
    screenKey = GlobalKey();
    await tester.pumpWidget(
      host(
        _phone(
          phoneWidth,
          ChatScreen(
            key: screenKey,
            timeline: timeline,
            loadOlder: loaded > 0 ? older : null,
            showGraph: graph,
            tokens: tokens,
            glass: glass,
            geometry: phoneWidth == null
                ? const LaneGeometry.desktop()
                : const LaneGeometry.phone(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  static Widget _phone(double? width, Widget screen) => width == null
      ? screen
      : Align(
          alignment: Alignment.centerLeft,
          child: SizedBox(width: width, child: screen),
        );

  /// A message that arrives late, at most [reach] rows from what is shown.
  void insertLate(int reach) {
    final shown = _tops().keys.map(timeline.indexOfId).toList()..sort();
    final middle = shown[shown.length ~/ 2];
    final index = (middle + random.nextInt(2 * reach) - reach).clamp(
      0,
      timeline.items.length - 1,
    );
    final before = timeline.items[index].message;
    final id = 'late${added++}';
    screenKey.currentState!.insert(
      sample.message(id, before.key.justAfter(id), before.lane),
    );
  }

  Map<String, double> _tops() {
    final tops = {
      for (final row in screenKey.currentState!.rows.all)
        if (!row.isGap && row.attached)
          row.id: row.localToGlobal(Offset.zero).dy,
    };
    return tops..removeWhere((_, y) => y < 0 || y > 900);
  }

  Map<String, double> _last = {};

  /// Compares where the lowest row that stayed visible is with where the
  /// scrolling alone would have put it.
  void check(double scrolled) {
    final now = _tops();
    final stayed = _last.keys.where(now.containsKey);
    if (stayed.isNotEmpty) {
      final id = stayed.reduce((a, b) => _last[a]! > _last[b]! ? a : b);
      final error = (now[id]! - _last[id]! - scrolled).abs();
      checks++;
      if (error > .01) {
        jumps++;
        if (firstJumps.length < 5) {
          firstJumps.add('$id by $error, ${position.pixels}, loaded $loaded');
        }
      }
      largestJump = max(largestJump, error);
    }
    _last = now;
  }

  Map<String, Object> get stability => {
    'rows': timeline.items.length,
    'lateMessages': added,
    'framesChecked': checks,
    'jumps': jumps,
    'largestJumpPx': largestJump,
    if (jumps > 0) 'firstJumps': firstJumps,
  };
}

void main() {
  final binding = initialize();
  final report = binding.reportData = <String, dynamic>{};

  testWidgets('steady scrolling through all rows, with and without graph', (
    tester,
  ) async {
    for (final round in [1, 2]) {
      for (final graph in [true, false]) {
        final session = Session();
        await session.show(tester, graph: graph);
        report['steady 3000 px/s, graph $graph, round $round'] = await measure(
          run,
          (dt) => position.jumpTo(position.pixels - 3000 * dt),
        );
      }
    }
  });

  testWidgets('paging and late messages while scrolling', (tester) async {
    final session = Session(live: 200);
    await session.show(tester);
    var sinceLate = 0.0, scrolled = 0.0;
    final frames = await measure(run * 2, (dt) {
      scrolled = 4000 * dt;
      position.jumpTo(position.pixels - scrolled);
      sinceLate += dt;
      if (sinceLate > .1) {
        sinceLate = 0;
        session.insertLate(40);
      }
    }, settled: () => session.check(scrolled));
    report['paging and 10 late messages/s at 4000 px/s'] = {
      ...frames,
      ...session.stability,
    };
    expect(session.jumps, 0);
  });

  testWidgets('late messages while reading', (tester) async {
    final session = Session();
    await session.show(tester);
    final list = screenKey.currentState!.list.currentState!;
    list.jumpTo(session.timeline.items[5000]);
    await tester.pump();
    var sinceLate = 0.0;
    final frames = await measure(run, (dt) {
      sinceLate += dt;
      if (sinceLate > .1) {
        sinceLate = 0;
        session.insertLate(40);
      }
    }, settled: () => session.check(0));
    report['10 late messages/s at rest'] = {...frames, ...session.stability};
    expect(session.jumps, 0);
  });

  testWidgets('flings by touch', (tester) async {
    final session = Session();
    await session.show(tester);
    var running = true;
    final frames = measure(run, (_) {});
    Future<void> fling() async {
      var up = 0;
      while (running) {
        final dy = up++ % 4 == 3 ? -500.0 : 500.0;
        await tester.flingFrom(const Offset(700, 400), Offset(0, dy), 7000);
        await tester.pump(const Duration(milliseconds: 700));
      }
    }

    final flinging = fling();
    report['flings'] = await frames;
    running = false;
    await flinging;
  });

  testWidgets('lanes in motion: grow, select, isolate, send', (tester) async {
    final session = Session();
    await session.show(tester);
    final motion = screenKey.currentState!.motion;
    final lanes = [for (final s in session.timeline.lanes.open) s.lane.id];
    var time = 0.0, next = 0;
    report['motion'] = await measure(run, (dt) {
      time += dt;
      if (time < next * .7) return;
      switch (next++ % 5) {
        case 0:
          motion.grow();
        case 1:
          motion.select(lanes[next ~/ 5 % lanes.length]);
        case 2:
          motion.select(motion.selected!);
        case 3:
          motion.select(motion.selected!);
        case 4:
          motion.send(lanes.first, session.timeline.items.last.id);
      }
    });
  });

  testWidgets('no seam on the real renderer', (tester) async {
    final session = Session();
    await session.show(tester);
    final list = screenKey.currentState!.list.currentState!;
    final random = Random(9);
    var seams = 0, images = 0, borders = 0;
    for (var i = 0; i < 100; i++) {
      list.jumpTo(session.timeline.items[random.nextInt(rowCount)]);
      position.jumpTo(position.pixels + random.nextDouble());
      await tester.pump();
      final image = await capture();
      final result = await findSeams(
        image,
        tester.view.devicePixelRatio,
        screenKey.currentState!.rows.all,
      );
      images++;
      borders += result.checked;
      if (result.seams.isNotEmpty) {
        if (seams == 0) report['seam.png'] = await png(image);
        seams += result.seams.length;
      }
      if (i < 3) report['lanes-$i.png'] = await png(image);
    }
    report['seams'] = {'images': images, 'borders': borders, 'seams': seams};
    list.jumpTo(session.timeline.items.last);
    await tester.pump();
    await list.toBottom();
    await tester.pump();
    report['lanes-end-light.png'] = await png(await capture());
    await session.show(tester, tokens: Tokens.dark);
    report['lanes-end-dark.png'] = await png(await capture());
    await session.show(tester, phoneWidth: 390);
    report['lanes-end-phone.png'] = await png(await capture());
    expect(seams, 0);
  });
}
