// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The tabs that say where a text goes.
import 'dart:math' as math;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<AppLaneTab> tabs;
  late Object? selected;
  late AppearanceSettings settings;
  late double width;
  late TextDirection direction;
  AppLaneRest? rest;
  final chosen = <Object>[];
  final menus = <Object>[];

  const names = {
    'main': 'Conversation',
    'a': 'Who brings the raclette?',
    'b': 'Deposit for the hut',
    'c': 'Train on Friday or later',
  };

  AppLaneTab tab(String id, {String? name, int count = 0}) {
    final column = names.keys.toList().indexOf(id);
    final shown = name ?? names[id] ?? id;
    return AppLaneTab(
      id: id,
      name: shown,
      label: 'Tab $shown',
      color: const AppThemeData().laneColor(column < 0 ? null : column),
      icon: column == 0 ? AppIcons.chat : AppIcons.thread,
      letter: column == 0 ? null : shown[0].toUpperCase(),
      count: count,
    );
  }

  setUp(() {
    tabs = [tab('main'), tab('a'), tab('b')];
    selected = 'main';
    settings = const AppearanceSettings();
    width = 700;
    direction = TextDirection.ltr;
    rest = null;
    chosen.clear();
    menus.clear();
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    WidgetsApp(
      color: AppColors.light.accent,
      builder: (_, child) => AppTheme(settings: settings, child: child!),
      localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
      pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
        settings: route,
        pageBuilder: (context, _, _) => builder(context),
      ),
      home: Directionality(
        textDirection: direction,
        child: Center(
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppLaneTabs(
                  label: 'Where to',
                  tabs: tabs,
                  selected: selected,
                  onSelected: chosen.add,
                  onMenu: (id, _) => menus.add(id),
                  menuLabel: 'Menu of the lane',
                  rest: rest,
                ),
                AppButton(label: 'after', onPressed: () {}),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Finder of(String id) => find.byWidgetPredicate(
    (w) => w is AppPressable && w.label == 'Tab ${names[id] ?? id}',
  );
  double field(WidgetTester tester) => tester.getTopLeft(find.text('after')).dy;

  testWidgets('take no room without a lane', (tester) async {
    tabs = [];
    selected = null;
    await pump(tester);
    expect(tester.getSize(find.byType(AppLaneTabs)).height, 0);
    expect(find.byType(AppPressable), findsOneWidget);
  });

  testWidgets('come from the field and go back to it, unless motion is '
      'reduced', (tester) async {
    tabs = [];
    selected = null;
    await pump(tester);
    tabs = [tab('main'), tab('a')];
    selected = 'main';
    await pump(tester);
    double height() => tester.getSize(find.byType(AppLaneTabs)).height;
    await tester.pump(const Duration(milliseconds: 60));
    final early = height();
    expect(early, inExclusiveRange(0, 50));
    await tester.pumpAndSettle();
    expect(height(), AppControlSizes.touch + AppLaneTabs.gap);
    // Turned round on the way, from where they are.
    tabs = [];
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 100));
    final middle = height();
    expect(middle, inExclusiveRange(0, 50));
    tabs = [tab('main'), tab('a')];
    await pump(tester);
    expect(height(), moreOrLessEquals(middle, epsilon: 0.01));
    tabs = [];
    await pump(tester);
    await tester.pumpAndSettle();
    expect(height(), 0);
    expect(of('a'), findsNothing);

    settings = const AppearanceSettings(reduceMotion: true);
    await pump(tester);
    tabs = [tab('main'), tab('a')];
    await pump(tester);
    await tester.pump();
    expect(height(), AppControlSizes.touch + AppLaneTabs.gap);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a new one opens beside the others, and one that goes closes', (
    tester,
  ) async {
    await pump(tester);
    final before = tester.getTopLeft(of('b')).dx;
    tabs = [tab('main'), tab('a'), tab('b'), tab('c')];
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 60));
    final early = tester.getSize(of('c')).width;
    await tester.pumpAndSettle();
    expect(early, lessThan(tester.getSize(of('c')).width));
    tabs = [tab('main'), tab('b'), tab('c')];
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 60));
    // It is on its way out: no press and no word any more.
    expect(tester.getTopLeft(of('b')).dx, inExclusiveRange(0, before));
    await tester.tap(of('a'), warnIfMissed: false);
    expect(chosen, isEmpty);
    expect(find.bySemanticsLabel('Tab ${names['a']}'), findsNothing);
    await tester.pumpAndSettle();
    expect(of('a'), findsNothing);
  });

  testWidgets('a second choice turns the first one round without a jump', (
    tester,
  ) async {
    width = 336;
    tabs = [tab('main'), tab('a'), tab('b'), tab('c')];
    await pump(tester);
    double size(String id) => tester.getSize(of(id)).width;
    final tight = size('a');
    selected = 'a';
    await pump(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final middle = size('a');
    expect(middle, greaterThan(tight));
    selected = 'main';
    await pump(tester);
    await tester.pump();
    expect(size('a'), moreOrLessEquals(middle, epsilon: 0.5));
    await tester.pumpAndSettle();
    expect(size('a'), tight);
  });

  testWidgets('are at least 44 high and wide, on every system and size', (
    tester,
  ) async {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      debugDefaultTargetPlatformOverride = platform;
      for (final scale in [0.8, 1.0, 1.3, 2.0]) {
        for (final room in [280.0, 336.0, 900.0]) {
          settings = AppearanceSettings(textScale: scale);
          width = room;
          tabs = [for (final id in names.keys) tab(id, count: 3)];
          rest = AppLaneRest(text: '+7', label: 'rest', onPressed: (_) {});
          await pump(tester);
          await tester.pumpAndSettle();
          for (final target in [
            for (final id in names.keys) of(id),
            find.byWidgetPredicate(
              (w) => w is AppPressable && w.label == 'rest',
            ),
          ]) {
            final size = tester.getSize(target);
            final why = '$platform, $scale, $room';
            expect(size.height, greaterThanOrEqualTo(44), reason: why);
            expect(size.width, greaterThanOrEqualTo(44), reason: why);
          }
          expect(tester.takeException(), isNull);
        }
      }
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('four lanes fit on a phone with large text and long words', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    settings = const AppearanceSettings(textScale: 1.3);
    // 360 without the margins.
    width = 336;
    String longer(String text) =>
        text + text.substring(0, math.min(text.length, text.length * 2 ~/ 5));
    tabs = [
      for (final MapEntry(:key, :value) in names.entries)
        tab(key, name: longer(value), count: 12),
    ];
    for (final id in names.keys) {
      selected = id;
      await pump(tester);
      await tester.pumpAndSettle();
      final whole = tester.getRect(find.byType(AppLaneTabs));
      for (final MapEntry(:key, :value) in names.entries) {
        final place = tester.getRect(
          find.byWidgetPredicate(
            (w) => w is AppPressable && w.label == 'Tab ${longer(value)}',
          ),
        );
        expect(place.left, greaterThanOrEqualTo(whole.left), reason: key);
        expect(place.right, lessThanOrEqualTo(whole.right), reason: key);
      }
      // The chosen one still says its name.
      final name = find.text(longer(names[id]!));
      expect(name, findsOneWidget);
      expect(tester.getSize(name).width, greaterThan(40));
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('what does not fit scrolls, and the chosen one is in view', (
    tester,
  ) async {
    settings = const AppearanceSettings(textScale: 2);
    width = 240;
    tabs = [for (final id in names.keys) tab(id, count: 120)];
    selected = 'main';
    await pump(tester);
    await tester.pumpAndSettle();
    selected = 'c';
    await pump(tester);
    await tester.pumpAndSettle();
    final whole = tester.getRect(find.byType(AppLaneTabs));
    final place = tester.getRect(of('c'));
    expect(place.right, lessThanOrEqualTo(whole.right + 1));
    expect(place.left, greaterThanOrEqualTo(whole.left - 1));
  });

  testWidgets('short names stay whole while a long one gives way', (
    tester,
  ) async {
    width = 420;
    tabs = [
      tab('main', name: 'Chat'),
      tab('a', name: 'Hut'),
      tab('b', name: 'A very long name of a thread'),
    ];
    await pump(tester);
    for (final short in ['Chat', 'Hut']) {
      final name = tester.renderObject<RenderBox>(find.text(short));
      expect(name.size.width, greaterThan(name.getMaxIntrinsicWidth(99) - 1));
    }
    expect(find.text('A very long name of a thread'), findsOneWidget);
  });

  testWidgets('a pointer chooses and opens the menu', (tester) async {
    await pump(tester);
    await tester.tap(of('a'));
    expect(chosen, ['a']);
    await tester.tap(of('b'), buttons: kSecondaryButton);
    expect(menus, ['b']);
    await tester.longPress(of('a'));
    expect(menus, ['b', 'a']);
    // Holding it was no choice.
    expect(chosen, ['a']);
  });

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  bool has(WidgetTester tester, Finder target) => Focus.of(
    tester.element(
      find.descendant(of: target, matching: find.byType(GestureDetector)).first,
    ),
  ).hasPrimaryFocus;

  testWidgets('are one stop of the keyboard, with the arrows inside', (
    tester,
  ) async {
    selected = 'a';
    rest = AppLaneRest(text: '+2', label: 'rest', onPressed: (_) {});
    await pump(tester);
    await press(tester, LogicalKeyboardKey.tab);
    expect(has(tester, of('a')), isTrue);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(has(tester, of('b')), isTrue);
    // Moving chooses nothing yet.
    expect(chosen, isEmpty);
    await press(tester, LogicalKeyboardKey.enter);
    expect(chosen, ['b']);
    await press(tester, LogicalKeyboardKey.end);
    final more = find.byWidgetPredicate(
      (w) => w is AppPressable && w.label == 'rest',
    );
    expect(has(tester, more), isTrue);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(has(tester, more), isTrue);
    await press(tester, LogicalKeyboardKey.home);
    expect(has(tester, of('main')), isTrue);
    await press(tester, LogicalKeyboardKey.contextMenu);
    expect(menus, ['main']);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await press(tester, LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    expect(menus, ['main', 'main']);
    // The next stop is behind all of them, and back is the chosen one.
    await press(tester, LogicalKeyboardKey.tab);
    expect(has(tester, find.widgetWithText(AppPressable, 'after')), isTrue);
  });

  testWidgets('the arrows follow the direction of the script', (tester) async {
    direction = TextDirection.rtl;
    await pump(tester);
    expect(
      tester.getCenter(of('main')).dx,
      greaterThan(tester.getCenter(of('a')).dx),
    );
    await press(tester, LogicalKeyboardKey.tab);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(has(tester, of('a')), isTrue);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(has(tester, of('main')), isTrue);
  });

  testWidgets('a screen reader finds a list of tabs and which is chosen', (
    tester,
  ) async {
    tabs = [tab('main'), tab('a', count: 2)];
    selected = 'a';
    await pump(tester);
    final node = tester.getSemantics(
      find.bySemanticsLabel('Tab ${names['a']}'),
    );
    expect(node.role, SemanticsRole.tab);
    expect(node.flagsCollection.isSelected, Tristate.isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    final actions = node.getSemanticsData().customSemanticsActionIds!.map(
      (id) => CustomSemanticsAction.getAction(id)!.label,
    );
    expect(actions, ['Menu of the lane']);
    final list = tester.getSemantics(find.bySemanticsLabel('Where to'));
    expect(list.role, SemanticsRole.tabBar);
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('Tab ${names['main']}'))
          .flagsCollection
          .isSelected,
      Tristate.isFalse,
    );
  });

  test('words on every lane can be read', () {
    double contrast(Color a, Color b) {
      final (one, other) = (a.computeLuminance(), b.computeLuminance());
      return (math.max(one, other) + 0.05) / (math.min(one, other) + 0.05);
    }

    for (final brightness in Brightness.values) {
      final theme = AppThemeData(brightness: brightness);
      for (final column in [null, 0, 1, 2, 3]) {
        final lane = theme.laneColor(column);
        final why = '$brightness $column';
        expect(
          contrast(theme.onLane(lane), lane),
          greaterThanOrEqualTo(4.5),
          reason: why,
        );
        expect(
          contrast(theme.colors.text, theme.laneGround(lane)),
          greaterThanOrEqualTo(4.5),
          reason: why,
        );
        expect(
          contrast(theme.laneText(lane), theme.colors.background),
          greaterThanOrEqualTo(4.5),
          reason: why,
        );
      }
    }
  });
}
