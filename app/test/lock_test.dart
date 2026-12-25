// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

FakeAccount oneChat() => FakeAccount(
  chats: [chat('a', name: 'Ben Brandt', last: message('a last word'))],
  messages: {
    'a': [message('something secret')],
  },
);

void main() {
  testWidgets('leads from the first start into the app', (tester) async {
    final app = await AppTester.create(tester);
    app.account = FakeAccount(state: AccountState.signedOut);
    await app.start();
    expect(app.phase, isA<FirstStart>());
    // Without a key store of the system nobody is offered biometrics.
    await app.press('Get started');
    expect(find.byType(AppSwitchRow), findsNothing);

    Future<void> choose(String first, String second) async {
      await tester.enterText(find.byType(EditableText).first, first);
      await tester.enterText(find.byType(EditableText).last, second);
      await app.press('Continue');
    }

    await choose('1234567', '1234567');
    expect(find.textContaining('Too short'), findsOneWidget);
    await choose(testPassphrase, 'another one');
    expect(find.text('The two do not match.'), findsOneWidget);
    await choose(testPassphrase, testPassphrase);
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), key.substring(5));
    await app.press('Finish');
    expect(find.textContaining('not the key that was shown'), findsOneWidget);
    // Going back shows the same key, because it is on paper already.
    await app.tap(find.bySemanticsLabel('Back'));
    expect(tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text, key);
    expect(app.vaultFolder.existsSync(), isFalse, reason: 'nothing stored yet');

    await app.press('I have written it down');
    await tester.enterText(
      find.byType(EditableText),
      key.toLowerCase().replaceAll('-', ' '),
    );
    await app.press('Finish');
    await app.until(() => app.phase is Unlocked);
    expect(find.text('Server or Matrix ID'), findsOneWidget);

    await app.lock();
    await app.settle();
    await app.press('Passphrase forgotten');
    await tester.enterText(find.byType(EditableText), key);
    await app.press('Unlock');
    await app.until(() => app.phase is Unlocked);
  });

  testWidgets('goes on without a device key if the system refuses', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    app.deviceKeys = TestDeviceKeys()..refuses = true;
    await app.start();
    await app.press('Get started');
    for (final field in [0, 1]) {
      await tester.enterText(
        find.byType(EditableText).at(field),
        testPassphrase,
      );
    }
    await app.press('Continue');
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), key);
    await app.press('Finish');
    await app.until(
      () => find.textContaining('did not store a key').evaluate().isNotEmpty,
    );
    await app.press('Finish');
    await app.until(() => app.phase is Unlocked);
    await app.lock();
    expect((app.phase as Locked).ways, isNot(contains(Slot.device)));
  });

  testWidgets('counts down after wrong passphrases', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    var now = DateTime.utc(2030);
    app.now = () => now;
    await app.start();
    Future<void> guess() async {
      await tester.enterText(find.byType(EditableText), 'wrong');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await app.until(() => find.byType(AppSpinner).evaluate().isEmpty);
    }

    await guess();
    expect(find.text('That passphrase is not right.'), findsOneWidget);
    for (var i = 0; find.textContaining('Too many').evaluate().isEmpty; i++) {
      if (i > 20) fail('never has to wait');
      await guess();
    }
    final button = find.widgetWithText(AppButton, 'Unlock');
    expect(tester.widget<AppButton>(button).onPressed, isNull);
    now = now.add(const Duration(days: 1));
    await tester.pump(const Duration(seconds: 1));
    await app.until(() => find.textContaining('Too many').evaluate().isEmpty);
    await app.unlock();
    expect(app.phase, isA<Unlocked>());
  });

  testWidgets('opens with the device', (tester) async {
    final app = await AppTester.create(tester);
    app.deviceKeys = TestDeviceKeys();
    await app.createVault(deviceSlot: true);
    await app.start();
    app.deviceKeys!.refuses = true;
    await app.press('Use fingerprint or face');
    await app.until(
      () => find.textContaining('did not confirm').evaluate().isNotEmpty,
    );
    app.deviceKeys!.refuses = false;
    await app.press('Use fingerprint or face');
    await app.until(() => app.phase is Unlocked);
  });

  testWidgets('erases only after the word was typed', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    await app.start();
    await app.press('Passphrase forgotten');
    await app.press('Erase everything');
    final erase = find.descendant(
      of: find.byType(AppDialog),
      matching: find.widgetWithText(AppButton, 'Erase everything'),
    );
    expect(tester.widget<AppButton>(erase).onPressed, isNull);
    await tester.enterText(
      find.descendant(
        of: find.byType(AppDialog),
        matching: find.byType(EditableText),
      ),
      'erase',
    );
    await tester.pump();
    await tester.tap(erase);
    await app.until(() => app.phase is FirstStart);
    expect(
      app.vaultFolder.existsSync() &&
          app.vaultFolder.listSync().whereType<File>().any(
            (f) => f.path.contains('app.db'),
          ),
      isFalse,
    );
  });

  testWidgets('leaves nothing readable behind when it locks', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.newAccount = oneChat;
    await app.start();
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    expect(find.text('something secret'), findsOneWidget);
    await tester.enterText(find.byType(EditableText).last, 'a half draft');
    final content = (app.phase as Unlocked).content;
    final account = app.account;
    final player = content.read(playerProvider);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    // At once, not after the files are closed.
    await tester.pump();
    expect(app.phase, isA<Locked>());
    for (final text in ['something secret', 'a half draft', 'Ben Brandt']) {
      expect(find.textContaining(text), findsNothing);
      expect(find.bySemanticsLabel(RegExp(text)), findsNothing);
    }
    expect(() => content.read(chatsProvider), throwsStateError);
    // Nothing plays or records any more, and nothing can begin.
    expect(player.record, throwsStateError);
    await app.until(() => account.isClosed);

    // The draft and the open chat were stored first.
    await app.unlock();
    expect(find.text('a half draft'), findsOneWidget);
    expect(find.text('something secret'), findsOneWidget);
  });

  testWidgets('a draft keeps its thread and what waits behind an edit', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.newAccount = oneChat;
    await app.start();
    await app.unlock();
    Drafts drafts() => (app.phase as Unlocked).content.read(draftsProvider);
    drafts()
      ..setThread('a', 'root')
      ..keep('a', 'half a thought')
      ..edit('a', 'm1', 'better words');
    for (var i = 0; i < 2; i++) {
      await app.lock();
      await app.unlock();
      expect(drafts().of('a'), 'better words');
      expect(drafts().threadOf('a'), 'root');
    }
    drafts().clearTarget('a');
    expect(drafts().of('a'), 'half a thought');
    expect(drafts().sendTargetOf('a'), const SendTarget(threadId: 'root'));
  });

  testWidgets('locks when the computer locks, and also under a dialog', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.newAccount = oneChat;
    await app.start();
    await app.unlock();
    await app.tap(find.bySemanticsLabel('Account'));
    expect(find.textContaining(anna), findsOneWidget);
    app.computerLocks.add(null);
    await app.until(() => app.phase is Locked);
    expect(find.textContaining(anna), findsNothing);
    await app.lock();
  });

  testWidgets('locks after the time without use', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..newAccount = oneChat
      ..policy = const LockPolicy(Duration(seconds: 2), countsSystemUse: false);
    await app.start();
    await app.unlock();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2100)),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await app.until(() => app.phase is Locked);
  });

  testWidgets('covers itself in the background of a phone', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..newAccount = oneChat
      ..suspendsInBackground = true;
    await app.start(size: phone);
    await app.unlock();
    expect(find.text('Ben Brandt'), findsOneWidget);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    expect(app.phase, isA<Covered>());
    expect(find.text('Ben Brandt'), findsNothing);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.until(() => app.phase is Unlocked);
    expect(find.text('Ben Brandt'), findsOneWidget);
  });

  testWidgets('is as dark as chosen from the next start on', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = oneChat();
    await app.start();
    await app.unlock();
    await app.tap(find.bySemanticsLabel('Dark'));
    bool isDark() => AppTheme.of(tester.element(find.byType(AppPage))).isDark;
    await app.lock();
    expect(isDark(), isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(app.controller!.vault.release);
    app.container!.dispose();
    await app.start();
    expect(app.phase, isA<Locked>());
    expect(isDark(), isTrue);

    // Nothing but this one word lies outside the vault.
    expect(File('${app.root.path}/brightness').readAsStringSync(), 'dark');
  });

  testWidgets('opens the account again after a failure', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.accountError = AccountFailure.startFailed;
    await app.start();
    await app.unlock();
    expect(app.phase, isA<AccountNotOpened>());
    app.accountError = null;
    await app.press('Try again');
    await app.until(() => app.phase is Unlocked);
  });
}
