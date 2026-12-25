// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The profile of a device: how it is chosen, where it lies, and what follows.
import 'dart:io';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/setup/setup_screen.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app/src/start/profile_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _manager = 'Somebody else manages this device';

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
      // The account was told each time, or it would store everything.
      expect(app.accountProfiles, hasLength(2));
      expect(app.accountProfiles, everyElement(keepsFor(KeptDays.thirty)));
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
      expect(app.accountProfiles, [isA<PersonalProfile>()]);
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
      // A second Enter does not go past what nobody has read.
      await key(LogicalKeyboardKey.enter);
      expect(find.byType(AppChoices<KeptDays>), findsOneWidget);
      // The way back, then the three choices.
      for (var i = 0; i < 4; i++) {
        await key(LogicalKeyboardKey.tab);
      }
      await key(LogicalKeyboardKey.space);
      expect(chosen(), KeptDays.thirty);
      await key(LogicalKeyboardKey.escape);
      expect(find.byType(AppChoices<KeptDays>), findsNothing);
      await key(LogicalKeyboardKey.enter);
      expect(find.byType(AppChoices<KeptDays>), findsOneWidget);
      expect(chosen(), KeptDays.thirty);
      for (var i = 0; i < 5; i++) {
        await key(LogicalKeyboardKey.tab);
      }
      await key(LogicalKeyboardKey.enter);
      expect(find.byType(EditableText), findsNWidgets(2));
    });

    for (final (size, scale) in [
      (desktop, 1.3),
      (const Size(900, 600), 1.0),
      (const Size(360, 640), 1.3),
    ]) {
      testWidgets(
        'shows where the keyboard is at ${size.width}, $scale',
        variant: onMac,
        (tester) async {
          final app = await AppTester.create(tester);
          app.offersWorkplace = true;
          await app.start(
            size: size,
            textScale: scale,
            locale: const Locale('de'),
          );
          await app.press('Dieses Gerät verwaltet jemand anderes');
          Rect placeOf(Finder finder) => tester.getRect(finder);
          // Places are not whole numbers.
          final window = (Offset.zero & size).inflate(0.5);
          final next = find.widgetWithText(AppButton, 'Weiter');
          for (var i = 0; ; i++) {
            expect(i, lessThan(6), reason: 'the button is never reached');
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await app.settle();
            final focus = primaryFocus!;
            final place = focus.rect;
            expect(
              window.expandToInclude(place),
              window,
              reason: '$i $place is outside',
            );
            if (placeOf(next).overlaps(place)) break;
          }
          await app.picture('work-keyboard-${size.width.round()}');
          // What limits the profile was on the way.
          final limit = find.textContaining('kann mitlesen');
          expect(placeOf(limit).top, greaterThanOrEqualTo(0));
          expect(placeOf(limit).bottom, lessThan(placeOf(next).top));
        },
      );
    }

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
    Future<AppTester> openFilled(
      WidgetTester tester,
      Future<void> Function(Database main) fill,
    ) async {
      final app = await AppTester.create(tester);
      await app.createVault(fill: fill);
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

    Future<AppTester> open(WidgetTester tester, DeviceProfile profile) =>
        openFilled(tester, (main) => ProfileStore.write(main, profile));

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

    testWidgets('one that is not known just as soon', (tester) async {
      final app = await openFilled(tester, (main) => store(main, 'new', null));
      expect(app.phase, isA<AccountNotOpened>());
      await _pass(const Duration(seconds: 59));
      expect(app.phase, isA<AccountNotOpened>());
      await _pass(const Duration(seconds: 1));
      await app.until(() => app.phase is Locked);
    });

    for (final (profile, opens) in [
      (const WorkplaceProfile(KeptDays.seven), false),
      (const PersonalProfile(), true),
    ]) {
      testWidgets('if opening takes over a minute, opens: $opens', (
        tester,
      ) async {
        final app = await AppTester.create(tester);
        await app.createVault(
          fill: (main) => ProfileStore.write(main, profile),
        );
        const long = Duration(seconds: 61);
        final start = DateTime.utc(2030);
        var hasBegun = false;
        app
          ..uptime = () {
            if (hasBegun) return long;
            hasBegun = true;
            return Duration.zero;
          }
          ..clock = (() => start)
          // The computer was awake all the time.
          ..newStopwatch = (() => _Stopwatch(long));
        await app.start();
        final before = app.phase;
        await tester.enterText(find.byType(EditableText), testPassphrase);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await app.until(() => !identical(app.phase, before));
        expect(app.phase, opens ? isA<Unlocked>() : isA<Locked>());
      });
    }

    // Every way to use the app, once in each second for more than a minute.
    final uses = <String, Future<void> Function(WidgetTester tester, int i)>{
      'the wheel': (tester, i) => tester.sendEventToBinding(
        PointerScrollEvent(
          position: const Offset(640, 400),
          scrollDelta: Offset(0, i.isEven ? 5 : -5),
        ),
      ),
      'two fingers on a trackpad': (tester, i) async {
        final pointer = TestPointer(i + 100, PointerDeviceKind.trackpad);
        const at = Offset(640, 400);
        await tester.sendEventToBinding(pointer.panZoomStart(at));
        await tester.sendEventToBinding(
          pointer.panZoomUpdate(at, pan: const Offset(0, 5)),
        );
        await tester.sendEventToBinding(pointer.panZoomEnd());
      },
      'a keyboard on the screen': (tester, i) async {
        if (i == 0) await tester.showKeyboard(find.byType(EditableText).last);
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: 'a' * (i + 1),
            selection: TextSelection.collapsed(offset: i + 1),
          ),
        );
      },
      'a screen reader': (tester, i) async =>
          tester.platformDispatcher.onSemanticsActionEvent!(
            SemanticsActionEvent(
              type: SemanticsAction.didGainAccessibilityFocus,
              viewId: tester.view.viewId,
              nodeId: tester.getSemantics(find.text('Ben Brandt').first).id,
            ),
          ),
    };
    for (final MapEntry(key: name, value: use) in uses.entries) {
      testWidgets('not while somebody uses $name', (tester) async {
        final app = await open(tester, const WorkplaceProfile(KeptDays.seven));
        await app.tap(find.text('Ben Brandt'));
        for (var i = 0; i < 75; i++) {
          await use(tester, i);
          await _pass(const Duration(seconds: 1));
        }
        expect(app.phase, isA<Unlocked>());
        await _pass(const Duration(seconds: 59));
        await app.until(() => app.phase is Locked);
      });
    }

    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      testWidgets('not while somebody drags with ${kind.name}', (tester) async {
        final app = await open(tester, const WorkplaceProfile(KeptDays.seven));
        final drag = await tester.startGesture(
          const Offset(900, 400),
          kind: kind,
        );
        for (var i = 0; i < 75; i++) {
          await drag.moveBy(Offset(0, i.isEven ? 5 : -5));
          await _pass(const Duration(seconds: 1));
        }
        expect(app.phase, isA<Unlocked>());
        await drag.up();
      });
    }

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

    testWidgets('one that lost its main database opens nothing', (
      tester,
    ) async {
      for (final damage in <void Function(File main)>[
        (main) => main.deleteSync(),
        (main) => main.writeAsBytesSync([]),
        (main) => main.writeAsBytesSync(main.readAsBytesSync()..[60] ^= 1),
      ]) {
        final app = await AppTester.create(tester);
        await app.createVault(
          fill: (main) =>
              ProfileStore.write(main, const WorkplaceProfile(KeptDays.seven)),
        );
        damage(File('${app.vaultFolder.path}/app.db'));
        await app.start();
        for (var i = 0; i < 2; i++) {
          await app.unlock();
          expect(app.phase, isA<AccountNotOpened>());
          await app.press('Try again');
          await app.until(() => app.phase is! Covered);
          expect(app.phase, isA<AccountNotOpened>());
          await app.lock();
        }
        await endApp(app);
      }
    });

    testWidgets('one stays what it is without the log of its first use', (
      tester,
    ) async {
      for (final damage in <Uint8List? Function(Uint8List log)>[
        (log) => log,
        (_) => null,
        (log) => Uint8List.sublistView(log, 0, 132),
        (log) => log..[60] ^= 1,
      ]) {
        final app = await AppTester.create(tester);
        final main = File('${app.vaultFolder.path}/app.db');
        final log = File('${main.path}-wal');
        // As if the program were killed in its first use.
        await tester.runAsync(() async {
          final vault = await testVault(app.vaultFolder);
          final key = vault.newRecoveryKey();
          final session = await vault.create(
            recoveryKey: key.confirm(key.text)!,
            passphrase: testPassphrase,
            fill: (main) =>
                ProfileStore.write(main, const WorkplaceProfile(KeptDays.one)),
          );
          await LocalStore.open(
            await session.openDatabase(VaultSession.mainDatabase),
          );
          final [left, leftLog] = [
            for (final file in [main, log]) file.readAsBytesSync(),
          ];
          expect(leftLog.length, greaterThan(132));
          await session.lock();
          await vault.release();
          main.writeAsBytesSync(left);
          if (damage(leftLog) case final bytes?) log.writeAsBytesSync(bytes);
        });
        await app.start();
        await app.unlock();
        expect(profileOf(app), keepsFor(KeptDays.one));
        await endApp(app);
      }
    });

    testWidgets('one that is not known opens nothing', (tester) async {
      for (final (kind, days) in [
        // The final name: until then nothing says that a vault is protected.
        ('workplace', 7),
        ('workplace-unfinished', null),
        ('workplace-unfinished', 2),
        ('workplace-unfinished', 'seven'),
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

/// Says that this much time has passed.
class _Stopwatch extends Fake implements Stopwatch {
  _Stopwatch(this.elapsed);

  @override
  final Duration elapsed;

  @override
  void start() {}
}
