// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The card of a poll by itself: nothing moves when the result comes, and
// nothing is said by colour alone.
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final shown = ValueNotifier<Widget>(const SizedBox());

  Future<void> show(
    WidgetTester tester, {
    bool hasResult = false,
    bool hasOwn = false,
    bool takesSeveral = false,
    bool onAccent = false,
    bool reduceMotion = false,
    String? ownNote,
    String? doubt,
    VoidCallback? onMore,
    VoidCallback? onShow,
  }) async {
    AppPollOption option(String text, double part, {bool wins = false}) =>
        AppPollOption(
          text: text,
          label: '$text in words',
          isOwn: hasOwn && wins,
          share: hasResult
              ? (text: '${(part * 100).round()}%', part: part, isWinner: wins)
              : null,
        );
    shown.value = Center(
      child: SizedBox(
        width: AppPoll.width,
        child: AppPoll(
          question: 'Question',
          rule: 'Rule',
          takesSeveral: takesSeveral,
          onAccent: onAccent,
          options: [option('First', 0.75, wins: true), option('Second', 0.25)],
          status: 'Status',
          ownNote: ownNote,
          doubt: doubt,
          moreLabel: 'More',
          onMore: onMore,
          showLabel: 'Show',
          onShow: onShow,
        ),
      ),
    );
    await tester.pumpWidget(
      WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, navigator) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: reduceMotion),
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: AppTheme(child: navigator!),
          ),
        ),
        onGenerateRoute: (settings) => PageRouteBuilder(
          settings: settings,
          // The page is built once, what is on it changes.
          pageBuilder: (_, _, _) => ValueListenableBuilder(
            valueListenable: shown,
            builder: (_, card, _) => card,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  final bars = find.byType(AnimatedFractionallySizedBox);
  double filled(WidgetTester tester) => tester
      .getSize(
        find.descendant(of: bars.first, matching: find.byType(DecoratedBox)),
      )
      .width;

  testWidgets('answers stay where they are when the result comes', (
    tester,
  ) async {
    await show(tester);
    await tester.pumpAndSettle();
    final before = tester.getRect(find.text('Second')).topLeft;
    final height = tester.getSize(find.byType(AppPoll)).height;
    await show(tester, hasResult: true);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Second')).topLeft, before);
    expect(tester.getSize(find.byType(AppPoll)).height, height);
    expect(filled(tester), tester.getSize(bars.first).width * 0.75);
  });

  testWidgets('bars grow, and with less motion they are there at once', (
    tester,
  ) async {
    for (final less in [false, true]) {
      await tester.pumpWidget(const SizedBox());
      await show(tester, reduceMotion: less);
      await tester.pumpAndSettle();
      await show(tester, hasResult: true, reduceMotion: less);
      await tester.pump(const Duration(milliseconds: 1));
      final whole = tester.getSize(bars.first).width * 0.75;
      expect(filled(tester), less ? whole : lessThan(whole));
      await tester.pumpAndSettle();
      expect(filled(tester), whole);
    }
  });

  testWidgets('each part is read by itself, an answer only in words', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      hasResult: true,
      hasOwn: true,
      ownNote: 'Own note',
      doubt: 'One doubt',
      onMore: () {},
    );
    await tester.pumpAndSettle();
    for (final label in [
      'Rule',
      'First in words',
      'Second in words',
      'Status',
      'Own note',
      'One doubt, More',
    ]) {
      expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
    }
    // The bubble says the question; the numbers are part of the words.
    for (final label in ['Question', 'First', '75%', 'One doubt']) {
      expect(find.bySemanticsLabel(label), findsNothing, reason: label);
    }
    semantics.dispose();
  });

  testWidgets('what is uncertain and the way to the rest are one target', (
    tester,
  ) async {
    var times = 0;
    final warning = find.byWidgetPredicate(
      (w) => w is AppIcon && w.icon == AppIcons.warning,
    );
    for (final doubt in ['One doubt', null]) {
      await show(tester, doubt: doubt, onMore: () => times++);
      final button = find.byType(AppPressable);
      expect(button, findsOneWidget);
      expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
      // Without a doubt there is nothing to warn of.
      expect(warning, doubt == null ? findsNothing : findsOneWidget);
      await tester.tap(button);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }
    expect(times, 4);
    await show(tester);
    expect(find.byType(AppPressable), findsNothing);
  });

  testWidgets('the way to the result is wide enough and opens by key', (
    tester,
  ) async {
    var times = 0;
    await show(tester, onShow: () => times++);
    final button = find.byType(AppPressable);
    expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    await tester.tap(button);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(times, 2);
    await show(tester);
    expect(button, findsNothing);
  });
}
