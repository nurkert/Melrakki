// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/commands/shortcuts.dart';
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/window/app_menu.dart';
import 'package:app/src/window/window_frame.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  test('every shortcut can be shown in the menu', () {
    for (final action in AppAction.values) {
      final combo = action.defaultCombo(isApple: true);
      if (action == AppAction.copyMessage) continue;
      // Those of a workplace device have none until the user gives them some.
      expect(
        menuShortcut(combo),
        action.isForWorkplace ? isNull : isNotNull,
        reason: action.name,
      );
    }
    final lock = menuShortcut(AppAction.lock.defaultCombo(isApple: true))!;
    expect((lock.meta, lock.shift, lock.control), (true, true, false));
    expect(
      menuShortcut(KeyCombo.tryParse('F24'))!.trigger,
      LogicalKeyboardKey.f24,
    );
    expect(menuShortcut(null), isNull);
  });

  testWidgets(
    'on a Mac the menu and the window follow the app',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      var menu = <Object?, Object?>{};
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.menu, (call) async {
        if (call.method == 'Menu.isPluginAvailable') return true;
        if (call.method == 'Menu.setMenus') {
          menu = call.arguments as Map<Object?, Object?>;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.menu, null),
      );

      Map<Object?, Object?>? find(Object? within, String label) {
        final children = switch (within) {
          final List<Object?> list => list,
          {'children': final List<Object?> list} => list,
          final Map<Object?, Object?> map when identical(map, menu) => [
            ...map.values,
          ],
          _ => const <Object?>[],
        };
        for (final child in children) {
          if (child case final Map<Object?, Object?> entry
              when entry['label'] == label) {
            return entry;
          }
          if (find(child, label) case final found?) return found;
        }
        return null;
      }

      bool isEnabled(String label) => find(menu, label)!['enabled']! as bool;

      final app = await AppTester.create(tester);
      Map<Object?, Object?> painted() =>
          app.windowCalls.lastWhere((c) => c.method == 'paint').arguments
              as Map<Object?, Object?>;
      await app.createVault();
      app.newAccount = () => FakeAccount(
        chats: [chat('a', name: 'Ben Brandt')],
        messages: {
          'a': [message('hello')],
        },
      );
      await app.start();
      expect(painted()['dark'], isFalse);
      expect(isEnabled('New chat'), isFalse);
      expect(isEnabled('Lock'), isFalse);
      expect(find(menu, 'Paste'), isNotNull);

      await app.unlock();
      expect(isEnabled('New chat'), isTrue);
      expect(isEnabled('One page up'), isFalse);
      Future<void> choose(String label) async {
        await messenger.handlePlatformMessage(
          SystemChannels.menu.name,
          SystemChannels.menu.codec.encodeMethodCall(
            MethodCall('Menu.selectedCallback', find(menu, label)!['id']),
          ),
          (_) {},
        );
        await app.settle();
      }

      await choose('Next chat');
      expect(isEnabled('One page up'), isTrue);
      expect(isEnabled('Copy the text of the message'), isFalse);
      await choose('Previous message');
      expect(isEnabled('Copy the text of the message'), isTrue);

      // Changed keys stand there at once. While new ones are recorded, the
      // menu may not take them away.
      bool hasKeys(String label) =>
          find(menu, label)!.keys.any((key) => '$key'.startsWith('shortcut'));
      final shortcuts = app.container!.read(shortcutsProvider);
      expect(hasKeys('Next chat'), isTrue);
      shortcuts.isRecording = true;
      await app.settle();
      expect(hasKeys('Next chat'), isFalse);
      expect(hasKeys('Paste'), isFalse);
      shortcuts.isRecording = false;
      shortcuts.change(shortcuts.keymap.clear(AppAction.nextConversation));
      await app.settle();
      expect(hasKeys('Next chat'), isFalse);
      expect(hasKeys('Paste'), isTrue);

      await choose('Light or dark');
      expect(painted()['dark'], isTrue);
      expect(painted()['background'], AppColors.dark.window.toARGB32());

      await choose('Lock');
      expect(app.phase, isA<Locked>());
      expect(isEnabled('New chat'), isFalse);

      // Nobody has to unlock a window to close it.
      expect(isEnabled('Close window'), isTrue);
      await choose('Close window');
      expect(app.windowCalls.last.method, 'close');
    },
  );

  testWidgets(
    'the menu hears that there is a window',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final registry = ActionRegistry();
      var changes = 0;
      var state = <String, Object?>{'drag': false};
      const channel = MethodChannel('app/window');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => state);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        WidgetsApp(
          color: AppColors.light.accent,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (_, _) => AppTheme(
            child: ActionScope(
              registry: registry,
              keymap: Keymap.defaults,
              child: const WindowFrame(child: SizedBox.expand()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(registry.canRun(AppAction.closeWindow), isFalse);
      registry.onChanged = () => changes++;
      state = {'drag': true};
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('state', state)),
        null,
      );
      expect(registry.canRun(AppAction.closeWindow), isTrue);
      expect(changes, 1);
      registry.onChanged = null;
    },
  );

  testWidgets(
    'only what is at the corner keeps clear of the controls',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account = FakeAccount(
        chats: [chat('a', name: 'Ben Brandt')],
        messages: {
          'a': [message('hello')],
        },
      );
      await app.start();
      await app.unlock();
      await app.tap(find.text('Ben Brandt').first);

      Rect title() => tester.getRect(find.byType(AppTitlePill));
      final search = find.byType(AppSearchField);
      expect(title().top, lessThan(macControls.bottom));
      expect(
        tester.getRect(find.byType(ActionButton).first).top,
        greaterThanOrEqualTo(macControls.bottom),
      );
      expect(tester.getRect(search).top, greaterThan(macControls.bottom));

      // Beside the controls and on their line, not below them.
      tester.view.physicalSize = const Size(420, 520) * 2;
      await app.settle();
      final back = tester.getRect(find.byType(BackCorner));
      expect(back.left, greaterThan(macControls.right));
      expect(back.center.dy, macControls.center.dy);
      expect(title().center.dy, macControls.center.dy);
      expect(title().right, lessThanOrEqualTo(420));
    },
  );
}
