// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' show Tristate;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  Widget child, {
  AppearanceSettings settings = const AppearanceSettings(),
  MediaQueryData media = const MediaQueryData(size: Size(400, 800)),
}) => WidgetsApp(
  color: AppColors.light.accent,
  builder: (_, _) => MediaQuery(
    data: media,
    child: AppTheme(
      settings: settings,
      child: Center(child: child),
    ),
  ),
);

void main() {
  testWidgets('a key that is held is one press', (tester) async {
    var presses = 0;
    await tester.pumpWidget(
      host(AppButton(label: 'Go', autofocus: true, onPressed: () => presses++)),
    );
    await tester.pump();
    for (final (i, key) in [
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.numpadEnter,
      LogicalKeyboardKey.space,
    ].indexed) {
      await tester.sendKeyDownEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      expect(presses, i + 1);
    }
  });

  group('AppTheme', () {
    Future<(AppThemeData, TextScaler)> read(
      WidgetTester tester, {
      AppearanceSettings settings = const AppearanceSettings(),
      MediaQueryData media = const MediaQueryData(),
    }) async {
      late AppThemeData data;
      late TextScaler scaler;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) {
              data = AppTheme.of(context);
              scaler = MediaQuery.textScalerOf(context);
              return const SizedBox();
            },
          ),
          settings: settings,
          media: media,
        ),
      );
      return (data, scaler);
    }

    testWidgets('follows the system until the person decides', (tester) async {
      const dark = MediaQueryData(platformBrightness: Brightness.dark);
      final (system, _) = await read(tester, media: dark);
      expect(system.colors, AppColors.dark);
      final (own, _) = await read(
        tester,
        media: dark,
        settings: const AppearanceSettings(brightness: Brightness.light),
      );
      expect(own.colors, AppColors.light);
    });

    testWidgets('reduced motion of the system cannot be overruled', (
      tester,
    ) async {
      final (data, _) = await read(
        tester,
        media: const MediaQueryData(disableAnimations: true),
      );
      expect(data.duration(AppDurations.slow), Duration.zero);
    });

    testWidgets('text scales multiply', (tester) async {
      final (_, scaler) = await read(
        tester,
        media: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        settings: const AppearanceSettings(textScale: 1.2),
      );
      expect(scaler.scale(10), closeTo(18, 1e-9));
    });

    testWidgets('roundness changes corners but not circles', (tester) async {
      final (data, _) = await read(
        tester,
        settings: const AppearanceSettings(radiusScale: 0),
      );
      expect(data.radius(AppRadii.m), BorderRadius.zero);
      expect(data.radius(AppRadii.full), BorderRadius.circular(AppRadii.full));
    });
  });

  group('AppButton', () {
    testWidgets('works with pointer, Enter and Space', (tester) async {
      var presses = 0;
      await tester.pumpWidget(
        host(
          AppButton(label: 'Send', autofocus: true, onPressed: () => presses++),
        ),
      );
      await tester.pump();
      await tester.tap(find.byType(AppButton));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(presses, 3);
    });

    testWidgets('reacts on touch down, before release', (tester) async {
      await tester.pumpWidget(host(AppButton(label: 'Send', onPressed: () {})));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Send')),
      );
      await tester.pump(kPressTimeout);
      expect(
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
        lessThan(1),
      );
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    });

    testWidgets('dims instead of moving with reduced motion', (tester) async {
      await tester.pumpWidget(
        host(
          AppButton(label: 'Send', onPressed: () {}),
          settings: const AppearanceSettings(reduceMotion: true),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Send')),
      );
      await tester.pump(kPressTimeout);
      expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0.7);
      await gesture.up();
    });

    testWidgets('does nothing while disabled, and says so', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        host(const AppButton(label: 'Send', autofocus: true, onPressed: null)),
      );
      await tester.tap(find.text('Send'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      final node = tester.getSemantics(find.byType(AppButton));
      expect(node.flagsCollection.isEnabled, Tristate.isFalse);
      semantics.dispose();
    });

    testWidgets('survives long texts at 130 % on a phone', (tester) async {
      await tester.pumpWidget(
        host(
          AppButton(
            label: 'Unterhaltung mit allen Teilnehmenden endgültig verlassen',
            onPressed: () {},
          ),
          media: const MediaQueryData(size: Size(320, 600)),
          settings: const AppearanceSettings(textScale: 1.3),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('AppIconButton is large enough for fingers and has a name', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      host(
        AppIconButton(
          icon: const SizedBox(),
          label: 'Lock',
          touch: true,
          onPressed: () {},
        ),
      ),
    );
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('AppSegmented has its words in the middle for a finger too', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        AppSegmented(
          options: const {1: 'One', 2: 'Two'},
          value: 1,
          touch: true,
          onChanged: (_) {},
        ),
      ),
    );
    final place = tester.getRect(find.byType(AppPressable).first);
    final word = tester.getRect(find.text('One'));
    expect(place.height, greaterThanOrEqualTo(AppControlSizes.touch));
    expect(word.center.dy, closeTo(place.center.dy, 0.5));
    expect(place.width, lessThan(120));
  });

  testWidgets('AppSegmented reports only real changes', (tester) async {
    final changes = <int>[];
    await tester.pumpWidget(
      host(
        AppSegmented(
          options: const {1: 'All', 2: 'Unread'},
          value: 1,
          onChanged: changes.add,
        ),
      ),
    );
    await tester.tap(find.text('All'));
    await tester.tap(find.text('Unread'));
    expect(changes, [2]);
  });
}
