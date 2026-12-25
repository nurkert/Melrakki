// SPDX-License-Identifier: AGPL-3.0-or-later
// T4: does a held message stay while rows go and come? Prints what it measured.
import 'dart:math';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:holding_prototype/talk.dart';

const _changes = 500;

/// The layouts, and the phone also with the other way of scrolling.
const _layouts = {
  'desktop, macOS': (Size(920, 900), 2.0, TargetPlatform.macOS, 90.0),
  'desktop, Linux': (Size(920, 900), 1.0, TargetPlatform.linux, 90.0),
  'phone, iOS': (Size(390, 844), 3.0, TargetPlatform.iOS, 120.0),
  'phone, Android': (Size(412, 915), 2.625, TargetPlatform.android, 120.0),
};

/// One list of the app with what a test needs to know about it.
class _View {
  _View(this.talk, this.size, this.edge) : ids = talk.ids;

  final Talk talk;
  final Size size;
  final double edge;
  final key = GlobalKey();
  final controller = AppTimelineController();
  late StateSetter update;

  /// The control keeps these while the talk changes.
  List<String> ids;

  Widget build(String? startAt) => SizedBox.fromSize(
    key: key,
    size: size,
    child: StatefulBuilder(
      builder: (context, setState) {
        update = setState;
        return AppTimelineView(
          ids: ids,
          startAt: startAt,
          controller: controller,
          toNewestLabel: (n) => '$n',
          topPadding: edge,
          bottomPadding: edge,
          itemBuilder: (_, i) => talk.row(i),
        );
      },
    ),
  );

  ScrollPosition get position =>
      Scrollable.of(key.currentContext!.findDescendant<SliverList>()!).position;

  RenderBox get box => key.currentContext!.findRenderObject()! as RenderBox;

  /// Where the bubble begins, or null if it is not built.
  double? topOf(String id) {
    final item = controller.contextOf(id);
    if (item == null) return null;
    return bubbleIn(item)!.localToGlobal(Offset.zero, ancestor: box).dy;
  }

  Rect? rowOf(String id) {
    final row = controller.contextOf(id)?.findRenderObject() as RenderBox?;
    if (row == null) return null;
    return row.localToGlobal(Offset.zero, ancestor: box) & row.size;
  }

  /// Worked out here again, not asked from the view.
  List<String> nearestToMiddle() {
    final near = [
      for (final id in ids)
        if (rowOf(id) case final place?)
          if (place.bottom > edge && place.top < size.height - edge)
            (id, place),
    ];
    final middle = size.height / 2;
    double away(Rect r) => max(0, max(r.top - middle, middle - r.bottom));
    near.sort((a, b) => away(a.$2).compareTo(away(b.$2)));
    return [for (final (id, _) in near) id];
  }
}

extension on BuildContext {
  BuildContext? findDescendant<T extends Widget>() {
    BuildContext? found;
    void visit(Element e) {
      if (found != null) return;
      if (e.widget is T) {
        found = e;
      } else {
        e.visitChildElements(visit);
      }
    }

    visitChildElements(visit);
    return found;
  }
}

Future<void> _pump(WidgetTester tester, List<Widget> views) =>
    tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        builder: (_, _) => AppTheme(
          child: Align(
            alignment: Alignment.topLeft,
            child: Row(mainAxisSize: MainAxisSize.min, children: views),
          ),
        ),
      ),
    );

class _Tally {
  int held = 0, nothingLeft = 0, apart = 0, moved = 0, lost = 0, stopped = 0;
  double most = 0;

  /// In a fling: in the frame of the change, and the most that one frame adds.
  double atOnce = 0, inOneFrame = 0;
  final kinds = <String, int>{};

  void count(String kind) => kinds[kind] = (kinds[kind] ?? 0) + 1;

  @override
  String toString() =>
      '$held held, $moved moved by over 0.001 px, most '
      '${most.toStringAsFixed(6)} px, $lost out of the list; '
      '$nothingLeft without a visible message that stays, '
      '$apart with too few rows to fill the view, $stopped flings ended by '
      'that; $kinds';
}

void main() {
  for (final MapEntry(key: name, value: layout) in _layouts.entries) {
    final (size, ratio, platform, edge) = layout;

    void prepare(WidgetTester tester, int views) {
      tester.view
        ..devicePixelRatio = ratio
        ..physicalSize = Size(size.width * views, size.height) * ratio;
      addTearDown(tester.view.reset);
    }

    Future<_Tally> atRest(WidgetTester tester, {required bool holds}) async {
      prepare(tester, 1);
      final tally = _Tally();
      for (var seed = 0; tally.held < _changes; seed++) {
        final random = Random(seed);
        final talk = Talk(random, Shape.values[seed % Shape.values.length]);
        final view = _View(talk, size, edge);
        await _pump(tester, [view.build(null)]);
        for (var i = 0; i < 20 && tally.held < _changes; i++) {
          // Somewhere, also at both ends and between whole pixels.
          if (view.ids.isNotEmpty && random.nextInt(4) > 0) {
            view.controller.show(view.ids[random.nextInt(view.ids.length)]);
            await tester.pumpAndSettle();
            final position = view.position;
            position.jumpTo(
              (position.pixels + random.nextDouble() * 400 - 200).clamp(
                position.minScrollExtent,
                position.maxScrollExtent,
              ),
            );
            await tester.pumpAndSettle();
          }
          final near = view.nearestToMiddle();
          final before = {for (final id in near) id: view.topOf(id)!};
          final kind = talk.change();
          final left = talk.ids.toSet();
          final held = near.where(left.contains).firstOrNull;
          view.update(() {
            if (holds) view.controller.hold(part: bubbleIn);
            view.ids = talk.ids;
          });
          var most = 0.0;
          var isLost = false;
          void look() {
            if (held == null) return;
            final now = view.topOf(held);
            if (now == null) {
              isLost = true;
            } else {
              most = max(most, (now - before[held]!).abs());
            }
          }

          for (var frame = 0; frame < 12; frame++) {
            await tester.pump(const Duration(microseconds: 8333));
            look();
          }
          await tester.pumpAndSettle();
          look();
          expect(tester.takeException(), isNull);
          if (held == null) {
            tally.nothingLeft++;
            continue;
          }
          tally
            ..held += 1
            ..count(kind)
            ..most = max(tally.most, most);
          if (isLost) tally.lost++;
          if (most > 0.001) tally.moved++;
          if (view.position.outOfRange) tally.apart++;
        }
      }
      return tally;
    }

    testWidgets('at rest: $name', (tester) async {
      final tally = await atRest(tester, holds: true);
      debugPrint('REST $name: $tally');
      expect(tally.held, _changes);
      expect(tally.lost, 0);
      expect(tally.most, lessThan(0.001));
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets('at rest, as the view does today: $name', (tester) async {
      final tally = await atRest(tester, holds: false);
      debugPrint('TODAY $name: $tally');
      expect(tally.moved, greaterThan(0), reason: 'the check sees movement');
    }, variant: TargetPlatformVariant.only(platform));

    Future<_Tally> inFling(WidgetTester tester, {required bool holds}) async {
      // The same fling runs beside it in a list that does not change.
      prepare(tester, 2);
      final tally = _Tally();
      var slowest = double.infinity, fastest = 0.0, frames = 0;
      for (var seed = 1000; tally.held < _changes; seed++) {
        final random = Random(seed);
        final talk = Talk(random, Shape.values[seed % 4]);
        for (var i = random.nextInt(3); i > 0; i--) {
          talk.change();
        }
        if (talk.ids.length < 30) continue;
        final control = Talk(Random(seed), Shape.values[seed % 4]);
        final view = _View(talk, size, edge);
        final still = _View(control, size, edge);
        // The control shows the same rows and never changes.
        control
          ..shown = talk.shown
          ..ids = talk.ids;
        still.ids = talk.ids;
        final start = talk.ids[random.nextInt(talk.ids.length)];
        await _pump(tester, [view.build(start), still.build(start)]);
        await tester.pump();
        final frame = Duration(microseconds: random.nextBool() ? 8333 : 16667);
        // Two real fingers with the same way and the same times.
        final down = random.nextBool() ? 1 : -1;
        final step = down * (4 + random.nextDouble() * 46);
        final middle = size.center(Offset.zero);
        final fingers = [
          await tester.startGesture(middle, pointer: 1),
          await tester.startGesture(middle + Offset(size.width, 0), pointer: 2),
        ];
        var time = Duration.zero;
        for (var i = 0; i < 6; i++) {
          time += const Duration(milliseconds: 8);
          for (final finger in fingers) {
            await finger.moveBy(Offset(0, step), timeStamp: time);
          }
          await tester.pump(const Duration(milliseconds: 8));
        }
        for (final finger in fingers) {
          await finger.up(timeStamp: time);
        }
        for (var i = 1 + random.nextInt(30); i > 0; i--) {
          await tester.pump(frame);
        }
        final last = still.position.pixels;
        await tester.pump(frame);
        final pace = (still.position.pixels - last).abs();
        final near = view.nearestToMiddle();
        // Only where a fling is really going on, away from the ends.
        if (pace < 0.5 ||
            view.position.outOfRange ||
            view.position.pixels != still.position.pixels ||
            near.isEmpty) {
          await tester.pumpAndSettle();
          continue;
        }
        final before = {for (final id in near) id: view.topOf(id)!};
        final from = still.position.pixels;
        final kind = talk.change();
        final held = near.where(talk.ids.toSet().contains).firstOrNull;
        view.update(() {
          if (holds) view.controller.hold(part: bubbleIn);
          view.ids = talk.ids;
        });
        if (held == null) tally.nothingLeft++;
        var most = 0.0;
        var atEnd = false;
        var before2 = 0.0;
        var isLost = false;
        for (var i = 0; i < 40 && held != null; i++) {
          final (was, other) = (view.topOf(held), still.position.pixels);
          await tester.pump(frame);
          final now = view.topOf(held);
          final wanted = before[held]! + still.position.pixels - from;
          if (now == null) {
            // Scrolled far out of the view, or thrown out of it.
            if (wanted > 0 && wanted < size.height) isLost = true;
            break;
          }
          final position = view.position;
          atEnd |=
              position.pixels <= position.minScrollExtent ||
              position.pixels >= position.maxScrollExtent;
          final beside = still.position;
          if (beside.pixels <= beside.minScrollExtent ||
              beside.pixels >= beside.maxScrollExtent) {
            break; // The one beside it is at its end.
          }
          if (atEnd) {
            // No rows are left to scroll through. It may stop, not jump: in
            // one frame it moves by no more than the fling does.
            if (was != null && i == 0) {
              final moved = now - was;
              final flung = still.position.pixels - other;
              most = max(most, _beyond(moved, flung));
            }
            break;
          }
          final off = now - wanted;
          most = max(most, off.abs());
          if (i == 0) tally.atOnce = max(tally.atOnce, off.abs());
          tally.inOneFrame = max(tally.inOneFrame, (off - before2).abs());
          before2 = off;
          frames++;
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (held == null) continue;
        final speed = pace / frame.inMicroseconds * 1e6;
        slowest = min(slowest, speed);
        fastest = max(fastest, speed);
        tally
          ..held += 1
          ..count(kind)
          ..most = max(tally.most, most);
        if (atEnd) tally.stopped++;
        if (isLost) tally.lost++;
        if (most > 0.001) tally.moved++;
      }
      debugPrint(
        '${holds ? 'FLING' : 'FLING TODAY'} $name: $tally; ${slowest.round()} to ${fastest.round()} px/s, '
        '$frames frames compared; in the frame of the change at most '
        '${tally.atOnce.toStringAsFixed(6)} px, added in one frame at most '
        '${tally.inOneFrame.toStringAsFixed(6)} px',
      );
      return tally;
    }

    testWidgets('in a fling: $name', (tester) async {
      final tally = await inFling(tester, holds: true);
      expect(tally.lost, 0);
      expect(tally.most, lessThanOrEqualTo(1));
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets('in a fling, as the view does today: $name', (tester) async {
      final tally = await inFling(tester, holds: false);
      expect(tally.moved, greaterThan(0), reason: 'the check sees movement');
      expect(tally.lost, greaterThan(0), reason: 'the check sees a loss');
    }, variant: TargetPlatformVariant.only(platform));
  }
}

/// How far [moved] goes beyond the way from 0 to [flung].
double _beyond(double moved, double flung) =>
    max(0, max(moved - max(0, flung), min(0, flung) - moved)).toDouble();
