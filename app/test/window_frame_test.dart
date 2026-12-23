// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/window/window_channel.dart';
import 'package:app/src/window/window_frame.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('app/window');
  late List<MethodCall> calls;
  late Map<String, Object?>? state;

  Future<void> pump(WidgetTester tester, {bool isLocked = false}) async {
    calls = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      state == null
          ? null
          : (call) async {
              calls.add(call);
              return call.method == 'state' ? state : null;
            },
    );
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, _) => AppTheme(
          settings: const AppearanceSettings(),
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            enabled: !isLocked,
            child: const WindowFrame(
              child: Focus(autofocus: true, child: SizedBox.expand()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(
    () => state = {
      'right': ['minimize', 'maximize', 'close'],
      'drag': true,
    },
  );

  List<String> names() => [
    for (final call in calls)
      if (!{'state', 'paint', 'ready'}.contains(call.method)) call.method,
  ];

  testWidgets('tells the runner the colours after the first frame', (
    tester,
  ) async {
    await pump(tester);
    final paint = calls.singleWhere((call) => call.method == 'paint');
    expect(paint.arguments, {
      'background': AppColors.light.window.toARGB32(),
      'radius': AppRadii.l,
      'dark': false,
      'captionWidth': AppSizes.windowCaptionWidth,
      'captionHeight': AppSizes.windowCaptionHeight,
    });
  });

  for (final isLocked in [false, true]) {
    testWidgets('the controls work, locked: $isLocked', (tester) async {
      await pump(tester, isLocked: isLocked);
      for (final control in AppWindowControl.values) {
        await tester.tap(find.byKey(ValueKey(control)));
      }
      expect(names(), ['minimize', 'maximize', 'close']);
    });
  }

  testWidgets('follows the runner; in full screen the control leaves it', (
    tester,
  ) async {
    await pump(tester);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        MethodCall('state', {...state!, 'fullScreen': true}),
      ),
      null,
    );
    await tester.pumpAndSettle();
    final texts = AppLocalizations.of(
      tester.element(find.byType(AppWindowFrame)),
    );
    expect(
      tester
          .widget<AppPressable>(
            find.byKey(const ValueKey(AppWindowControl.maximize)),
          )
          .label,
      texts.windowLeaveFullScreen,
    );
    await tester.tap(find.byKey(const ValueKey(AppWindowControl.maximize)));
    expect(names(), ['fullScreen']);
  });

  testWidgets('a late first answer does not undo a newer report', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final answer = Completer<Object?>();
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'state' ? answer.future : null,
    );
    final window = WindowChannel();
    addTearDown(window.dispose);
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('state', {'active': true, 'maximized': true}),
      ),
      null,
    );
    answer.complete({'active': false});
    await tester.pump();
    expect(window.value.isActive, isTrue);
    expect(window.value.isMaximized, isTrue);
  });

  testWidgets('the shortcuts are actions', (tester) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    expect(names(), ['fullScreen']);
  });

  testWidgets('a system without window code shows the app as it is', (
    tester,
  ) async {
    state = null;
    await pump(tester);
    expect(find.byType(AppPressable), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    expect(tester.takeException(), isNull);
  });
}
