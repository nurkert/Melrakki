// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show SemanticsAction, SemanticsActionEvent;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const frame = Duration(milliseconds: 16);

final class CountedHaptics implements AppHaptics {
  int marks = 0;

  @override
  void mark() => marks++;
}

/// Pages 'one', 'two' and so on, as many as [open].
class Pages extends StatefulWidget {
  const Pages({super.key, this.open = 2, this.content});

  final int open;

  /// Replaces what a page contains.
  final Widget? Function(int page)? content;

  @override
  State<Pages> createState() => PagesState();
}

class PagesState extends State<Pages> {
  late int open = widget.open;
  int backs = 0;
  bool isBusy = false;

  /// Whether the page goes when it is asked to.
  bool obeys = true;

  void show(int pages) => setState(() => open = pages);
  void work(bool value) => setState(() => isBusy = value);

  @override
  Widget build(BuildContext context) => AppPageStack(
    onBack: isBusy
        ? null
        : () {
            backs++;
            if (obeys) setState(() => open--);
          },
    pages: [
      for (var i = 0; i < open; i++)
        KeyedSubtree(
          key: ValueKey(i),
          child:
              widget.content?.call(i) ??
              Center(child: Text(const ['one', 'two', 'three'][i])),
        ),
    ],
  );
}

void main() {
  const phone = Size(400, 800);
  late CountedHaptics haptics;
  late ActionRegistry registry;

  Future<PagesState> pump(
    WidgetTester tester, {
    int open = 2,
    TextDirection direction = TextDirection.ltr,
    AppearanceSettings settings = const AppearanceSettings(),
    Widget? Function(int page)? content,
  }) async {
    haptics = CountedHaptics();
    registry = ActionRegistry();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = phone;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
        builder: (_, _) => AppTheme(
          settings: settings,
          child: Directionality(
            textDirection: direction,
            child: AppHapticsScope(
              haptics: haptics,
              child: ActionScope(
                registry: registry,
                keymap: Keymap.defaults,
                child: AppStage(
                  child: Pages(open: open, content: content),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state(find.byType(Pages));
  }

  /// How far the middle of a text is from the middle of the screen.
  double shift(WidgetTester tester, String text) =>
      tester.getCenter(find.text(text)).dx - phone.width / 2;

  /// Moves [finger] by [by] in steps of one frame.
  Future<void> move(
    WidgetTester tester,
    TestGesture finger,
    Offset by, {
    int frames = 10,
  }) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(frame);
      await finger.moveBy(by / frames.toDouble(), timeStamp: _clock += frame);
    }
    await tester.pump();
  }

  /// Rests long enough that the movement before does not count.
  Future<void> rest(WidgetTester tester, TestGesture finger) async {
    await tester.pump(const Duration(milliseconds: 200));
    _clock += const Duration(milliseconds: 200);
    await finger.moveBy(Offset.zero, timeStamp: _clock);
  }

  Future<void> up(TestGesture finger) => finger.up(timeStamp: _clock);

  group('swipe back', () {
    testWidgets('follows the finger one to one, with the page below', (
      tester,
    ) async {
      final pages = await pump(tester);
      expect(find.text('one'), findsNothing);
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(11, 0));
      final start = shift(tester, 'two');
      final below = shift(tester, 'one');
      expect(below, lessThan(0));
      await move(tester, finger, const Offset(100, 0));
      expect(shift(tester, 'two') - start, moreOrLessEquals(100));
      await move(tester, finger, const Offset(-60, 0));
      expect(shift(tester, 'two') - start, moreOrLessEquals(40));
      // The one below comes along, more slowly.
      expect(shift(tester, 'one') - below, moreOrLessEquals(40 * 0.3));
      expect(pages.backs, 0);
      await finger.cancel();
      await tester.pumpAndSettle();
    });

    testWidgets('slow: half of the way decides', (tester) async {
      final pages = await pump(tester);
      for (final (distance, backs) in [(180.0, 0), (230.0, 1)]) {
        final finger = await tester.startGesture(const Offset(5, 400));
        await move(tester, finger, Offset(distance, 0), frames: 60);
        await rest(tester, finger);
        await up(finger);
        await tester.pumpAndSettle();
        expect(pages.backs, backs, reason: '$distance');
      }
      expect(find.text('two'), findsNothing);
      expect(shift(tester, 'one'), 0);
    });

    testWidgets('fast: a short flick is enough', (tester) async {
      final pages = await pump(tester);
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(90, 0), frames: 5);
      await up(finger);
      await tester.pump(frame);
      final before = shift(tester, 'two');
      await tester.pump(frame);
      // It goes on with the speed of the finger, about 18 in each frame.
      expect(shift(tester, 'two') - before, greaterThan(12));
      await tester.pumpAndSettle();
      expect(pages.backs, 1);
    });

    testWidgets('reversed: the last movement counts, not the place', (
      tester,
    ) async {
      final pages = await pump(tester);
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(320, 0));
      await move(tester, finger, const Offset(-80, 0), frames: 5);
      expect(shift(tester, 'two'), greaterThan(phone.width / 2));
      await up(finger);
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
      expect(shift(tester, 'two'), 0);
    });

    testWidgets('cancelled by the system: nothing happens', (tester) async {
      final pages = await pump(tester);
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(350, 0));
      await finger.cancel(timeStamp: _clock);
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
      expect(shift(tester, 'two'), 0);
      expect(find.text('one'), findsNothing);
    });

    testWidgets('can be caught again on its way out', (tester) async {
      final pages = await pump(tester);
      final first = await tester.startGesture(const Offset(5, 400));
      await move(tester, first, const Offset(230, 0), frames: 30);
      await rest(tester, first);
      await up(first);
      await tester.pump(frame);
      await tester.pump(frame * 3);
      final place = shift(tester, 'two');
      expect(place, inExclusiveRange(220, 400));
      // Anywhere on the page, not only at the edge.
      final second = await tester.startGesture(const Offset(390, 300));
      await tester.pump(frame * 5);
      final held = shift(tester, 'two');
      await tester.pump(frame * 5);
      expect(shift(tester, 'two'), held, reason: 'stands still in the hand');
      await move(tester, second, const Offset(-100, 0));
      expect(shift(tester, 'two') - held, moreOrLessEquals(-100));
      await move(tester, second, const Offset(-100, 0));
      await rest(tester, second);
      await up(second);
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
      expect(shift(tester, 'two'), 0);
    });

    testWidgets('a second finger changes nothing', (tester) async {
      var taps = 0;
      final pages = await pump(
        tester,
        content: (i) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => taps++,
          child: Center(child: Text(['one', 'two'][i])),
        ),
      );
      final first = await tester.startGesture(const Offset(5, 400));
      await move(tester, first, const Offset(110, 0));
      final place = shift(tester, 'two');
      final second = await tester.startGesture(
        const Offset(300, 500),
        pointer: 7,
      );
      await move(tester, second, const Offset(-200, 0));
      expect(shift(tester, 'two'), place);
      await second.up();
      // Neither on the page below.
      await tester.tapAt(const Offset(20, 100), pointer: 8);
      await tester.pump();
      expect(shift(tester, 'two'), place);
      expect(taps, 0);
      await move(tester, first, const Offset(200, 0));
      await up(first);
      await tester.pumpAndSettle();
      expect(pages.backs, 1);
    });

    testWidgets('goes the other way in languages from right to left', (
      tester,
    ) async {
      final pages = await pump(tester, direction: TextDirection.rtl);
      final wrong = await tester.startGesture(const Offset(5, 400));
      await move(tester, wrong, const Offset(300, 0));
      await up(wrong);
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
      final finger = await tester.startGesture(const Offset(395, 400));
      await move(tester, finger, const Offset(-160, 0));
      expect(shift(tester, 'two'), lessThan(-100));
      expect(shift(tester, 'one'), greaterThan(0));
      await move(tester, finger, const Offset(-100, 0));
      await up(finger);
      await tester.pumpAndSettle();
      expect(pages.backs, 1);
    });

    testWidgets('goes on after the screen has turned', (tester) async {
      final pages = await pump(tester);
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(110, 0));
      tester.view.physicalSize = phone.flipped;
      await tester.pump();
      final before = tester.getCenter(find.text('two')).dx;
      await move(tester, finger, const Offset(100, 0));
      expect(
        tester.getCenter(find.text('two')).dx - before,
        moreOrLessEquals(100),
      );
      await rest(tester, finger);
      await up(finger);
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
      expect(tester.getCenter(find.text('two')).dx, phone.height / 2);
    });

    testWidgets('begins only at the edge and only sideways', (tester) async {
      final pages = await pump(tester);
      for (final (from, by) in [
        (const Offset(40, 400), const Offset(300, 0)),
        (const Offset(5, 400), const Offset(100, 90)),
        (const Offset(5, 400), const Offset(20, 300)),
        (const Offset(20, 400), const Offset(-20, 0)),
      ]) {
        final finger = await tester.startGesture(from);
        await move(tester, finger, by);
        expect(shift(tester, 'two'), 0, reason: '$from $by');
        await up(finger);
        await tester.pumpAndSettle();
      }
      expect(pages.backs, 0);
    });

    testWidgets('leaves scrolling alone, in both directions', (tester) async {
      final up1 = ScrollController(), side = ScrollController();
      addTearDown(up1.dispose);
      addTearDown(side.dispose);
      final pages = await pump(
        tester,
        content: (i) => i == 0
            ? null
            : ListView(
                controller: up1,
                children: [
                  SizedBox(
                    height: 100,
                    child: ListView(
                      controller: side..addListener(() {}),
                      scrollDirection: Axis.horizontal,
                      children: const [SizedBox(width: 2000)],
                    ),
                  ),
                  const SizedBox(height: 3000),
                ],
              ),
      );
      // Up along the edge, slightly to the side.
      await tester.dragFrom(const Offset(5, 600), const Offset(30, -300));
      await tester.pumpAndSettle();
      expect(up1.offset, greaterThan(200));
      up1.jumpTo(0);
      side.jumpTo(900);
      await tester.pump();
      // Beside the edge the row moves, at the edge the page.
      await tester.dragFrom(const Offset(60, 50), const Offset(100, 0));
      await tester.pumpAndSettle();
      expect(side.offset, lessThan(850));
      expect(pages.backs, 0);
      final place = side.offset;
      await tester.dragFrom(const Offset(5, 50), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(pages.backs, 1);
      expect(place, isPositive);
    });

    testWidgets('begins at the edge also while a page still comes in', (
      tester,
    ) async {
      final side = ScrollController();
      addTearDown(side.dispose);
      final pages = await pump(
        tester,
        open: 1,
        content: (i) => i == 0
            ? null
            : ListView(
                controller: side,
                scrollDirection: Axis.horizontal,
                children: const [SizedBox(width: 3000)],
              ),
      );
      Future<void> show(int frames) async {
        pages
          ..show(1)
          ..backs = 0;
        await tester.pumpAndSettle();
        pages.show(2);
        await tester.pump();
        for (var i = 0; i < frames; i++) {
          await tester.pump(frame);
        }
      }

      for (final frames in [4, 6, 10, 18, 26, 34]) {
        // In the middle the content scrolls, as it does later.
        await show(frames);
        side.jumpTo(900);
        final middle = await tester.startGesture(const Offset(380, 400));
        await move(tester, middle, const Offset(90, 0), frames: 5);
        await up(middle);
        await tester.pumpAndSettle();
        expect(pages.backs, 0, reason: 'middle after $frames frames');
        expect(side.offset, lessThan(900));

        // The wrong page, and back at once.
        await show(frames);
        final edge = await tester.startGesture(const Offset(5, 400));
        await move(tester, edge, const Offset(300, 0));
        await up(edge);
        await tester.pumpAndSettle();
        expect(pages.backs, 1, reason: 'edge after $frames frames');
      }

      // Nor does a page that comes in take the edge from the system.
      tester.view.systemGestureInsets = const FakeViewPadding(left: 24);
      await show(10);
      await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
    });

    Future<void> flick(WidgetTester tester, {int framesAfter = 0}) async {
      final finger = await tester.startGesture(const Offset(5, 200));
      await move(tester, finger, const Offset(120, 0), frames: 5);
      await up(finger);
      for (var i = 0; i < framesAfter; i++) {
        await tester.pump(frame);
      }
    }

    testWidgets('twice in a row leads back two pages', (tester) async {
      for (final (direction, reduced) in [
        (TextDirection.ltr, false),
        (TextDirection.rtl, false),
        (TextDirection.ltr, true),
      ]) {
        final pages = await pump(
          tester,
          open: 3,
          direction: direction,
          settings: AppearanceSettings(reduceMotion: reduced),
        );
        final isLtr = direction == TextDirection.ltr;
        Future<void> flick(int framesAfter) async {
          final finger = await tester.startGesture(
            Offset(isLtr ? 5 : 395, 200),
          );
          await move(tester, finger, Offset(isLtr ? 120 : -120, 0), frames: 5);
          await up(finger);
          for (var i = 0; i < framesAfter; i++) {
            await tester.pump(frame);
          }
        }

        for (final frames in [3, 6, 10, 15, 20, 25]) {
          pages
            ..show(3)
            ..backs = 0;
          await tester.pumpAndSettle();
          await flick(frames);
          await flick(0);
          await tester.pumpAndSettle();
          final reason = '$direction, reduced: $reduced, after $frames frames';
          expect(pages.backs, 2, reason: reason);
          expect(shift(tester, 'one'), 0);
          expect(find.text('two', skipOffstage: false), findsNothing);
          expect(find.text('three', skipOffstage: false), findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('another step on the way out counts as one more', (
      tester,
    ) async {
      final pages = await pump(
        tester,
        open: 3,
        content: (i) => Align(
          alignment: Alignment.centerLeft,
          child: Builder(
            builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: AppPageStack.backOf(context),
              child: SizedBox.square(dimension: 60, child: Text('b$i')),
            ),
          ),
        ),
      );
      for (final (name, step) in <(String, Future<Object?> Function())>[
        ('button', () => tester.tapAt(const Offset(30, 400))),
        ('Esc', () => tester.sendKeyEvent(LogicalKeyboardKey.escape)),
        ('command', () async => registry.run(AppAction.goBack)),
        ('system', tester.binding.handlePopRoute),
      ]) {
        for (final (from, backs) in [(3, 2), (2, 1)]) {
          pages
            ..show(from)
            ..backs = 0;
          await tester.pumpAndSettle();
          await flick(tester, framesAfter: 15);
          expect(pages.backs, 0);
          await step();
          await tester.pumpAndSettle();
          expect(pages.backs, backs, reason: '$name from $from');
          expect(find.text('b0'), findsOneWidget);
        }
      }
    });

    testWidgets('what is tapped below meets the page as gone', (tester) async {
      late final PagesState pages;
      int? seen;
      pages = await pump(
        tester,
        content: (i) => i == 1
            ? null
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  seen = pages.open;
                  pages.show(2);
                },
              ),
      );
      // With and without a frame between touching and letting go.
      for (final frames in [0, 4]) {
        for (final wait in [6, 12]) {
          await flick(tester, framesAfter: wait);
          final tap = await tester.startGesture(const Offset(30, 600));
          for (var i = 0; i < frames; i++) {
            await tester.pump(frame);
          }
          await tap.up();
          await tester.pumpAndSettle();
          expect(seen, 1);
          expect(shift(tester, 'two'), 0, reason: 'opened again');
          seen = null;
        }
      }
      // A page that has to stay returns.
      pages.obeys = false;
      for (var wait = 3; wait < 34; wait++) {
        pages.backs = 0;
        await flick(tester, framesAfter: wait);
        final touch = await tester.startGesture(const Offset(5, 600));
        await touch.cancel();
        await tester.pumpAndSettle();
        expect(pages.backs, 1, reason: 'after $wait frames');
        expect(shift(tester, 'two'), 0, reason: 'after $wait frames');
        // And can be swiped as before.
        expect(registry.canRun(AppAction.goBack), isTrue);
        await flick(tester);
        await tester.pumpAndSettle();
        expect(pages.backs, 2, reason: 'after $wait frames');
      }
    });

    testWidgets('a page that looks still can be used', (tester) async {
      var taps = 0;
      await pump(
        tester,
        content: (i) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => taps++,
          child: Center(child: Text(['one', 'two'][i])),
        ),
      );
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(110, 0));
      await rest(tester, finger);
      await up(finger);
      await tester.pump(frame);
      while (shift(tester, 'two') > 3) {
        await tester.pump(frame);
      }
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.tapAt(const Offset(300, 300));
      expect(taps, 1);
      await tester.pumpAndSettle();
    });

    testWidgets('leaves the edge to a system that uses it itself', (
      tester,
    ) async {
      final pages = await pump(tester);
      tester.view.systemGestureInsets = const FakeViewPadding(left: 24);
      await tester.pump();
      await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
    });

    testWidgets('waits while going back is not possible', (tester) async {
      final pages = await pump(tester);
      pages.work(true);
      await tester.pump();
      await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(pages.backs, 0);
      // Also when it becomes impossible in the middle of it.
      pages.work(false);
      await tester.pump();
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(300, 0));
      await up(finger);
      await tester.pump(frame);
      pages.work(true);
      await tester.pumpAndSettle();
      expect(pages.backs, 0);
      expect(shift(tester, 'two'), 0);
    });

    testWidgets('returns if the page has to stay', (tester) async {
      final pages = await pump(tester);
      pages.obeys = false;
      await tester.dragFrom(const Offset(5, 400), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(pages.backs, 1);
      expect(shift(tester, 'two'), 0);
    });

    testWidgets('can be felt once, where it begins to count', (tester) async {
      await pump(tester);
      final finger = await tester.startGesture(const Offset(5, 400));
      await move(tester, finger, const Offset(190, 0));
      expect(haptics.marks, 0);
      await move(tester, finger, const Offset(60, 0));
      expect(haptics.marks, 1);
      await move(tester, finger, const Offset(-150, 0));
      await move(tester, finger, const Offset(200, 0));
      expect(haptics.marks, 1);
      await finger.cancel();
      await tester.pumpAndSettle();
    });

    testWidgets('with reduced motion only the finger moves something', (
      tester,
    ) async {
      final pages = await pump(
        tester,
        settings: const AppearanceSettings(reduceMotion: true),
      );
      double opacity() => tester
          .widget<Opacity>(
            find
                .ancestor(of: find.text('two'), matching: find.byType(Opacity))
                .first,
          )
          .opacity;
      for (final (distance, backs) in [(150.0, 0), (300.0, 1)]) {
        final finger = await tester.startGesture(const Offset(5, 400));
        await move(tester, finger, Offset(distance, 0));
        final held = shift(tester, 'two');
        expect(held, greaterThan(distance - 35));
        expect(shift(tester, 'one'), 0);
        await rest(tester, finger);
        await up(finger);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        expect(shift(tester, 'two'), held);
        expect(opacity(), inExclusiveRange(0, 1));
        await tester.pumpAndSettle();
        expect(pages.backs, backs);
      }
      pages.show(2);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(shift(tester, 'two'), 0);
      expect(opacity(), inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(opacity(), 1);
    });
  });

  group('the same step', () {
    testWidgets('by Esc, the command, the mouse and the back button', (
      tester,
    ) async {
      final pages = await pump(tester);
      Future<void> byMouse() => tester.tapAt(
        const Offset(200, 200),
        buttons: kBackMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      for (final (i, step) in <Future<Object?> Function()>[
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () async => registry.run(AppAction.goBack),
        byMouse,
        tester.binding.handlePopRoute,
      ].indexed) {
        pages.show(2);
        await tester.pumpAndSettle();
        expect(registry.canRun(AppAction.goBack), isTrue);
        await step();
        await tester.pumpAndSettle();
        expect(pages.backs, i + 1, reason: 'step $i');
        expect(find.text('one'), findsOneWidget);
        // The lowest page has no way back.
        expect(registry.canRun(AppAction.goBack), isFalse);
        await byMouse();
        expect(pages.backs, i + 1);
      }
    });

    testWidgets('by a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      final pages = await pump(tester);
      final node = tester.getSemantics(
        find
            .ancestor(
              of: find.text('two'),
              matching: find.byWidgetPredicate(
                (w) => w is Semantics && w.properties.onDismiss != null,
              ),
            )
            .first,
      );
      expect(find.semantics.byLabel('one'), findsNothing);
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(
          type: SemanticsAction.dismiss,
          viewId: tester.view.viewId,
          nodeId: node.id,
        ),
      );
      await tester.pumpAndSettle();
      expect(pages.backs, 1);
      semantics.dispose();
    });

    testWidgets('by two fingers on a trackpad, from anywhere', (tester) async {
      final pages = await pump(tester);
      Future<void> swipe(Offset by) async {
        final fingers = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await fingers.panZoomStart(const Offset(200, 400), timeStamp: _clock);
        for (var i = 1; i <= 10; i++) {
          await tester.pump(frame);
          await fingers.panZoomUpdate(
            const Offset(200, 400),
            pan: by * (i / 10),
            timeStamp: _clock += frame,
          );
        }
        await fingers.panZoomEnd(timeStamp: _clock);
        await tester.pumpAndSettle();
      }

      await swipe(const Offset(20, 200));
      await swipe(const Offset(-200, 0));
      expect(pages.backs, 0);
      await swipe(const Offset(200, 0));
      expect(pages.backs, 1);
      expect(haptics.marks, 0);
    });

    testWidgets('with the preview of Android', (tester) async {
      final pages = await pump(tester);
      Future<void> send(String method, [double? progress]) =>
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'flutter/backgesture',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(
                method,
                progress == null
                    ? null
                    : {
                        'touchOffset': [5.0 + progress * 400, 300.0],
                        'progress': progress,
                        'swipeEdge': 0,
                      },
              ),
            ),
            (_) {},
          );
      for (final (end, backs) in [
        ('cancelBackGesture', 0),
        ('commitBackGesture', 1),
      ]) {
        await send('startBackGesture', 0);
        await send('updateBackGestureProgress', 0.25);
        await tester.pump();
        expect(shift(tester, 'two'), moreOrLessEquals(100));
        expect(pages.backs, 0);
        await send(end);
        await tester.pumpAndSettle();
        expect(pages.backs, backs);
      }
    });

    testWidgets(
      'returns the keyboard to where it was',
      (tester) async {
        final nodes = [FocusNode(), FocusNode()];
        for (final node in nodes) {
          addTearDown(node.dispose);
        }
        final pages = await pump(
          tester,
          open: 1,
          content: (i) => AppPressable(
            focusNode: nodes[i],
            autofocus: true,
            onPressed: () {},
            builder: (_, _) => Text(['one', 'two'][i]),
          ),
        );
        expect(nodes[0].hasPrimaryFocus, isTrue);
        pages.show(2);
        await tester.pumpAndSettle();
        expect(nodes[1].hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(nodes[0].hasPrimaryFocus, !isTouchPlatform);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.iOS,
      }),
    );
  });

  testWidgets('pages come, go and return at any moment', (tester) async {
    final pages = await pump(tester, open: 1);
    pages.show(3);
    await tester.pump();
    await tester.pump(frame * 4);
    expect(shift(tester, 'three'), inExclusiveRange(0, 400));
    pages.show(1);
    await tester.pump(frame * 2);
    pages.show(3);
    await tester.pump(frame * 2);
    pages.show(2);
    await tester.pumpAndSettle();
    expect(shift(tester, 'two'), 0);
    expect(find.text('three', skipOffstage: false), findsNothing);
    expect(find.text('one'), findsNothing);
    pages.show(1);
    await tester.pumpAndSettle();
    expect(shift(tester, 'one'), 0);
    expect(find.text('two', skipOffstage: false), findsNothing);
  });

  testWidgets('what is uncovered can be used before the page is gone', (
    tester,
  ) async {
    var taps = 0;
    await pump(
      tester,
      content: (i) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => taps += i == 0 ? 1 : 100,
        child: Center(child: Text(['one', 'two'][i])),
      ),
    );
    final finger = await tester.startGesture(const Offset(5, 400));
    await move(tester, finger, const Offset(250, 0));
    await up(finger);
    await tester.pump(frame);
    await tester.tapAt(const Offset(50, 100));
    expect(taps, 1);
    await tester.pumpAndSettle();
  });

  group('a sheet', () {
    Future<void> open(
      WidgetTester tester, {
      double content = 100,
      AppearanceSettings settings = const AppearanceSettings(),
    }) async {
      await pump(
        tester,
        open: 1,
        settings: settings,
        content: (_) => Builder(
          builder: (context) => AppButton(
            label: 'Open',
            onPressed: () => showAppDialog<void>(
              context,
              closeLabel: 'Close',
              builder: (_) => AppDialog(
                title: 'A question',
                closeLabel: 'Close',
                child: SizedBox(height: content, child: const Text('Words')),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    double top(WidgetTester tester) =>
        tester.getTopLeft(find.text('A question')).dy;

    testWidgets('lies at the lower edge and follows a pull', (tester) async {
      await open(tester);
      expect(
        tester.getBottomLeft(find.byType(AppPageStack).last).dy,
        phone.height,
      );
      final rests = top(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.text('Words')),
      );
      await move(tester, finger, const Offset(0, 11));
      final start = top(tester);
      await move(tester, finger, const Offset(0, 50));
      expect(top(tester) - start, moreOrLessEquals(50, epsilon: 0.1));
      await rest(tester, finger);
      await up(finger);
      await tester.pumpAndSettle();
      expect(top(tester), rests);
      expect(haptics.marks, 0);
    });

    testWidgets('closes with the speed of the finger, and can be caught', (
      tester,
    ) async {
      await open(tester);
      final rests = top(tester);
      final first = await tester.startGesture(
        tester.getCenter(find.text('Words')),
      );
      await move(tester, first, const Offset(0, 60), frames: 4);
      await up(first);
      await tester.pump(frame);
      await tester.pump(frame);
      final second = await tester.startGesture(const Offset(200, 795));
      await tester.pump(frame);
      final held = top(tester);
      expect(held, greaterThan(rests));
      await tester.pump(frame * 5);
      expect(top(tester), held);
      await move(tester, second, const Offset(0, -80));
      await up(second);
      await tester.pumpAndSettle();
      expect(top(tester), rests);
      final last = await tester.startGesture(
        tester.getCenter(find.text('Words')),
      );
      await move(tester, last, const Offset(0, 60), frames: 4);
      await up(last);
      await tester.pumpAndSettle();
      expect(find.text('Words'), findsNothing);
    });

    testWidgets('scrolls its content back first', (tester) async {
      await open(tester, content: 2000);
      final rests = top(tester);
      final from = tester.getCenter(find.byType(SingleChildScrollView).last);
      await tester.dragFrom(from, const Offset(0, -300));
      await tester.pumpAndSettle();
      final scrolling = await tester.startGesture(from);
      await move(tester, scrolling, const Offset(0, 200), frames: 40);
      expect(top(tester), rests);
      await up(scrolling);
      await tester.pumpAndSettle();
      await tester.dragFrom(from, const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(top(tester), rests);
      // Now it is at its beginning.
      final finger = await tester.startGesture(from);
      await move(tester, finger, const Offset(0, 100));
      expect(top(tester), greaterThan(rests + 80));
      await finger.cancel();
      await tester.pumpAndSettle();
      expect(top(tester), rests);
    });

    testWidgets('scrolls as soon as it looks still', (tester) async {
      await open(tester, content: 2000);
      final rests = top(tester);
      final finger = await tester.startGesture(const Offset(200, 500));
      await move(tester, finger, const Offset(0, 60));
      await rest(tester, finger);
      await up(finger);
      await tester.pump(frame);
      while (top(tester) > rests + 3) {
        await tester.pump(frame);
      }
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.dragFrom(const Offset(200, 500), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(top(tester), rests);
      expect(tester.getTopLeft(find.text('Words')).dy, lessThan(rests));
    });

    testWidgets('knows how far each of its pages is scrolled', (tester) async {
      var isSecond = false;
      late StateSetter set;
      late BuildContext home;
      await pump(
        tester,
        open: 1,
        content: (_) => Builder(
          builder: (context) {
            home = context;
            return const SizedBox();
          },
        ),
      );
      unawaited(
        showAppDialog<void>(
          home,
          closeLabel: 'Close',
          builder: (_) => StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return AppDialog.pages(
                closeLabel: 'Close',
                backLabel: 'Back',
                onBack: () => setState(() => isSecond = false),
                pages: [
                  const AppDialogPage(
                    key: ValueKey(1),
                    title: 'A question',
                    child: SizedBox(height: 2000, child: Text('low')),
                  ),
                  if (isSecond)
                    const AppDialogPage(
                      key: ValueKey(2),
                      title: 'Second',
                      child: SizedBox(height: 2000, child: Text('high')),
                    ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rests = top(tester);
      await tester.dragFrom(const Offset(200, 500), const Offset(0, -300));
      await tester.pumpAndSettle();
      final low = tester.getTopLeft(find.text('low')).dy;
      set(() => isSecond = true);
      await tester.pumpAndSettle();
      // The new one is at its beginning, so it can be pulled.
      final title = tester.getTopLeft(find.text('Second')).dy;
      final pull = await tester.startGesture(const Offset(200, 400));
      await move(tester, pull, const Offset(0, 100));
      expect(tester.getTopLeft(find.text('Second')).dy, greaterThan(title));
      await pull.cancel();
      await tester.pumpAndSettle();
      // The lower one is not, also while the upper one still leaves.
      for (final frames in [12, 100]) {
        set(() => isSecond = true);
        await tester.pumpAndSettle();
        final before = tester.getTopLeft(find.text('Second')).dy;
        expect(before, title);
        final back = await tester.startGesture(const Offset(5, 400));
        await move(tester, back, const Offset(150, 0), frames: 5);
        await up(back);
        for (var i = 0; i < frames; i++) {
          await tester.pump(frame);
        }
        final from = tester.getTopLeft(find.text('low')).dy;
        final finger = await tester.startGesture(const Offset(100, 400));
        await move(tester, finger, const Offset(0, 60));
        expect(top(tester), rests, reason: 'after $frames frames');
        expect(tester.getTopLeft(find.text('low')).dy, greaterThan(from));
        await rest(tester, finger);
        await up(finger);
        await tester.pumpAndSettle();
      }
      expect(tester.getTopLeft(find.text('low')).dy, greaterThan(low));
    });

    testWidgets('fades with reduced motion', (tester) async {
      await open(
        tester,
        settings: const AppearanceSettings(reduceMotion: true),
      );
      final rests = top(tester);
      for (final (distance, closes) in [(40.0, false), (130.0, true)]) {
        final finger = await tester.startGesture(
          tester.getCenter(find.text('Words')),
        );
        await move(tester, finger, Offset(0, distance));
        final held = top(tester);
        expect(held, greaterThan(rests + distance - 15));
        await rest(tester, finger);
        await up(finger);
        await tester.pump();
        await tester.pump(frame * 2);
        expect(top(tester), held);
        await tester.pumpAndSettle();
        expect(find.text('Words'), closes ? findsNothing : findsOneWidget);
        if (!closes) expect(top(tester), rests);
      }
    });
  });

  testWidgets('a dialog with pages goes back inside, and closes as a whole', (
    tester,
  ) async {
    var isSecond = true;
    await pump(
      tester,
      open: 1,
      content: (_) => Builder(
        builder: (context) => AppButton(
          label: 'Open',
          onPressed: () => showAppDialog<void>(
            context,
            closeLabel: 'Close',
            builder: (_) => StatefulBuilder(
              builder: (context, setState) => AppDialog.pages(
                closeLabel: 'Close',
                backLabel: 'Back',
                onBack: () => setState(() => isSecond = false),
                pages: [
                  const AppDialogPage(
                    key: ValueKey(1),
                    title: 'First',
                    child: SizedBox(height: 300, child: Text('low')),
                  ),
                  if (isSecond)
                    const AppDialogPage(
                      key: ValueKey(2),
                      title: 'Second',
                      child: SizedBox(height: 100, child: Text('high')),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> open() async {
      isSecond = true;
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
    }

    double height() => tester.getSize(find.byType(AppPageStack).last).height;

    await open();
    final low = height();
    final finger = await tester.startGesture(const Offset(5, 750));
    await move(tester, finger, const Offset(200, 0));
    expect(height(), inExclusiveRange(low, low + 200));
    await move(tester, finger, const Offset(100, 0));
    await up(finger);
    await tester.pumpAndSettle();
    expect(find.text('First'), findsOneWidget);
    expect(height(), low + 200);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);

    for (final step in <Future<void> Function()>[
      () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      () => tester.tap(find.bySemanticsLabel('Back')),
    ]) {
      await open();
      await step();
      await tester.pumpAndSettle();
      expect(find.text('First'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Close').last);
      await tester.pumpAndSettle();
    }
    // From the second page the whole dialog closes.
    for (final step in <Future<void> Function()>[
      () => tester.tap(find.bySemanticsLabel('Close').last),
      () => tester.tapAt(const Offset(200, 20)),
      () => tester.fling(find.text('high'), const Offset(0, 200), 2000),
    ]) {
      await open();
      await step();
      await tester.pumpAndSettle();
      expect(find.text('First'), findsNothing);
      expect(find.text('Second'), findsNothing);
    }
  });

  group('the keyboard', () {
    const inset = 300.0;
    late List<MethodCall> calls;
    late double space;

    Future<void> openKeyboard(WidgetTester tester) async {
      calls = [];
      tester.view.display.size = phone;
      addTearDown(tester.view.display.reset);
      final ids = [for (var i = 0; i < 40; i++) '$i'];
      await pump(
        tester,
        open: 1,
        content: (_) => AppKeyboardSpace(
          child: Builder(
            builder: (context) {
              final media = MediaQuery.of(context);
              space = media.viewInsets.bottom + media.padding.bottom;
              return Padding(
                padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
                child: AppTimelineView(
                  ids: ids,
                  toNewestLabel: (_) => 'New',
                  itemBuilder: (_, i) =>
                      SizedBox(height: 50, child: Text('m$i')),
                ),
              );
            },
          ),
        ),
      );
      tester.view
        ..viewInsets = const FakeViewPadding(bottom: inset)
        ..viewPadding = const FakeViewPadding(bottom: 34);
      await tester.pumpAndSettle();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        (call) async {
          calls.add(call);
          return null;
        },
      );
    }

    testWidgets('leaves with the finger that drags the messages down', (
      tester,
    ) async {
      await openKeyboard(tester);
      expect(space, inset);
      final finger = await tester.startGesture(const Offset(200, 300));
      await move(tester, finger, const Offset(0, -100));
      await move(tester, finger, const Offset(0, 290));
      // Not there yet.
      expect(space, inset);
      expect(calls, isEmpty);
      await move(tester, finger, const Offset(0, 60));
      expect(space, moreOrLessEquals(phone.height - 550));
      // The system counts it as closed as soon as it follows the finger.
      tester.view
        ..viewInsets = FakeViewPadding.zero
        ..padding = const FakeViewPadding(bottom: 34);
      await tester.pump();
      expect(space, moreOrLessEquals(phone.height - 550));
      // The messages stay below the finger although the room grows.
      final message = find.textContaining('m').hitTestable().first;
      final text = tester.widget<Text>(message).data!;
      final before = tester.getTopLeft(find.text(text)).dy;
      await move(tester, finger, const Offset(0, 40));
      expect(
        tester.getTopLeft(find.text(text)).dy - before,
        moreOrLessEquals(40, epsilon: 0.5),
      );
      expect(calls.map((c) => c.method).toSet(), {
        'TextInput.onPointerMoveForInteractiveKeyboard',
      });
      await up(finger);
      expect(calls.last.method, 'TextInput.onPointerUpForInteractiveKeyboard');
      await tester.pumpAndSettle();
      expect(space, 34);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('comes back if the finger does', (tester) async {
      await openKeyboard(tester);
      final finger = await tester.startGesture(const Offset(200, 300));
      await move(tester, finger, const Offset(0, 350));
      tester.view.viewInsets = FakeViewPadding.zero;
      await move(tester, finger, const Offset(0, -50));
      await up(finger);
      // The system says so only after a while.
      for (var i = 0; i < 40; i++) {
        await tester.pump(frame);
      }
      expect(space, moreOrLessEquals(inset, epsilon: 0.5));
      tester.view.viewInsets = const FakeViewPadding(bottom: inset);
      await tester.pumpAndSettle();
      expect(space, inset);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    /// Answers like the engine: `handlePointerMove` and `handlePointerUp` in
    /// its FlutterTextInputPlugin.mm.
    void actAsEngine(WidgetTester tester) {
      var follows = false;
      var velocity = 0.0, previous = 0.0;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput,
        (call) async {
          calls.add(call);
          if (call.method.contains('PointerMove')) {
            final y = (call.arguments as Map)['pointerY'] as double;
            if (follows) {
              velocity = previous - y;
            } else if (y >= phone.height - inset) {
              follows = true;
              tester.view.viewInsets = FakeViewPadding.zero;
            }
            previous = y;
          } else if (call.method.contains('PointerUp') && follows) {
            follows = false;
            tester.view.viewInsets = velocity < 0
                ? FakeViewPadding.zero
                : const FakeViewPadding(bottom: inset);
          }
          return null;
        },
      );
    }

    testWidgets('agrees with the system about every movement', (tester) async {
      await openKeyboard(tester);
      actAsEngine(tester);
      for (final (name, steps, closes) in [
        ('one event inside', [75.0, 75.0], true),
        ('one event inside, after closing', [75.0, 75.0], true),
        ('down and up again', [200.0, 100.0, -40.0], false),
        ('one event inside, after coming back', [75.0, 75.0], true),
        ('exactly to its edge', [60.0, 60.0], false),
        ('last event only sideways', [200.0, 100.0, 0.0], true),
      ]) {
        final finger = await tester.startGesture(const Offset(200, 380));
        for (final step in steps) {
          await tester.pump(frame);
          await finger.moveBy(Offset(1, step), timeStamp: _clock += frame);
        }
        await up(finger);
        await tester.pumpAndSettle();
        expect(tester.view.viewInsets.bottom, closes ? 0 : inset, reason: name);
        expect(space, closes ? 0 : inset, reason: name);
        tester.view.viewInsets = const FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        expect(space, inset, reason: name);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('gives way to a system that decides otherwise', (tester) async {
      await openKeyboard(tester);
      final finger = await tester.startGesture(const Offset(200, 380));
      await move(tester, finger, const Offset(0, 300));
      await up(finger);
      for (var i = 0; i < 40; i++) {
        await tester.pump(frame);
      }
      expect(space, moreOrLessEquals(34, epsilon: 0.5));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(space, inset);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('closes if the messages go while a finger holds it', (
      tester,
    ) async {
      await openKeyboard(tester);
      actAsEngine(tester);
      final finger = await tester.startGesture(const Offset(200, 380));
      await move(tester, finger, const Offset(0, 300));
      await move(tester, finger, const Offset(0, -50));
      calls.clear();
      await tester.pumpWidget(const SizedBox());
      expect(calls.last.method, 'TextInput.onPointerUpForInteractiveKeyboard');
      expect(tester.view.viewInsets.bottom, 0);
      calls.clear();
      await finger.moveBy(const Offset(0, 5));
      await finger.up();
      expect(tester.takeException(), isNull);
      expect(calls, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('closes on Android when the finger reaches it', (tester) async {
      await openKeyboard(tester);
      final node = FocusNode();
      addTearDown(node.dispose);
      FocusManager.instance.rootScope.requestFocus(node);
      final context = tester.element(find.byType(AppTimelineView));
      final attachment = node.attach(context)..reparent();
      addTearDown(attachment.detach);
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isTrue);
      final finger = await tester.startGesture(const Offset(200, 300));
      await move(tester, finger, const Offset(0, 150));
      expect(node.hasFocus, isTrue);
      await move(tester, finger, const Offset(0, 100));
      expect(node.hasFocus, isFalse);
      expect(calls.where((c) => c.method.contains('Interactive')), isEmpty);
      await up(finger);
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });

  testWidgets('a long press opens the menu and can be felt', (tester) async {
    var menus = 0;
    await pump(
      tester,
      open: 1,
      content: (_) => Center(
        child: AppBubble(
          text: 'Hello',
          isMine: true,
          semanticLabel: 'Hello',
          onMenu: (_) => menus++,
        ),
      ),
    );
    final press = await tester.startGesture(
      tester.getCenter(find.text('Hello')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect((menus, haptics.marks), (1, 1));
    await press.up();
    // Holding the button of a mouse means nothing.
    final mouse = await tester.startGesture(
      tester.getCenter(find.text('Hello')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await mouse.up();
    expect(menus, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('the system plays the haptics, and only on phones', (
    tester,
  ) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add('${call.arguments}');
        return null;
      },
    );
    await tester.pumpWidget(const SizedBox());
    AppHaptics.of(tester.element(find.byType(SizedBox))).mark();
    expect(
      calls,
      isTouchPlatform ? ['HapticFeedbackType.selectionClick'] : isEmpty,
    );
  }, variant: TargetPlatformVariant.all());
}

/// Fingers need a clock of their own, because speed is measured with it.
Duration _clock = Duration.zero;
