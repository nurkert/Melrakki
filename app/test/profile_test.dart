// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The profile of a device: how it is chosen, where it lies, and what follows.
import 'dart:io';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/setup/setup_screen.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/profile_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _manager = 'Someone else manages this device';

DeviceProfile profileOf(AppTester app) =>
    (app.phase as Unlocked).content.read(deviceProfileProvider);

Matcher keepsFor(KeptDays days) =>
    isA<WorkplaceProfile>().having((p) => p.days, 'days', days);

/// From the page for the passphrase into the app.
Future<void> finishSetup(AppTester app) async {
  final tester = app.tester;
  for (final field in [0, 1]) {
    await tester.enterText(find.byType(EditableText).at(field), testPassphrase);
  }
  await app.press('Continue');
  final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
  await app.press('I have written it down');
  await tester.enterText(find.byType(EditableText), key);
  await app.press('Finish');
  await app.until(() => app.phase is Unlocked);
}

/// Reads the main database of a locked vault without the app.
Future<T> inVault<T>(
  AppTester app,
  Future<T> Function(Database main) read,
) async => (await app.tester.runAsync(() async {
  final vault = await testVault(app.vaultFolder);
  final session = await vault.unlockWithPassphrase(testPassphrase);
  final result = await read(
    await session.openDatabase(VaultSession.mainDatabase),
  );
  await session.lock();
  await vault.release();
  return result;
})) as T;

Future<void> endApp(AppTester app) async {
  await app.lock();
  await app.tester.pumpWidget(const SizedBox());
  await app.tester.runAsync(app.controller!.vault.release);
  app.container!.dispose();
  app.container = null;
}

Future<void> store(Database main, String kind, Object? days) async {
  await ProfileStore.write(main, const PersonalProfile());
  await main.update('profile', {'kind': kind, 'days': days});
}

void main() {
  setUpAll(loadPictureFont);

  group('choosing', () {
    testWidgets('leads over the page with the days into the app', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.offersWorkplace = true;
      await app.start();
      await app.press(_manager);
      // Says what is missing as long as it is.
      expect(find.text('Not finished yet'), findsOneWidget);
      AppChoices<KeptDays> choices() =>
          tester.widget(find.byType(AppChoices<KeptDays>));
      expect(choices().value, KeptDays.seven);
      await app.tap(find.text('30 days'));
      expect(choices().value, KeptDays.thirty);

      // Going back and forth loses nothing.
      await app.press('Continue');
      await app.tap(find.bySemanticsLabel('Back'));
      expect(choices().value, KeptDays.thirty);
      await app.tap(find.bySemanticsLabel('Back'));
      await app.press(_manager);
      expect(choices().value, KeptDays.thirty);
      await app.press('Continue');
      expect(app.vaultFolder.existsSync(), isFalse, reason: 'nothing yet');

      await finishSetup(app);
      expect(profileOf(app), keepsFor(KeptDays.thirty));
      // Also after the next opening.
      await app.lock();
      await app.unlock();
      expect(profileOf(app), keepsFor(KeptDays.thirty));
    });

    testWidgets('a change of mind makes it personal again', (tester) async {
      final app = await AppTester.create(tester);
      app.offersWorkplace = true;
      await app.start();
      await app.press(_manager);
      await app.tap(find.bySemanticsLabel('Back'));
      await app.press('Get started');
      expect(find.byType(EditableText), findsNWidgets(2));
      await finishSetup(app);
      expect(profileOf(app), isA<PersonalProfile>());
    });

    // Going back leads the keyboard to its place only on a computer.
    final onMac = TargetPlatformVariant.only(TargetPlatform.macOS);
    testWidgets('works with the keyboard alone', variant: onMac, (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.offersWorkplace = true;
      await app.start();
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await app.settle();
      }

      await key(LogicalKeyboardKey.tab);
      await key(LogicalKeyboardKey.enter);
      expect(find.byType(AppChoices<KeptDays>), findsOneWidget);
      KeptDays? chosen() => tester
          .widget<AppChoices<KeptDays>>(find.byType(AppChoices<KeptDays>))
          .value;
      // Enter goes on. The choices come before it, the last one next to it.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await key(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await key(LogicalKeyboardKey.space);
      expect(chosen(), KeptDays.thirty);
      await key(LogicalKeyboardKey.escape);
      expect(find.byType(AppChoices<KeptDays>), findsNothing);
      await key(LogicalKeyboardKey.enter);
      expect(find.byType(AppChoices<KeptDays>), findsOneWidget);
      await key(LogicalKeyboardKey.enter);
      expect(find.byType(EditableText), findsNWidgets(2));
    });

    testWidgets('is read aloud with its question and its state', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      app.offersWorkplace = true;
      await app.start();
      await app.press(_manager);
      expect(
        find.bySemanticsLabel('How long should messages stay here?'),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('7 days')),
        isSemantics(isButton: true, isSelected: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('1 day')),
        isSemantics(isButton: true, isSelected: false, hasTapAction: true),
      );
    });

    testWidgets('fits from right to left, large and without motion', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await AppTester.create(tester);
      app.offersWorkplace = true;
      await app.start(size: const Size(360, 640), textScale: 1.3);
      await app.showMirrored(const SetupScreen());
      await app.press(_manager);
      await app.picture('work-mirrored');
      final mark = tester.getCenter(find.byType(AppCheckMark).first);
      expect(mark.dx, greaterThan(tester.getCenter(find.text('1 day')).dx));
      await app.tap(find.text('1 day'));
      await app.press('Continue');
      expect(find.byType(EditableText), findsNWidgets(2));
    });

    testWidgets('is offered in builds for development only', (tester) async {
      expect(const AppEnvironment().offersWorkplace, kDebugMode);
      final app = await AppTester.create(tester);
      await app.start();
      expect(find.text('Get started'), findsOneWidget);
      expect(find.text(_manager), findsNothing);
    });
  });

  group('locking', () {
    /// Moves every clock on, in steps in which the app looks at them.
    Future<AppTester> open(WidgetTester tester, DeviceProfile profile) async {
      final app = await AppTester.create(tester);
      await app.createVault(fill: (main) => ProfileStore.write(main, profile));
      app.newAccount = () =>
          FakeAccount(chats: [chat('a', name: 'Ben Brandt')]);
      var passed = Duration.zero;
      final start = DateTime.utc(2030);
      app
        ..uptime = (() => passed)
        ..clock = () => start.add(passed);
      await app.start();
      await app.unlock();
      addTearDown(() => passed = Duration.zero);
      _pass = (time) async {
        passed += time;
        await tester.pump(time);
      };
      return app;
    }

    testWidgets('a workplace device after a minute without use', (
      tester,
    ) async {
      final app = await open(tester, const WorkplaceProfile(KeptDays.seven));
      await _pass(const Duration(seconds: 40));
      await tester.tap(find.text('Ben Brandt'));
      await _pass(const Duration(seconds: 30));
      await _pass(const Duration(seconds: 29));
      expect(app.phase, isA<Unlocked>());
      await _pass(const Duration(seconds: 1));
      await app.until(() => app.phase is Locked);
      expect(find.text('Ben Brandt'), findsNothing);
    });

    testWidgets('a personal one does not yet', (tester) async {
      final app = await open(tester, const PersonalProfile());
      for (var i = 0; i < 4; i++) {
        await _pass(const Duration(seconds: 30));
      }
      expect(app.phase, isA<Unlocked>());
    });
  });

  group('in the vault', () {
    testWidgets('one from before stays as it is and is personal', (
      tester,
    ) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      await inVault(app, (main) async {
        await main.execute(
          'CREATE TABLE local (name TEXT PRIMARY KEY NOT NULL, '
          'value TEXT NOT NULL) WITHOUT ROWID',
        );
        await main.insert('local', {'name': 'account', 'value': anna});
        await main.insert('local', {'name': 'invented', 'value': 'kept'});
      });
      await app.start();
      await app.unlock();
      expect(profileOf(app), isA<PersonalProfile>());
      await endApp(app);
      final (tables, kept) = await inVault(
        app,
        (main) async => (
          await main.query('sqlite_master', where: "name = 'profile'"),
          await main.query('local', where: "name = 'invented'"),
        ),
      );
      expect(tables, isEmpty);
      expect(kept.single['value'], 'kept');
    });

    testWidgets('one that is not known opens nothing', (tester) async {
      for (final (kind, days) in [
        ('workplace', null),
        ('workplace', 2),
        ('workplace', 'seven'),
        ('personal', 7),
        ('of a newer version', null),
      ]) {
        final app = await AppTester.create(tester);
        await app.createVault(fill: (main) => store(main, kind, days));
        var accounts = 0;
        app.newAccount = () {
          accounts++;
          return FakeAccount();
        };
        await app.start();
        await app.unlock();
        expect(app.phase, isA<AccountNotOpened>(), reason: '$kind $days');
        await app.press('Try again');
        await app.until(() => app.phase is! Covered);
        expect(app.phase, isA<AccountNotOpened>(), reason: '$kind $days');
        expect(accounts, 0, reason: '$kind $days');
        await endApp(app);
      }
    });

    testWidgets('none and two are not known either', (tester) async {
      for (final rows in [0, 2]) {
        final app = await AppTester.create(tester);
        await app.createVault(
          fill: (main) async {
            await ProfileStore.write(main, const PersonalProfile());
            await main.delete('profile');
            for (var i = 0; i < rows; i++) {
              await main.insert('profile', {'kind': 'personal'});
            }
          },
        );
        await app.start();
        await app.unlock();
        expect(app.phase, isA<AccountNotOpened>(), reason: '$rows');
        await endApp(app);
      }
    });

    testWidgets('no file tells which one it is', (tester) async {
      Future<Map<String, int>> files({required bool isWorkplace}) async {
        final app = await AppTester.create(tester);
        app
          ..offersWorkplace = true
          ..deviceKeys = TestDeviceKeys()
          ..newAccount = () =>
              FakeAccount(chats: [chat('a', name: 'Ben Brandt')]);
        await app.start();
        await app.press(isWorkplace ? _manager : 'Get started');
        if (isWorkplace) await app.press('Continue');
        await finishSetup(app);
        await app.tap(find.bySemanticsLabel('Dark'));
        await app.lock();
        await app.unlock();
        await endApp(app);
        return {
          for (final file
              in app.root.listSync(recursive: true).whereType<File>())
            file.path.substring(app.root.path.length): file.lengthSync(),
        };
      }

      final personal = await files(isWorkplace: false);
      expect(personal.keys, containsAll(['/brightness', '/vault/app.db']));
      // Even inside the vault, where only the content differs.
      expect(await files(isWorkplace: true), personal);
    });
  });
}

late Future<void> Function(Duration time) _pass;
