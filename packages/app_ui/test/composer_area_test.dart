// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late StateSetter update;
  late List<AppComposerBar> bars;
  late bool isOpen;
  late double maxHeight;
  late AppearanceSettings settings;
  String? reveal;
  AppLaneTabs? tabs;
  Widget? panel;
  final toggles = <bool>[];
  final text = TextEditingController();
  final focus = FocusNode();
  final builds = <String>[];

  setUp(() {
    bars = const [];
    isOpen = false;
    maxHeight = 400;
    settings = const AppearanceSettings();
    tabs = panel = null;
    reveal = null;
    toggles.clear();
    builds.clear();
    text.clear();
  });
  tearDownAll(() {
    text.dispose();
    focus.dispose();
  });

  AppComposerBar bar(String id, {double height = 60, bool canFocus = false}) =>
      AppComposerBar(
        id: id,
        name: 'about $id',
        room: height,
        build: (context, {required isTight}) => canFocus
            ? AppButton(label: 'act $id', onPressed: () {})
            : SizedBox(
                key: ValueKey('bar $id'),
                height: isTight ? 44 : height,
                child: Text('$id ${isTight ? 'tight' : 'full'}'),
              ),
      );

  AppLaneTabs lanes() => AppLaneTabs(
    label: 'Where to',
    tabs: [
      for (final (i, name) in ['Chat', 'Hut'].indexed)
        AppLaneTab(
          id: i,
          name: name,
          label: name,
          color: AppColors.light.lane1,
          icon: AppIcons.thread,
        ),
    ],
    selected: 1,
    onSelected: (_) {},
  );

  Future<void> pump(
    WidgetTester tester, {
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        builder: (_, child) => AppTheme(settings: settings, child: child!),
        localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
        pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
          settings: route,
          pageBuilder: (context, _, _) => builder(context),
        ),
        home: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return Directionality(
              textDirection: direction,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: AppComposerArea(
                  bars: bars,
                  tabs: tabs,
                  panel: panel,
                  isOpen: isOpen,
                  reveal: reveal,
                  maxHeight: maxHeight,
                  onToggle: (value) {
                    toggles.add(value);
                    setState(() => isOpen = value);
                  },
                  more: '${bars.length - 1} more',
                  moreLabel:
                      '${bars.length - 1} more: '
                      '${bars.skip(1).map((b) => b.name).join('; ')}',
                  less: 'Less',
                  composer: AppComposer(
                    controller: text,
                    focusNode: focus,
                    label: 'Message',
                    sendLabel: 'Send',
                    onSend: () {},
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  double topOf(WidgetTester tester, String id) =>
      tester.getTopLeft(find.byKey(ValueKey('bar $id'))).dy;
  Rect field(WidgetTester tester) => tester.getRect(find.byType(AppComposer));

  testWidgets('one bar is shown, and the others open above it', (tester) async {
    final semantics = tester.ensureSemantics();
    bars = [bar('a'), bar('b'), bar('c')];
    await pump(tester);
    expect(find.text('a full'), findsOneWidget);
    expect(find.text('b full'), findsNothing);
    expect(find.text('c full'), findsNothing);
    final more = find.bySemanticsLabel('2 more: about b; about c');
    expect(
      tester.getSemantics(more),
      isSemantics(
        isButton: true,
        hasExpandedState: true,
        isExpanded: false,
        hasTapAction: true,
      ),
    );
    final place = topOf(tester, 'a');
    final button = tester.getRect(more);
    final composer = field(tester);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(toggles, [true]);
    // What was there has not moved, also not the button.
    expect(topOf(tester, 'a'), place);
    expect(field(tester), composer);
    final less = find.bySemanticsLabel('Less');
    expect(tester.getRect(less), button);
    expect(
      tester.getSemantics(less),
      isSemantics(isButton: true, isExpanded: true, hasExpandedState: true),
    );
    expect(topOf(tester, 'b'), lessThan(place));
    expect(topOf(tester, 'c'), lessThan(topOf(tester, 'b')));
    await tester.tap(less);
    await tester.pumpAndSettle();
    expect(find.text('b full'), findsNothing);
    expect(topOf(tester, 'a'), place);
    semantics.dispose();
  });

  testWidgets('the keyboard opens and closes them', (tester) async {
    bars = [bar('a'), bar('b')];
    await pump(tester);
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('b full'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('b full'), findsNothing);
  });

  testWidgets('a bar comes up softly, and the field never moves', (
    tester,
  ) async {
    await pump(tester);
    focus.requestFocus();
    text.text = 'half a sen';
    await tester.pump();
    final composer = field(tester);
    void still() {
      final now = field(tester);
      expect(now.bottom, closeTo(composer.bottom, 0.001));
      expect(now.top, closeTo(composer.top, 0.001));
    }

    double height() => tester.getSize(find.byType(AppComposerArea)).height;
    final before = height();
    update(() => bars = [bar('a')]);
    await tester.pump();
    final heights = <double>[];
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      heights.add(height());
      still();
      expect(focus.hasFocus, isTrue);
      expect(text.text, 'half a sen');
    }
    expect(heights.first, lessThan(before + 30));
    for (var i = 1; i < heights.length; i++) {
      expect(heights[i], greaterThanOrEqualTo(heights[i - 1]));
      expect(heights[i] - heights[i - 1], lessThan(20), reason: 'no jump');
    }
    expect(heights.last, before + 60 + AppComposerArea.gap);
    // Another one, then none. There is never more than one.
    update(() => bars = [bar('b', height: 100)]);
    await tester.pump();
    expect(find.text('a full'), findsNothing);
    await tester.pumpAndSettle();
    expect(height(), before + 100 + AppComposerArea.gap);
    update(() => bars = const []);
    await tester.pump();
    expect(find.text('b full'), findsNothing);
    await tester.pump(const Duration(milliseconds: 32));
    expect(height(), greaterThan(before));
    await tester.pumpAndSettle();
    expect(height(), before);
    still();
  });

  testWidgets('with reduced motion everything is there at once', (
    tester,
  ) async {
    settings = const AppearanceSettings(reduceMotion: true);
    await pump(tester);
    final before = tester.getSize(find.byType(AppComposerArea)).height;
    update(() => bars = [bar('a'), bar('b')]);
    await tester.pump();
    expect(
      tester.getSize(find.byType(AppComposerArea)).height,
      before + 60 + AppComposerArea.gap,
    );
    final opacity = tester.widget<Opacity>(
      find.ancestor(of: find.text('a full'), matching: find.byType(Opacity)),
    );
    expect(opacity.opacity, 1);
    await tester.tapAt(tester.getCenter(find.text('1 more')));
    await tester.pump();
    expect(find.text('b full'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    // Only the press itself still answers.
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('what is there from the beginning does not move in', (
    tester,
  ) async {
    bars = [bar('a')];
    await pump(tester);
    expect(
      tester
          .widget<Opacity>(
            find.ancestor(
              of: find.text('a full'),
              matching: find.byType(Opacity),
            ),
          )
          .opacity,
      1,
    );
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('with little room a bar is one line, and the rest scrolls', (
    tester,
  ) async {
    bars = [bar('a', height: 160), bar('b', height: 100), bar('c')];
    maxHeight = 290;
    await pump(tester);
    expect(find.text('a full'), findsOneWidget);
    // Opening leaves it as it is, and the others take what is left.
    update(() => isOpen = true);
    await tester.pumpAndSettle();
    expect(find.text('a full'), findsOneWidget);
    expect(find.text('b tight'), findsOneWidget);
    expect(find.text('c tight'), findsOneWidget);
    double height() => tester.getSize(find.byType(AppComposerArea)).height;
    expect(height(), lessThanOrEqualTo(290));
    await tester.drag(find.text('b tight'), const Offset(0, 80));
    await tester.pumpAndSettle();
    expect(find.text('c tight').hitTestable(), findsOneWidget);
    update(() => maxHeight = 180);
    await tester.pumpAndSettle();
    expect(find.text('a tight'), findsOneWidget);
    expect(height(), lessThanOrEqualTo(180));
    update(() => isOpen = false);
    // A long text leaves one line for the bar, and scrolls itself.
    text.text = 'line\n' * 9;
    await tester.pumpAndSettle();
    expect(find.text('a tight'), findsOneWidget);
    expect(height(), lessThanOrEqualTo(180));
    // Nothing is less than a line of each.
    update(() => maxHeight = 0);
    await tester.pumpAndSettle();
    expect(find.text('a tight').hitTestable(), findsOneWidget);
    expect(field(tester).height, greaterThanOrEqualTo(54));
  });

  testWidgets('a bar that is higher than it said is measured', (tester) async {
    bars = [
      AppComposerBar(
        id: 'a',
        name: 'about a',
        room: 50,
        build: (_, {required isTight}) => SizedBox(
          height: isTight ? 44 : 300,
          child: Text(isTight ? 'a tight' : 'a full'),
        ),
      ),
      bar('b'),
    ];
    maxHeight = 250;
    await pump(tester);
    await tester.pump();
    expect(find.text('a tight'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('a tight'), findsOneWidget);
    update(() => maxHeight = 500);
    await tester.pumpAndSettle();
    expect(find.text('a full'), findsOneWidget);
    // With so little left, the others could not be seen beside it.
    update(() => maxHeight = 380);
    await tester.pumpAndSettle();
    expect(find.text('a full'), findsOneWidget);
    update(() => isOpen = true);
    await tester.pumpAndSettle();
    expect(find.text('a tight'), findsOneWidget);
    // Then there is room for all of it.
    expect(find.text('b full').hitTestable(), findsOneWidget);
  });

  AppComposerBar said(String id, double room, double height) => AppComposerBar(
    id: id,
    name: id,
    room: room,
    build: (_, {required isTight}) => SizedBox(
      height: isTight ? 44 : height,
      child: Text('$id ${isTight ? 'tight' : 'full'}'),
    ),
  );

  testWidgets('a bar that is lower than it said is shown in full', (
    tester,
  ) async {
    bars = [said('a', 168, 60), said('b', 168, 60)];
    maxHeight = 200;
    await pump(tester);
    // Nobody sees it before it is measured.
    double opacity() => tester
        .widget<Opacity>(
          find.ancestor(
            of: find.text('a full'),
            matching: find.byType(Opacity),
          ),
        )
        .opacity;
    expect(opacity(), 0);
    await tester.pump();
    expect(opacity(), 1);
    // Also after the width has changed, once it stands still.
    bars = [said('a', 300, 130)];
    await pump(tester);
    await tester.pumpAndSettle();
    expect(find.text('a full'), findsOneWidget);
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1500, 1800);
    maxHeight = 150;
    await pump(tester);
    await tester.pumpAndSettle();
    expect(find.text('a tight'), findsOneWidget);
    bars = [said('a', 300, 60)];
    tester.view.physicalSize = const Size(1800, 1800);
    await pump(tester);
    await tester.pump(AppDurations.base * 2);
    await tester.pumpAndSettle();
    expect(find.text('a full'), findsOneWidget);
  });

  testWidgets('what takes the place of another is there at once', (
    tester,
  ) async {
    await pump(tester);
    double shown() => find
        .byType(Text)
        .evaluate()
        .where((e) => (e.widget as Text).data!.endsWith(' full'))
        .map((e) => e.findAncestorWidgetOfExactType<Opacity>()!.opacity)
        .fold(0, (a, b) => a + b);
    update(() => bars = [bar('a')]);
    await tester.pump();
    expect(shown(), 0, reason: 'the first one rises');
    await tester.pumpAndSettle();
    expect(shown(), 1);
    // A warning comes and goes, also in the middle of it.
    for (final wait in const [16, 400]) {
      for (final next in [
        [bar('b', height: 100), bar('a')],
        [bar('a')],
      ]) {
        update(() => bars = next);
        for (var i = 0; i < 6; i++) {
          await tester.pump(Duration(milliseconds: i == 0 ? 0 : wait ~/ 5));
          expect(shown(), 1);
        }
      }
    }
  });

  testWidgets('the list shows what is new, however little room there is', (
    tester,
  ) async {
    bars = [for (final id in 'abcd'.split('')) bar(id)];
    maxHeight = 0;
    await pump(tester);
    Rect words(String id) => tester.getRect(find.text('$id tight'));
    Rect list() => tester.getRect(
      find
          .ancestor(
            of: find.text('b tight'),
            matching: find.byType(SingleChildScrollView),
          )
          .first,
    );
    update(() => isOpen = true);
    await tester.pumpAndSettle();
    expect(find.text('a tight').hitTestable(), findsOneWidget);
    expect(list().height, greaterThanOrEqualTo(30));
    expect(
      list().overlaps(tester.getRect(find.byKey(const ValueKey('bar b')))),
      isTrue,
    );
    for (final id in ['d', 'c', 'b']) {
      reveal = id;
      await pump(tester);
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byKey(ValueKey('bar $id')));
      expect(list().contains(bar.center), isTrue, reason: id);
    }
    expect(words('b').height, greaterThan(0));
    // A line that does not fit is cut in its middle, not at its edge.
    for (var room = 160.0; room < 340; room += 7) {
      maxHeight = room;
      reveal = null;
      await pump(tester);
      await tester.pumpAndSettle();
      if (find.text('b tight').evaluate().isEmpty) continue;
      final height = list().height;
      final rest = height % 52;
      expect(
        height < 52 || rest < 0.01 || rest > 20,
        isTrue,
        reason: '$room: $height',
      );
    }
  });

  testWidgets('the button says that something in it matters', (tester) async {
    final semantics = tester.ensureSemantics();
    Finder sign() => find.byWidgetPredicate(
      (w) => w is AppIcon && w.icon == AppIcons.warning,
    );
    bars = [bar('a'), bar('b')];
    await pump(tester);
    expect(sign(), findsNothing);
    bars = [
      bar('a'),
      AppComposerBar(
        id: 'b',
        name: 'not sent',
        warns: true,
        build: (_, {required isTight}) => const SizedBox(height: 44),
      ),
    ];
    await pump(tester);
    expect(sign(), findsOneWidget);
    expect(find.bySemanticsLabel('1 more: not sent'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('from right to left the button is on the left', (tester) async {
    bars = [bar('a'), bar('b')];
    await pump(tester, direction: TextDirection.rtl);
    final button = tester.getRect(
      find
          .ancestor(of: find.text('1 more'), matching: find.byType(AppGlass))
          .first,
    );
    expect(button.left, lessThan(60));
    expect(
      tester.getRect(find.byKey(const ValueKey('bar a'))).left,
      button.right + AppComposerArea.gap,
    );
  });

  testWidgets('a bar with the keyboard is not taken away', (tester) async {
    bars = [bar('a', canFocus: true)];
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final button = Focus.of(tester.element(find.text('act a')));
    expect(button.hasFocus, isTrue);
    update(() => bars = [bar('b'), bar('a', canFocus: true)]);
    await tester.pumpAndSettle();
    expect(toggles, [true]);
    expect(find.text('b full'), findsOneWidget);
    expect(button.hasFocus, isTrue);
    expect(Focus.of(tester.element(find.text('act a'))), button);
  });

  testWidgets(
    'tabs lie at the field, and a panel where the keyboard is',
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.linux,
    }),
    (tester) async {
      bars = [bar('a')];
      tabs = lanes();
      panel = const SizedBox(key: ValueKey('panel'), height: 90);
      await pump(tester);
      final row = tester.getRect(find.byType(AppLaneTabs));
      final sheet = tester.getRect(find.byKey(const ValueKey('panel')));
      expect(row.bottom, field(tester).top);
      expect(topOf(tester, 'a'), lessThan(row.top));
      isTouchPlatform
          ? expect(sheet.top, field(tester).bottom)
          : expect(sheet.bottom, lessThanOrEqualTo(topOf(tester, 'a')));
    },
  );

  testWidgets('with tabs, the bars and a long text keep to the same height', (
    tester,
  ) async {
    bars = [bar('a', height: 200)];
    text.text = 'line\n' * 12;
    for (final (room, large) in [(400.0, 1.0), (240.0, 1.0), (300.0, 1.3)]) {
      maxHeight = room;
      settings = AppearanceSettings(textScale: large);
      for (final now in [null, lanes()]) {
        tabs = now;
        await pump(tester);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(AppComposerArea)).height,
          lessThanOrEqualTo(room),
          reason: '$room $large ${now != null}',
        );
      }
      // The tabs are whole, whatever else gives way.
      expect(
        tester.getSize(find.byType(AppLaneTabs)).height,
        greaterThanOrEqualTo(AppControlSizes.touch),
      );
    }
    expect(tester.takeException(), isNull);
  });
}
