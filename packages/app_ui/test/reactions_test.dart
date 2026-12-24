// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late BuildContext inside;

  Widget app(Widget child, {bool reduced = false}) => WidgetsApp(
    color: AppColors.light.accent,
    localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
    builder: (_, child) => AppTheme(
      settings: AppearanceSettings(
        textScale: 1.3,
        reduceMotion: reduced,
        reduceTransparency: reduced,
      ),
      child: child!,
    ),
    pageRouteBuilder: <T>(route, builder) => PageRouteBuilder<T>(
      settings: route,
      pageBuilder: (context, _, _) => builder(context),
    ),
    home: Builder(
      builder: (context) {
        inside = context;
        return child;
      },
    ),
  );

  const long = AppBubble(
    text: 'A message that is longer than the screen. ',
    isMine: true,
    semanticLabel: 'long',
  );

  group('the menu of a message', () {
    Future<List<String>> open(
      WidgetTester tester, {
      required Size size,
      required Rect place,
      bool reduced = false,
    }) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      addTearDown(tester.view.reset);
      final done = <String>[];
      await tester.pumpWidget(app(const SizedBox(), reduced: reduced));
      unawaited(
        showAppMessageMenu(
          inside,
          place: place,
          bubble: long,
          atEnd: true,
          closeLabel: 'Close',
          reactions: AppReactionChoice(
            symbols: const ['1', '2', '3', '4', '5', '6'],
            label: 'React',
            moreLabel: 'More',
            onSymbol: (symbol, _) => done.add(symbol),
            onMore: (_) => done.add('more'),
          ),
          entries: [
            for (var i = 0; i < 9; i++)
              AppContextMenuEntry(
                'Entry $i',
                AppIcons.copy,
                () => done.add('entry $i'),
              ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      return done;
    }

    for (final (name, size, place) in [
      (
        'high up',
        const Size(320, 500),
        const Rect.fromLTWH(80, -300, 220, 900),
      ),
      ('low', const Size(390, 844), const Rect.fromLTWH(150, 800, 220, 300)),
      (
        'in a wide window',
        const Size(900, 380),
        const Rect.fromLTWH(600, 200, 280, 60),
      ),
    ]) {
      for (final reduced in [true, false]) {
        testWidgets('fits $name, reduced $reduced', (tester) async {
          final done = await open(
            tester,
            size: size,
            place: place,
            reduced: reduced,
          );
          final room = Offset.zero & size;
          for (final part in [find.text('1'), find.text('Entry 0')]) {
            final rect = tester.getRect(part);
            expect(room.contains(rect.topLeft), isTrue);
            expect(room.contains(rect.bottomRight), isTrue);
          }
          // The last one can be scrolled to.
          await tester.ensureVisible(find.text('Entry 8'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Entry 8'));
          await tester.pumpAndSettle();
          expect(done, ['entry 8']);
          expect(find.text('Entry 0'), findsNothing);
        });
      }
    }

    testWidgets('closes with Esc and beside it, and does nothing', (
      tester,
    ) async {
      for (final close in [
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        () => tester.tapAt(const Offset(20, 300)),
      ]) {
        final done = await open(
          tester,
          size: const Size(800, 700),
          place: const Rect.fromLTWH(500, 200, 200, 60),
        );
        expect(find.text('Entry 0'), findsOneWidget);
        await close();
        await tester.pumpAndSettle();
        expect(find.text('Entry 0'), findsNothing);
        expect(done, isEmpty);
      }
    });
  });

  group('an emoji flies', () {
    testWidgets('and arrives', (tester) async {
      await tester.pumpWidget(app(const SizedBox()));
      var hasArrived = false;
      unawaited(
        flyEmoji(
          inside,
          symbol: 'X',
          from: const Rect.fromLTWH(10, 400, 40, 40),
          to: const Rect.fromLTWH(500, 100, 30, 26),
        ).then((_) => hasArrived = true),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.text('X'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(hasArrived, isTrue);
      expect(find.text('X'), findsNothing);
    });

    testWidgets('but not with reduced motion', (tester) async {
      await tester.pumpWidget(app(const SizedBox(), reduced: true));
      unawaited(flyEmoji(inside, symbol: 'X', from: Rect.zero, to: Rect.zero));
      await tester.pump();
      expect(find.text('X'), findsNothing);
    });
  });

  group('AppSwipeToReply', () {
    late int replies;

    Future<void> pump(WidgetTester tester, {bool reduced = false}) {
      replies = 0;
      return tester.pumpWidget(
        app(
          reduced: reduced,
          Center(
            child: AppSwipeToReply(
              towardsEnd: true,
              onReply: () => replies++,
              child: const SizedBox(width: 200, height: 60, child: Text('M')),
            ),
          ),
        ),
      );
    }

    for (final reduced in [true, false]) {
      testWidgets('counts from a point on, and comes back ($reduced)', (
        tester,
      ) async {
        await pump(tester, reduced: reduced);
        final home = tester.getTopLeft(find.text('M'));
        await tester.dragFrom(const Offset(100, 300), const Offset(40, 0));
        await tester.pumpAndSettle();
        expect(replies, 0);
        await tester.dragFrom(const Offset(100, 300), const Offset(160, 0));
        await tester.pumpAndSettle();
        expect(replies, 1);
        expect(tester.getTopLeft(find.text('M')).dx, closeTo(home.dx, 0.5));
      });
    }

    testWidgets('leaves the edge, a mouse and the list alone', (tester) async {
      await pump(tester);
      // From the edge the page goes back.
      await tester.dragFrom(const Offset(8, 300), const Offset(200, 0));
      await tester.dragFrom(
        const Offset(100, 300),
        const Offset(200, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.dragFrom(const Offset(100, 300), const Offset(20, 200));
      await tester.dragFrom(const Offset(300, 300), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(replies, 0);
    });
  });

  testWidgets('reactions reach over the edge of the message', (tester) async {
    var presses = 0;
    await tester.pumpWidget(
      app(
        Align(
          alignment: Alignment.topLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 100, width: 100),
              AppReactions(
                onDetails: () {},
                reactions: [
                  AppReaction(
                    symbol: 'X',
                    count: 2,
                    isMine: false,
                    label: 'X',
                    onPressed: () => presses++,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    final chip = tester.getRect(find.byType(AppPressable));
    expect(chip.top, lessThan(100));
    // Also in the part that lies on the message.
    await tester.tapAt(chip.topCenter + const Offset(0, 2));
    expect(presses, 1);
  });

  testWidgets('the emoji picker goes on after the search field', (
    tester,
  ) async {
    await tester.pumpWidget(app(const SizedBox()));
    final chosen = <String>[];
    unawaited(
      showAppEmojiPicker(
        inside,
        place: const Rect.fromLTWH(300, 300, 40, 40),
        groups: Future.value([
          AppEmojiGroup('Animals', [
            AppEmoji('a', 'cat', 'pet'),
            AppEmoji('b', 'dog', 'pet friend'),
          ]),
        ]),
        texts: (
          title: 'Emoji',
          search: 'Search',
          clear: 'Clear',
          recent: 'Recently used',
          nothing: 'Nothing',
          failed: 'Failed',
          close: 'Close',
        ),
        onSymbol: (symbol, _) => chosen.add(symbol),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'fr');
    await tester.pump();
    expect(find.text('a'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chosen, ['b']);
  });

  test('a whole word comes before a part of one', () {
    final groups = [
      AppEmojiGroup('All', [
        AppEmoji('1', 'Catalogue', ''),
        AppEmoji('2', 'Scatter', ''),
        AppEmoji('3', 'Face of a cat', ''),
        AppEmoji('4', 'Cat', ''),
        AppEmoji('5', 'Lion', 'cat animal'),
      ]),
    ];
    expect(findEmoji(groups, 'cat').take(4).map((e) => e.symbol), [
      '4',
      '3',
      '5',
      '1',
    ]);
  });

  testWidgets('the emoji picker shows the last ones and jumps to a group', (
    tester,
  ) async {
    await tester.pumpWidget(app(const SizedBox()));
    unawaited(
      showAppEmojiPicker(
        inside,
        place: const Rect.fromLTWH(300, 300, 40, 40),
        groups: Future.value([
          for (final group in ['A', 'B', 'C'])
            AppEmojiGroup(group, [
              for (var i = 0; i < 200; i++)
                AppEmoji('$group$i', '$group $i', ''),
            ]),
        ]),
        recent: ['C7', 'unknown', 'A3'],
        texts: (
          title: 'Emoji',
          search: 'Search',
          clear: 'Clear',
          recent: 'Recently used',
          nothing: 'Nothing',
          failed: 'Failed',
          close: 'Close',
        ),
        onSymbol: (_, _) {},
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Recently used'), findsOneWidget);
    expect(find.text('C7').hitTestable(), findsOneWidget);
    expect(find.text('C1').hitTestable(), findsNothing);
    await tester.tap(find.bySemanticsLabel('C'));
    await tester.pumpAndSettle();
    expect(find.text('C1').hitTestable(), findsOneWidget);
  });
}
