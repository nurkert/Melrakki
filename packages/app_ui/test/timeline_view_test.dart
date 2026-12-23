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

  /// Items of different heights, as messages are.
  double heightOf(String id) => 40.0 + (int.parse(id) % 5) * 13;

  Future<void> pump(WidgetTester tester, List<String> first) async {
    ids = first;
    bottom = 60;
    nearTop = 0;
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
                toNewestLabel: (n) => n == 0 ? 'Newest' : '$n new',
                onAtNewest: atNewest.add,
                onFocus: (id) => focused = id,
                onActivate: (id, _) => activated.add(id),
                onLeave: () => leaves++,
                topPadding: 50,
                bottomPadding: bottom,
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
