// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/window/app_menu.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  test('every shortcut can be shown in the menu', () {
    for (final action in AppAction.values) {
      final combo = action.defaultCombo;
      if (action == AppAction.copyMessage) continue;
      expect(menuShortcut(combo), isNotNull, reason: action.name);
    }
    final lock = menuShortcut(AppAction.lock.defaultCombo)!;
    expect((lock.meta, lock.shift, lock.control), (true, true, false));
    expect(menuShortcut(null), isNull);
  });

  testWidgets(
    'on a Mac the menu and the title bar follow the app',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      var menu = <Object?, Object?>{};
      final painted = <Object?, Object?>{};
      final messenger = tester.binding.defaultBinaryMessenger;
      const window = MethodChannel('app/window');
      messenger.setMockMethodCallHandler(SystemChannels.menu, (call) async {
        if (call.method == 'Menu.isPluginAvailable') return true;
        if (call.method == 'Menu.setMenus') {
          menu = call.arguments as Map<Object?, Object?>;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(window, (call) async {
        painted.addAll(call.arguments as Map<Object?, Object?>);
        return null;
      });
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(SystemChannels.menu, null)
          ..setMockMethodCallHandler(window, null);
      });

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
      await app.createVault();
      app.newAccount = () => FakeAccount(
        chats: [chat('a', name: 'Ben Brandt')],
        messages: {
          'a': [message('hello')],
        },
      );
      await app.start();
      expect(painted['dark'], isFalse);
      expect(isEnabled('New conversation'), isFalse);
      expect(isEnabled('Lock'), isFalse);
      expect(find(menu, 'Paste'), isNotNull);

      await app.unlock();
      expect(isEnabled('New conversation'), isTrue);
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

      await choose('Next conversation');
      expect(isEnabled('One page up'), isTrue);
      expect(isEnabled('Copy the text of the message'), isFalse);
      await choose('Previous message');
      expect(isEnabled('Copy the text of the message'), isTrue);

      await choose('Light or dark');
      expect(painted['dark'], isTrue);
      expect(painted['background'], AppColors.dark.window.toARGB32());

      await choose('Lock');
      expect(app.phase.toString(), contains('Locked'));
      expect(isEnabled('New conversation'), isFalse);
    },
  );
}
