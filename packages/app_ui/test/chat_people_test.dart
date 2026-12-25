// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The components around people and chats: rows that swipe, menus, choices.
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class CountedHaptics implements AppHaptics {
  int marks = 0;

  @override
  void mark() => marks++;
}

void main() {
  late CountedHaptics haptics;
  setUp(() => haptics = CountedHaptics());

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    TextDirection direction = TextDirection.ltr,
    bool reduceMotion = false,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(400, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, navigator) => Directionality(
          textDirection: direction,
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion),
            child: ActionScope(
              registry: ActionRegistry(),
              keymap: Keymap.defaults,
              child: AppTheme(
                child: AppHapticsScope(haptics: haptics, child: navigator!),
              ),
            ),
          ),
        ),
        onGenerateRoute: (settings) => PageRouteBuilder(
          settings: settings,
          pageBuilder: (_, _, _) =>
              Align(alignment: Alignment.topCenter, child: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('a row that swipes', () {
    late List<String> done;
    setUp(() => done = []);

    Widget row() => AppSwipeActions(
      towardsEnd: AppSwipeAction(
        'Read',
        AppIcons.check,
        () => done.add('read'),
      ),
      towardsStart: AppSwipeAction(
        'Mute',
        AppIcons.bellOff,
        () => done.add('mute'),
      ),
      child: const SizedBox(
        width: 400,
        height: 60,
        child: ColoredBox(color: Color(0xFFFFFFFF)),
      ),
    );

    Future<TestGesture> pull(
      WidgetTester tester,
      double by, {
      double from = 200,
      PointerDeviceKind kind = PointerDeviceKind.touch,
    }) async {
      final finger = await tester.startGesture(Offset(from, 30), kind: kind);
      for (var i = 0; i < 20; i++) {
        await finger.moveBy(Offset(by / 20, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 200));
      return finger;
    }

    testWidgets('counts only from a point, marked once', (tester) async {
      await show(tester, row());
      var finger = await pull(tester, 70);
      expect(find.text('Read'), findsOneWidget);
      expect(haptics.marks, 0);
      await finger.up();
      await tester.pumpAndSettle();
      expect(done, isEmpty);
      expect(find.text('Read'), findsNothing);

      finger = await pull(tester, 160);
      expect(haptics.marks, 1);
      expect(done, isEmpty);
      await finger.up();
      await tester.pumpAndSettle();
      expect(done, ['read']);
    });

    testWidgets('going back takes it back', (tester) async {
      await show(tester, row());
      final finger = await pull(tester, -160);
      expect(find.text('Mute'), findsOneWidget);
      for (var i = 0; i < 12; i++) {
        await finger.moveBy(const Offset(10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(done, isEmpty);
    });

    testWidgets('is mirrored, and leaves the edge and the mouse alone', (
      tester,
    ) async {
      await show(tester, row(), direction: TextDirection.rtl);
      await (await pull(tester, 160)).up();
      await tester.pumpAndSettle();
      expect(done, ['mute']);
      await show(tester, row());
      await (await pull(tester, 160, from: 10)).up();
      await (await pull(tester, 160, kind: PointerDeviceKind.mouse)).up();
      await tester.pumpAndSettle();
      expect(done, ['mute']);
    });

    testWidgets('without motion it is back at once', (tester) async {
      await show(tester, row(), reduceMotion: true);
      await (await pull(tester, 160)).up();
      await tester.pump();
      expect(find.text('Read'), findsNothing);
      expect(done, ['read']);
    });
  });

  group('the menu of a chat', () {
    Widget tile(List<String> done) => Builder(
      builder: (context) => AppConversationTile(
        avatar: const SizedBox.square(dimension: 40),
        name: 'Ben',
        address: '@ben:example.org',
        preview: 'hello',
        time: '12:00',
        muted: true,
        mutedLabel: 'Muted',
        onPressed: () => done.add('open'),
        menuHint: 'show what is possible',
        spokenActions: {'Unmute': () => done.add('spoken')},
        onMenu: (place) => showAppContextMenu(
          context,
          place: place,
          label: 'Ben',
          closeLabel: 'Close',
          entries: [
            AppContextMenuEntry(
              'Unmute',
              AppIcons.bell,
              () => done.add('unmute'),
            ),
            AppContextMenuEntry('About', AppIcons.info, () => done.add('info')),
          ],
        ),
      ),
    );

    testWidgets('by right click, and with the keyboard', (tester) async {
      final done = <String>[];
      await show(tester, tile(done));
      await tester.tap(
        find.byType(AppConversationTile),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(done, ['info']);
      expect(find.text('About'), findsNothing);

      await tester.tap(
        find.byType(AppConversationTile),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('About'), findsNothing);
      expect(done, ['info']);
    });

    testWidgets('stays on the screen', (tester) async {
      await show(tester, tile([]));
      final context = tester.element(find.byType(AppConversationTile));
      showAppContextMenu(
        context,
        place: const Rect.fromLTWH(390, 590, 0, 0),
        label: 'Ben',
        closeLabel: 'Close',
        entries: [AppContextMenuEntry('About', AppIcons.info, () {})],
      ).ignore();
      await tester.pumpAndSettle();
      final menu = tester.getRect(find.byType(AppMenuEntries));
      expect(
        const Rect.fromLTWH(0, 0, 400, 600).contains(menu.topLeft),
        isTrue,
      );
      expect(menu.right, lessThanOrEqualTo(400));
      expect(menu.bottom, lessThanOrEqualTo(590));
    });

    testWidgets('a screen reader hears all of it and can do it', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final done = <String>[];
      await show(tester, tile(done));
      final node = tester.getSemantics(find.byType(AppConversationTile));
      final data = node.getSemanticsData();
      expect(data.label, 'Ben, @ben:example.org, Muted, hello, 12:00');
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect([
        for (final id in data.customSemanticsActionIds!)
          CustomSemanticsAction.getAction(id)!.label,
      ], contains('Unmute'));
      expect(data.hasAction(SemanticsAction.longPress), isTrue);
      semantics.dispose();
    });
  });

  testWidgets('choices start without one and say which is chosen', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    bool? value;
    await show(
      tester,
      StatefulBuilder(
        builder: (context, setState) => AppChoices<bool>(
          label: 'Encrypt?',
          value: value,
          choices: const [
            (value: false, title: 'No', text: 'readable'),
            (value: true, title: 'Yes', text: null),
          ],
          onChanged: (next) => setState(() => value = next),
        ),
      ),
    );
    expect(
      tester
          .widgetList<AppCheckMark>(find.byType(AppCheckMark))
          .any((mark) => mark.isOn),
      isFalse,
    );
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(
      tester.getSemantics(find.text('Yes')),
      isSemantics(isSelected: true, isButton: true),
    );
    semantics.dispose();
  });

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('the mark of a choice is in the middle of its line at $scale', (
      tester,
    ) async {
      await show(
        tester,
        AppTheme(
          settings: AppearanceSettings(textScale: scale),
          child: AppChoices<int>(
            label: 'How long?',
            value: 1,
            choices: const [
              (value: 1, title: 'One', text: null),
              (value: 2, title: 'Two', text: 'with an explanation'),
            ],
            onChanged: (_) {},
          ),
        ),
      );
      for (final (i, title) in ['One', 'Two'].indexed) {
        final line = tester.getRect(find.text(title));
        expect(line.height, closeTo(21 * scale, 1));
        expect(
          tester.getCenter(find.byType(AppCheckMark).at(i)).dy,
          closeTo(line.center.dy, 1),
        );
      }
    });
  }

  testWidgets('an ID is never cut, whoever chose it', (tester) async {
    final id = '@${'a' * 200}:evil.example';
    await show(
      tester,
      AppPersonRow(title: 'Ben', text: id, isWhole: true, onPressed: () {}),
    );
    expect(tester.widget<Text>(find.text(id)).maxLines, isNull);
    expect(
      tester.renderObject<RenderBox>(find.text(id)).size.height,
      greaterThan(60),
    );
  });
}
