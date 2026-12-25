// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> ids;
  late StateSetter update;
  late AppTimelineController controller;
  final atNewest = <bool>[];
  final activated = <String>[];
  String? focused;
  var leaves = 0;
  var nearTop = 0;
  var bottom = 60.0;
  Widget? notice;

  /// Items of different heights, as messages are.
  double heightOf(String id) => 40.0 + (int.parse(id) % 5) * 13;

  Future<void> pump(
    WidgetTester tester,
    List<String> first, {
    String? startAt,
  }) async {
    ids = first;
    bottom = 60;
    nearTop = 0;
    notice = null;
    controller = AppTimelineController();
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        builder: (_, _) => AppTheme(
          child: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return AppTimelineView(
                ids: ids,
                controller: controller,
                startAt: startAt,
                toNewestLabel: (n) => n == 0 ? 'Newest' : '$n new',
                onAtNewest: atNewest.add,
                onFocus: (id) => focused = id,
                onActivate: (id, _) => activated.add(id),
                onLeave: () => leaves++,
                topPadding: 50,
                bottomPadding: bottom,
                notice: notice,
                onNearTop: () => nearTop++,
                itemBuilder: (_, i) =>
                    SizedBox(height: heightOf(ids[i]), child: Text(ids[i])),
              );
            },
          ),
        ),
      ),
    );
  }

  List<String> newestFirst(int from, int to) => [
    for (var i = to; i >= from; i--) '$i',
  ];
  double bottomOf(WidgetTester tester, String id) =>
      tester.getTopLeft(find.text(id)).dy + heightOf(id);

  testWidgets('shows an item however far away it is', (tester) async {
    await pump(tester, newestFirst(1, 900));
    for (final id in ['3', '880', '450', '900', '1']) {
      controller.show(id, takesFocus: true);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(id)).dy, greaterThanOrEqualTo(50));
      expect(bottomOf(tester, id), lessThanOrEqualTo(600 - 60));
      expect(focused, id);
      expect(controller.contextOf(id), isNotNull);
    }
    // What came with it is still in order.
    expect(
      bottomOf(tester, '1'),
      closeTo(tester.getTopLeft(find.text('2')).dy, 0.01),
    );
    controller.toNewest();
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '900'), 600 - 60);
  });

  testWidgets('a notice lies below the newest message, not on it', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 100));
    const high = SizedBox(key: ValueKey('a'), height: 44, child: Text('note'));
    update(() => notice = high);
    await tester.pumpAndSettle();
    expect(
      bottomOf(tester, '100'),
      lessThanOrEqualTo(tester.getTopLeft(find.text('note')).dy),
    );
    update(() => notice = null);
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '100'), 600 - 60);
    // Whoever reads further up is not moved.
    controller.show('50', takesFocus: false);
    await tester.pumpAndSettle();
    final before = bottomOf(tester, '50');
    update(() => notice = high);
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '50'), before);
  });

  testWidgets('starts at an item, with it near the top', (tester) async {
    atNewest.clear();
    await pump(tester, newestFirst(1, 100), startAt: '60');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('60')).dy, closeTo(50, 1));
    expect(atNewest, isNot(contains(true)));
  });

  testWidgets('starts at the newest if everything below fits', (tester) async {
    atNewest.clear();
    await pump(tester, newestFirst(1, 100), startAt: '98');
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '100'), 600 - 60);
    expect(atNewest, contains(true));
  });

  testWidgets('starts at the newest and follows it', (tester) async {
    await pump(tester, newestFirst(100, 140));
    expect(bottomOf(tester, '140'), 600 - 60);
    expect(
      tester.getTopLeft(find.text('139')).dy,
      lessThan(tester.getTopLeft(find.text('140')).dy),
    );
    update(() => ids = newestFirst(100, 142));
    await tester.pump();
    expect(bottomOf(tester, '142'), 600 - 60);
    expect(bottomOf(tester, '141'), 600 - 60 - heightOf('142'));
    // The field below grows: the newest stays above it.
    update(() => bottom = 120);
    await tester.pump();
    expect(bottomOf(tester, '142'), 600 - 120);
  });

  testWidgets('keeps the place of somebody who reads', (tester) async {
    await pump(tester, newestFirst(100, 140));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 700));
    await tester.pumpAndSettle();
    final seen = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data!)
        .lastWhere((id) => tester.getTopLeft(find.text(id)).dy > 200);
    final place = tester.getTopLeft(find.text(seen));
    // New ones below, older ones above, and one that got its final ID.
    update(() => ids = newestFirst(60, 150));
    await tester.pump();
    expect(tester.getTopLeft(find.text(seen)), place);
    update(() => ids = ['151', ...newestFirst(60, 149)]);
    await tester.pump();
    expect(tester.getTopLeft(find.text(seen)), place);

    // Older ones above are not new.
    expect(find.bySemanticsLabel('Newest'), findsNothing);
    await tester.tap(find.bySemanticsLabel('10 new'));
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '151'), 600 - 60);
    expect(find.bySemanticsLabel('Newest'), findsNothing);
    controller.toNewest();
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '151'), 600 - 60);
  });

  testWidgets('asks for older ones only near the top', (tester) async {
    await pump(tester, newestFirst(100, 190));
    expect(nearTop, 0);
    for (var i = 0; i < 12 && nearTop == 0; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await tester.pump();
    }
    expect(nearTop, greaterThan(0));
  });

  testWidgets('what floats below grows and nobody who reads is moved', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 100));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
    await tester.pumpAndSettle();
    for (final next in [68.0, 90.0, 137.5, 210.0, 100.0, 60.0]) {
      final shown = {
        for (var i = 1; i <= 100; i++)
          if (find.text('$i').hitTestable().evaluate().isNotEmpty)
            '$i': bottomOf(tester, '$i'),
      };
      expect(shown.length, greaterThan(5));
      update(() => bottom = next);
      await tester.pump();
      for (final MapEntry(:key, :value) in shown.entries) {
        expect(bottomOf(tester, key), closeTo(value, 0.001), reason: key);
      }
    }
    // Close to the newest it stays in sight.
    controller.toNewest();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 20));
    await tester.pumpAndSettle();
    final gap = bottomOf(tester, '100') - (600 - 60);
    update(() => bottom = 160);
    await tester.pump();
    expect(bottomOf(tester, '100') - (600 - 160), closeTo(gap, 0.001));
  });

  testWidgets('a few messages lie at the bottom and do not scroll', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 2));
    expect(bottomOf(tester, '2'), 600 - 60);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '2'), 600 - 60);
    expect(nearTop, greaterThan(0));
    update(() => ids = []);
    await tester.pump();
    update(() => ids = ['7']);
    await tester.pump();
    expect(bottomOf(tester, '7'), 600 - 60);
  });

  testWidgets('says whether the newest one is on the screen', (tester) async {
    await pump(tester, newestFirst(100, 140));
    await tester.pump();
    expect(atNewest.last, isTrue);
    controller.pageUp();
    await tester.pumpAndSettle();
    expect(atNewest.last, isFalse);
    expect(find.text('140'), findsNothing);
    controller.toNewest();
    await tester.pumpAndSettle();
    expect(atNewest.last, isTrue);
  });

  testWidgets('goes from message to message with the keyboard', (tester) async {
    await pump(tester, newestFirst(100, 140));
    controller.focusOlder();
    await tester.pumpAndSettle();
    expect(focused, '140');
    for (var i = 0; i < 25; i++) {
      controller.focusOlder();
      await tester.pumpAndSettle();
    }
    expect(focused, '115');
    final place = tester.getRect(find.text('115'));
    expect(place.top, greaterThanOrEqualTo(50));
    expect(place.bottom, lessThanOrEqualTo(600 - 60));
    controller.focusNewer();
    await tester.pumpAndSettle();
    expect(focused, '116');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(activated, ['116']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(leaves, 1);
  });
}
