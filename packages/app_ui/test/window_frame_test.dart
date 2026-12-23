// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _all = [
  AppWindowControl.minimize,
  AppWindowControl.maximize,
  AppWindowControl.close,
];
const _linux = AppWindowState(right: _all, canDrag: true, isRounded: true);
const _windows = AppWindowState(
  right: _all,
  canDrag: true,
  style: AppWindowStyle.caption,
);
const _mac = AppWindowState(
  systemControls: Rect.fromLTRB(19, 19, 79, 33),
  canDrag: true,
);

void main() {
  late List<String> log;
  setUp(() => log = []);

  Widget frame(
    AppWindowState state, {
    Widget child = const SizedBox.expand(),
    MediaQueryData media = const MediaQueryData(size: Size(420, 520)),
    bool isEnabled = true,
  }) => WidgetsApp(
    color: AppColors.light.accent,
    builder: (_, _) => MediaQuery(
      data: media,
      child: AppTheme(
        settings: const AppearanceSettings(),
        child: AppWindowFrame(
          state: state,
          commands: {
            for (final control in AppWindowControl.values)
              control: (
                label: control.name,
                onPressed: isEnabled ? () => log.add(control.name) : null,
              ),
          },
          onDrag: () => log.add('drag'),
          onClick: (click) => log.add(click.name),
          child: child,
        ),
      ),
    ),
  );

  void small(WidgetTester tester) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(420, 520);
    addTearDown(tester.view.reset);
  }

  Finder control(AppWindowControl control) => find.byKey(ValueKey(control));

  Color? ground(WidgetTester tester, AppWindowControl which) =>
      (tester
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: control(which),
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration)
          .color;

  group('space', () {
    late EdgeInsets padding;
    late AppWindowSpace space;
    final probe = Builder(
      builder: (context) {
        padding = MediaQuery.paddingOf(context);
        space = AppWindowSpace.of(context);
        return const SizedBox.expand();
      },
    );

    testWidgets('a phone keeps the safe area of its system', (tester) async {
      await tester.pumpWidget(
        frame(
          const AppWindowState(),
          media: const MediaQueryData(padding: EdgeInsets.only(top: 47)),
          child: probe,
        ),
      );
      expect(padding, const EdgeInsets.only(top: 47));
      expect((space.left, space.right, space.top), (0, 0, 47));
      expect(find.byType(AppPressable), findsNothing);
      await tester.dragFrom(const Offset(200, 20), const Offset(0, 60));
      expect(log, isEmpty);
    });

    testWidgets('covers what is drawn, whoever draws it', (tester) async {
      small(tester);
      for (final state in [_linux, _windows]) {
        await tester.pumpWidget(frame(state, child: probe));
        await tester.pumpAndSettle();
        final first = tester.getRect(control(AppWindowControl.minimize));
        expect(420 - space.right, lessThanOrEqualTo(first.left + 4));
        expect(padding.top, greaterThanOrEqualTo(first.bottom - 4));
        expect(space.bottom, padding.top);
        expect(space.centre, first.center.dy);
        expect(space.left, 0);
      }
      await tester.pumpWidget(frame(_mac, child: probe));
      expect((space.left, space.right, space.top), (79, 0, 0));
      expect(padding.top, 33);
      expect((space.bottom, space.centre), (33, 26));
    });

    testWidgets('a row stands on the line of the controls beside it', (
      tester,
    ) async {
      small(tester);
      const row = Key('row');
      Future<Rect> show(
        AppWindowState state,
        double height, {
        double safeTop = 0,
      }) async {
        await tester.pumpWidget(
          frame(
            state,
            media: MediaQueryData(padding: EdgeInsets.only(top: safeTop)),
            child: Align(
              alignment: Alignment.topLeft,
              child: AppWindowRow(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: SizedBox(key: row, height: height, width: 1000),
              ),
            ),
          ),
        );
        return tester.getRect(find.byKey(row));
      }

      expect(await show(_mac, 42), const Rect.fromLTRB(93, 5, 406, 47));
      // Too high for the line: it stays in the window and grows downwards.
      expect((await show(_mac, 60)).top, 4);
      expect((await show(_linux, 52)).center.dy, AppSizes.windowControlCentre);
      final beside = await show(_windows, 40);
      expect(beside.center.dy, AppSizes.windowCaptionHeight / 2);
      expect(beside.right, 420 - 3 * AppSizes.windowCaptionWidth - 14);
      // The controls of a tablet stand beside its status bar.
      const tablet = AppWindowState(
        systemControls: Rect.fromLTRB(0, 0, 80, 64),
      );
      expect((await show(tablet, 42, safeTop: 10)).center.dy, 35);
      // A phone has nothing beside it.
      expect((await show(const AppWindowState(), 52, safeTop: 47)).top, 57);
    });

    testWidgets('a column gets only the controls above it', (tester) async {
      Widget columns(AppWindowState state) => frame(
        state,
        child: Row(
          children: [
            Expanded(
              child: AppWindowColumn(isLeftmost: true, top: 10, child: probe),
            ),
            const Expanded(
              child: AppWindowColumn(isRightmost: true, child: SizedBox()),
            ),
          ],
        ),
      );
      await tester.pumpWidget(columns(_mac));
      expect(padding.top, 23);
      expect(space.centre, 16);
      await tester.pumpWidget(columns(_linux));
      expect(padding.top, 0);
      expect(space.centre, AppSizes.windowControlCentre);
    });
  });

  testWidgets('no change of the window throws away the state below', (
    tester,
  ) async {
    var isDark = false;
    Future<void> show(AppWindowState state) => tester.pumpWidget(
      frame(
        state,
        media: MediaQueryData(
          platformBrightness: isDark ? Brightness.dark : Brightness.light,
        ),
        child: _Probe(onInit: () => log.add('started')),
      ),
    );
    for (isDark in [false, true]) {
      await show(_linux);
      await show(
        const AppWindowState(right: _all, canDrag: true, isMaximized: true),
      );
      await show(const AppWindowState(right: _all, isFullScreen: true));
      await show(const AppWindowState(left: _all, isRounded: true));
      await show(const AppWindowState());
      await show(_mac);
      await show(_windows);
    }
    expect(log, ['started']);
  });

  group('controls', () {
    testWidgets('follow the order and side of the desktop', (tester) async {
      small(tester);
      await tester.pumpWidget(
        frame(
          const AppWindowState(
            left: [AppWindowControl.close, AppWindowControl.minimize],
            right: [AppWindowControl.maximize],
          ),
        ),
      );
      final close = tester.getCenter(control(AppWindowControl.close));
      final minimize = tester.getCenter(control(AppWindowControl.minimize));
      expect(close.dx, AppSizes.windowControlCentre);
      expect(minimize.dx, greaterThan(close.dx));
      expect(
        tester.getCenter(control(AppWindowControl.maximize)).dx,
        420 - AppSizes.windowControlCentre,
      );
    });

    testWidgets('are named and run their command', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(frame(_linux));
      for (final which in _all) {
        expect(
          tester.getSemantics(find.bySemanticsLabel(which.name)),
          isSemantics(isButton: true, hasTapAction: true),
        );
        await tester.tap(control(which));
      }
      expect(log, ['minimize', 'maximize', 'close']);
      semantics.dispose();
    });

    testWidgets('do nothing while disabled, and do not move the window', (
      tester,
    ) async {
      await tester.pumpWidget(frame(_linux, isEnabled: false));
      await tester.tap(control(AppWindowControl.close));
      expect(log, isEmpty);
    });

    testWidgets('are quiet while inactive until the pointer comes', (
      tester,
    ) async {
      const inactive = AppWindowState(right: _all, isActive: false);
      await tester.pumpWidget(frame(inactive));
      final quiet = ground(tester, AppWindowControl.close);
      expect(quiet, isNull);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(control(AppWindowControl.close)));
      await tester.pumpAndSettle();
      final hovered = ground(tester, AppWindowControl.close);
      expect(hovered, isNotNull);
      await mouse.down(tester.getCenter(control(AppWindowControl.close)));
      await tester.pumpAndSettle();
      expect(ground(tester, AppWindowControl.close), isNot(hovered));
      await mouse.up();
    }, variant: TargetPlatformVariant.desktop());

    // Whatever lies below shows through: a column, or the dimmed app behind a
    // dialog. A block in the colour of the window would stand out there.
    for (final state in [_linux, _windows]) {
      testWidgets('have no solid ground at rest: ${state.style.name}', (
        tester,
      ) async {
        for (final isActive in [true, false]) {
          await tester.pumpWidget(
            frame(
              AppWindowState(
                right: _all,
                style: state.style,
                isActive: isActive,
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final which in _all) {
            expect(ground(tester, which)?.a ?? 0, lessThan(0.3));
          }
        }
      });
    }

    testWidgets('reach the corner in a window that fills the screen', (
      tester,
    ) async {
      small(tester);
      Offset centre(AppWindowControl which) => tester.getCenter(
        find.descendant(
          of: control(which),
          matching: find.byType(AnimatedContainer),
        ),
      );
      await tester.pumpWidget(frame(_linux));
      final before = _all.map(centre).toList();
      await tester.tapAt(const Offset(419, 1));
      expect(log, isEmpty);
      for (final style in AppWindowStyle.values) {
        log.clear();
        await tester.pumpWidget(
          frame(
            AppWindowState(
              right: _all,
              style: style,
              canDrag: true,
              isMaximized: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (style == AppWindowStyle.round) {
          expect(_all.map(centre), before);
        }
        await tester.tapAt(const Offset(419, 1));
        await tester.tapAt(Offset(centre(AppWindowControl.minimize).dx, 1));
        expect(log, ['close', 'minimize']);
      }
      log.clear();
      await tester.pumpWidget(
        frame(
          const AppWindowState(
            left: [AppWindowControl.close],
            isFullScreen: true,
          ),
        ),
      );
      await tester.tapAt(const Offset(1, 1));
      // The way out of full screen stands before it.
      expect(log, ['maximize']);
    });

    testWidgets('say their name when the pointer rests on them', (
      tester,
    ) async {
      small(tester);
      await tester.pumpWidget(frame(_linux));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(control(AppWindowControl.close)));
      await tester.pump();
      expect(find.text('close'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final name = tester.getRect(find.text('close'));
      expect(name.right, lessThan(420));
      expect(
        name.top,
        greaterThan(tester.getRect(control(AppWindowControl.close)).bottom - 4),
      );
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('that touch the edge do not shrink away from it', (
      tester,
    ) async {
      for (final state in [_linux, _windows]) {
        await tester.pumpWidget(frame(state));
        final press = await tester.press(
          control(AppWindowControl.close),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(
          tester
              .widget<AnimatedScale>(
                find.descendant(
                  of: control(AppWindowControl.close),
                  matching: find.byType(AnimatedScale),
                ),
              )
              .scale,
          state == _windows ? 1 : lessThan(1),
        );
        await press.up();
      }
    });

    testWidgets('show what Windows reports for maximise', (tester) async {
      await tester.pumpWidget(frame(_windows));
      final quiet = ground(tester, AppWindowControl.maximize);
      await tester.pumpWidget(
        frame(
          const AppWindowState(
            right: _all,
            style: AppWindowStyle.caption,
            isMaximizeHovered: true,
          ),
        ),
      );
      expect(ground(tester, AppWindowControl.maximize), isNot(quiet));
    });

    testWidgets('can be reached with the keyboard from the content', (
      tester,
    ) async {
      await tester.pumpWidget(
        frame(
          _linux,
          // The app has its own layer for dialogs, which holds the focus.
          child: Navigator(
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (_, _, _) =>
                  const Focus(autofocus: true, child: SizedBox.expand()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      }
      expect(log, ['minimize', 'maximize', 'close']);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('offer a way out of full screen', (tester) async {
      await tester.pumpWidget(
        frame(
          const AppWindowState(
            right: [AppWindowControl.close],
            isFullScreen: true,
          ),
        ),
      );
      expect(control(AppWindowControl.maximize), findsOneWidget);
      // A tiling desktop wants none, in full screen neither.
      await tester.pumpWidget(frame(const AppWindowState(isFullScreen: true)));
      expect(find.byType(AppPressable), findsNothing);
    });

    testWidgets('keep their size with large text', (tester) async {
      small(tester);
      await tester.pumpWidget(frame(_linux));
      final before = tester.getRect(control(AppWindowControl.minimize));
      await tester.pumpWidget(
        frame(
          _linux,
          media: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        ),
      );
      expect(tester.getRect(control(AppWindowControl.minimize)), before);
      expect(tester.takeException(), isNull);
    });

    testWidgets('have an edge with high contrast, no motion if reduced', (
      tester,
    ) async {
      await tester.pumpWidget(
        frame(
          _linux,
          media: const MediaQueryData(
            highContrast: true,
            disableAnimations: true,
          ),
        ),
      );
      final face = tester.widget<AnimatedContainer>(
        find.descendant(
          of: control(AppWindowControl.close),
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect((face.decoration! as BoxDecoration).border, isNotNull);
      expect(face.duration, Duration.zero);
    });
  });

  group('the free area at the top', () {
    const mouse = PointerDeviceKind.mouse;

    testWidgets('moves the window', (tester) async {
      await tester.pumpWidget(frame(_linux));
      await tester.dragFrom(
        const Offset(100, 20),
        const Offset(30, 30),
        kind: mouse,
      );
      expect(log, ['drag']);
      log.clear();
      await tester.dragFrom(
        const Offset(100, AppSizes.windowBand + 1),
        const Offset(30, 30),
        kind: mouse,
      );
      expect(log, isEmpty);
    });

    testWidgets('stays put in full screen', (tester) async {
      await tester.pumpWidget(
        frame(const AppWindowState(canDrag: true, isFullScreen: true)),
      );
      await tester.dragFrom(const Offset(100, 20), const Offset(30, 30));
      expect(log, isEmpty);
    });

    testWidgets('leaves buttons and text fields alone', (tester) async {
      final text = TextEditingController();
      final focus = FocusNode();
      addTearDown(text.dispose);
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        frame(
          _linux,
          child: Align(
            alignment: Alignment.topLeft,
            child: Row(
              children: [
                AppPressable(
                  onPressed: () => log.add('button'),
                  label: 'button',
                  builder: (_, _) => const SizedBox(width: 60, height: 40),
                ),
                MouseRegion(
                  cursor: SystemMouseCursors.text,
                  child: SizedBox(
                    width: 100,
                    height: 40,
                    child: EditableText(
                      controller: text,
                      focusNode: focus,
                      style: const TextStyle(),
                      cursorColor: AppColors.light.text,
                      backgroundCursorColor: AppColors.light.text,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tapAt(const Offset(30, 20), kind: mouse);
      expect(log, ['button']);
      for (final x in [30.0, 110.0]) {
        log.clear();
        await tester.dragFrom(Offset(x, 20), const Offset(0, 30), kind: mouse);
        expect(log, isNot(contains('drag')));
      }
    });

    testWidgets('tells a double click from two clicks', (tester) async {
      await tester.pumpWidget(frame(_linux));
      Future<void> click(Offset at, Duration time) async {
        final gesture = await tester.createGesture(kind: mouse);
        await gesture.down(at, timeStamp: time);
        await gesture.up(timeStamp: time + const Duration(milliseconds: 20));
        await gesture.removePointer();
      }

      const ms = Duration(milliseconds: 1);
      await click(const Offset(100, 20), ms * 1000);
      await click(const Offset(100, 20), ms * 2000);
      expect(log, isEmpty);
      await click(const Offset(100, 20), ms * 2200);
      expect(log, ['twice']);
      // The third click does not make a second double click.
      await click(const Offset(100, 20), ms * 2400);
      expect(log, ['twice']);
    });

    testWidgets('hands the other buttons to the system', (tester) async {
      await tester.pumpWidget(frame(_linux));
      await tester.tapAt(
        const Offset(100, 20),
        buttons: kSecondaryMouseButton,
        kind: mouse,
      );
      await tester.tapAt(
        const Offset(100, 20),
        buttons: kMiddleMouseButton,
        kind: mouse,
      );
      expect(log, ['right', 'middle']);
    });
  });

  test('reads what a runner sends and ignores what it does not know', () {
    final state = AppWindowState.fromMap(const {
      'left': ['close', 'icon'],
      'right': 7,
      'style': 'caption',
      'systemControls': [1, 2.5, 3, 4],
      'active': false,
      'doubleClick': -1,
    });
    expect(state.left, [AppWindowControl.close]);
    expect(state.right, isEmpty);
    expect(state.style, AppWindowStyle.caption);
    expect(state.systemControls, const Rect.fromLTRB(1, 2.5, 3, 4));
    expect(state.isActive, isFalse);
    expect(state.doubleClickTime, const Duration(milliseconds: 400));
    expect(AppWindowState.fromMap(const {}), const AppWindowState());
  });
}

class _Probe extends StatefulWidget {
  const _Probe({required this.onInit});

  final VoidCallback onInit;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
