// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/home/identity_dialog.dart';
import 'package:app/src/identity/identity_screen.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

/// The signs of all notices.
List<AppIconData> signs(WidgetTester tester) => [
  for (final notice in tester.widgetList<AppNotice>(find.byType(AppNotice)))
    (notice.icon as AppIcon).icon,
];

void main() {
  Future<(AppTester, FakeIdentity)> open(
    WidgetTester tester,
    IdentityStatus status,
  ) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [chat('a', name: 'Ben')],
      messages: {
        'a': [message('Hello')],
      },
    );
    final identity = app.account.ownIdentity..status = status;
    await app.start();
    await app.unlock();
    return (app, identity);
  }

  const missing = IdentityStatus(
    state: IdentityState.missing,
    backup: BackupState.missing,
  );
  const unconfirmed = IdentityStatus(
    state: IdentityState.unconfirmed,
    backup: BackupState.locked,
    takesKey: true,
    hasOtherDevices: true,
  );
  final page = find.byType(IdentityScreen);
  final dialog = find.byType(AppDialog);

  testWidgets('a new identity is created once its key is typed back', (
    tester,
  ) async {
    final (app, identity) = await open(tester, missing);
    expect(page, findsOneWidget);
    expect(identity.calls, isEmpty, reason: 'nothing without a press');
    await app.press('Set up');
    expect(find.text('1. For this device'), findsOneWidget);
    expect(find.text('2. For your Matrix account'), findsOneWidget);
    expect(
      tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text,
      testRecoveryKey.replaceAll(' ', '-'),
    );
    await app.press('I have written it down');
    // Empty is no attempt.
    await app.press('Set up');
    expect(identity.calls, ['begin false']);

    await tester.enterText(find.byType(EditableText), 'estc');
    identity.failure = AccountFailure.wrongRecoveryKey;
    await app.press('Set up');
    expect(find.textContaining('not the key shown'), findsOneWidget);
    // Back to the paper: the same key, and what was typed stays.
    await app.tap(find.bySemanticsLabel('Back'));
    expect(find.byType(AppKeySheet), findsOneWidget);
    await app.press('I have written it down');
    expect(find.text('estc'), findsOneWidget);

    await tester.enterText(find.byType(EditableText), testRecoveryKey);
    await app.press('Set up');
    expect(identity.calls, [
      'begin false',
      'finish estc',
      'finish $testRecoveryKey',
    ]);
    expect(find.text('This device is confirmed'), findsOneWidget);
    await app.press('Done');
    expect(page, findsNothing);
  });

  testWidgets('offline, the key on the paper can be tried again', (
    tester,
  ) async {
    final (app, identity) = await open(tester, missing);
    await app.press('Set up');
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), testRecoveryKey);
    identity.failure = AccountFailure.unreachable;
    await app.press('Set up');
    expect(find.text(testRecoveryKey), findsOneWidget);
    expect(identity.calls, isNot(contains('cancel')));
    await app.press('Set up');
    expect(find.text('This device is confirmed'), findsOneWidget);

    // The backup has a check mark only when it is in order.
    identity.status = allDone.copyWith(backup: BackupState.unknown);
    await app.settle();
    expect(signs(tester), [AppIcons.shieldOpen]);
    identity.status = allDone;
    await app.settle();
    expect(signs(tester), [AppIcons.shield]);
  });

  testWidgets('an interruption says what the key on the paper is worth', (
    tester,
  ) async {
    final (app, identity) = await open(tester, missing);
    Future<void> interrupt(IdentityStatus left) async {
      identity.interruption = (AccountFailure.unreachable, left);
      await app.press('Set up');
      await app.press('I have written it down');
      await tester.enterText(find.byType(EditableText), testRecoveryKey);
      await app.press('Set up');
      // Back at the beginning, not at a key that cannot be tried again.
      expect(find.byType(EditableText), findsNothing);
      expect(find.textContaining('does not answer'), findsOneWidget);
    }

    await interrupt(const IdentityStatus(shownKey: ShownKey.undecided));
    expect(find.textContaining('Keep the key'), findsOneWidget);
    expect(find.textContaining('Cross it out'), findsNothing);

    identity.status = const IdentityStatus(
      state: IdentityState.unconfirmed,
      takesKey: true,
      shownKey: ShownKey.works,
    );
    await app.settle();
    expect(find.textContaining('wrote down last counts'), findsOneWidget);
    expect(find.text('Enter recovery key'), findsOneWidget);

    identity.status = const IdentityStatus(
      state: IdentityState.incomplete,
      shownKey: ShownKey.worthless,
    );
    await app.settle();
    expect(find.textContaining('Cross it out'), findsOneWidget);
    expect(find.text('Enter recovery key'), findsNothing);
    // Read once, it is not said again.
    await app.press('Later');
    expect(identity.calls.last, 'forgetShownKey');
    expect(page, findsNothing);
  });

  group('on a phone', () {
    Future<(AppTester, FakeIdentity)> openPhone(WidgetTester tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app
        ..suspendsInBackground = true
        ..account = FakeAccount();
      final identity = app.account.ownIdentity..status = missing;
      await app.start(size: phone);
      await app.unlock();
      await app.press('Set up');
      return (app, identity);
    }

    Future<void> leaveAndReturn(AppTester app, IdentityStatus status) async {
      app.newAccount = () {
        final account = FakeAccount();
        account.ownIdentity.status = status;
        return account;
      };
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        app.tester.binding.handleAppLifecycleStateChanged(state);
      }
      await app.until(() => app.phase is Covered);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        app.tester.binding.handleAppLifecycleStateChanged(state);
      }
      await app.until(() => app.phase is Unlocked);
    }

    testWidgets('who leaves the sheet is told what the key is worth', (
      tester,
    ) async {
      final (app, _) = await openPhone(tester);
      expect(find.textContaining('Do not leave the app'), findsOneWidget);
      // Also over an identity that is complete and would show no page.
      await leaveAndReturn(app, allDone.copyWith(shownKey: ShownKey.worthless));
      expect(page, findsOneWidget);
      expect(find.textContaining('Cross it out'), findsOneWidget);
      await app.press('Done');
      expect(page, findsNothing);
    });

    testWidgets('an approval that lasts takes a second set-up', (tester) async {
      final (app, identity) = await openPhone(tester);
      final address = Uri.parse('https://account.example.org/reset');
      identity.approval = ApprovalRequest(page: address, isLasting: true);
      await app.press('I have written it down');
      await tester.enterText(find.byType(EditableText), testRecoveryKey);
      await app.press('Set up');
      expect(find.textContaining('start again'), findsOneWidget);
      await app.press('Open in browser');
      expect(app.opened, [address]);
      await leaveAndReturn(app, missing.copyWith(shownKey: ShownKey.worthless));
      expect(find.textContaining('Cross it out'), findsOneWidget);
      expect(find.text('Set up your identity'), findsOneWidget);
    });

    testWidgets('one that cannot last is not begun', (tester) async {
      final (app, identity) = await openPhone(tester);
      identity.approval = ApprovalRequest(
        page: Uri.parse('https://login.example.org/approve?session=1'),
      );
      await app.press('I have written it down');
      await tester.enterText(find.byType(EditableText), testRecoveryKey);
      await app.press('Set up');
      expect(find.textContaining('on a computer'), findsOneWidget);
      expect(find.text('Open in browser'), findsNothing);
      await app.press('Cancel');
      expect(find.textContaining('Cross it out'), findsOneWidget);
    });
  });

  testWidgets('without approval nothing is created, and the key is void', (
    tester,
  ) async {
    final (app, identity) = await open(tester, missing);
    identity.approval = const ApprovalRequest();
    await app.press('Set up');
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), testRecoveryKey);
    await app.press('Set up');
    expect(dialog, findsOneWidget);
    await app.press('Cancel');
    expect(find.textContaining('Nothing was changed'), findsOneWidget);
    expect(find.textContaining('Cross it out'), findsOneWidget);
    expect(find.text('Set up your identity'), findsOneWidget);
  });

  testWidgets('the password is given to the server that asks', (tester) async {
    final (app, identity) = await open(tester, missing);
    identity.approval = const ApprovalRequest(isRepeated: true);
    await app.press('Set up');
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), testRecoveryKey);
    await app.press('Set up');
    expect(find.textContaining('did not accept that password'), findsOneWidget);
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(EditableText)),
      'invented',
    );
    await app.press('Continue');
    expect(identity.approved, 'invented');
    expect(find.text('This device is confirmed'), findsOneWidget);
  });

  testWidgets('a page of the server is shown before it is opened', (
    tester,
  ) async {
    final (app, identity) = await open(tester, missing);
    final address = Uri.parse('https://login.example.org/approve?session=1');
    identity.approval = ApprovalRequest(page: address);
    await app.press('Set up');
    await app.press('I have written it down');
    await tester.enterText(find.byType(EditableText), testRecoveryKey);
    await app.press('Set up');
    expect(find.text('login.example.org'), findsOneWidget);
    expect(app.opened, isEmpty);
    // It cannot be done before it was opened.
    await app.press('I have approved it');
    expect(dialog, findsOneWidget);
    await app.press('Open in browser');
    expect(app.opened, [address]);
    await app.press('I have approved it');
    expect(identity.approved, isNotNull);
    expect(find.text('This device is confirmed'), findsOneWidget);
  });

  testWidgets('later is remembered, and the way back stays in sight', (
    tester,
  ) async {
    final (app, identity) = await open(tester, unconfirmed);
    expect(find.textContaining('older messages stay locked'), findsOneWidget);
    await app.press('Later');
    expect(page, findsNothing);
    expect(find.text('This device is not confirmed yet.'), findsOneWidget);
    expect(signs(tester), contains(AppIcons.shieldOpen));
    expect(signs(tester), isNot(contains(AppIcons.shield)));
    // The same again is no news.
    identity.status = missing;
    await app.settle();
    expect(page, findsOneWidget);
    await app.press('Later');
    identity
      ..status = const IdentityStatus()
      ..status = missing;
    await app.settle();
    expect(page, findsNothing);
    await app.press('See what to do');
    expect(page, findsOneWidget);
    expect(identity.calls, isEmpty);
  });

  testWidgets('a key confirms this device', (tester) async {
    final (app, identity) = await open(tester, unconfirmed);
    await app.press('Enter recovery key');
    await tester.enterText(find.byType(EditableText), 'four invented words');
    identity.failure = AccountFailure.wrongRecoveryKey;
    await app.press('Confirm');
    expect(find.textContaining('does not open this account'), findsOneWidget);
    await app.press('Confirm');
    expect(identity.calls, [
      'confirmWithKey four invented words',
      'confirmWithKey four invented words',
    ]);
    expect(find.text('This device is confirmed'), findsOneWidget);
    expect(find.text('four invented words'), findsNothing);
  });

  testWidgets('another device confirms this one by pictures', (tester) async {
    final (app, identity) = await open(tester, unconfirmed);
    await app.press('Compare with another device');
    final comparison = identity.comparison;
    expect(find.textContaining('Waiting for the other side'), findsOneWidget);
    comparison.state = ComparisonState.comparing;
    await app.settle();
    for (final name in ['Dog', 'Spanner', 'Turtle', 'Pin', 'Light Bulb']) {
      expect(find.text(name), findsOneWidget);
    }
    await app.press('They are the same');
    expect(comparison.calls, ['answer true']);
    comparison.state = ComparisonState.confirmed;
    await app.settle();
    // The other one has the secrets, so it asks whose this one is.
    expect(find.textContaining('may now ask whose'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(dialog, findsNothing);
  });

  testWidgets('pictures that differ warn', (tester) async {
    final (app, identity) = await open(tester, unconfirmed);
    await app.press('Compare with another device');
    identity.comparison.state = ComparisonState.comparing;
    await app.settle();
    await app.press('They differ');
    expect(identity.comparison.calls, ['answer false']);
    expect(find.textContaining('Somebody could be between'), findsOneWidget);
  });

  testWidgets('what others ask for is accepted only by a press', (
    tester,
  ) async {
    final (app, identity) = await open(tester, allDone);
    final asked = FakeComparison(
      userId: ben,
      isOwnDevice: false,
      state: ComparisonState.asked,
      pictures: const [],
      numbers: const [1234, 5678, 9012],
    );
    final again = FakeComparison(
      userId: ben,
      isOwnDevice: false,
      state: ComparisonState.asked,
    );
    final late = FakeComparison(state: ComparisonState.asked);
    identity
      ..ask(asked)
      ..ask(again)
      ..ask(late);
    await app.settle();
    expect(dialog, findsOneWidget);
    expect(find.textContaining('@ben:example.org'), findsOneWidget);
    // Somebody was writing: Enter does not agree to anything.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(asked.calls, ['cancel']);
    // The next in turn. One that was taken back is not shown.
    expect(dialog, findsOneWidget);
    late.state = ComparisonState.cancelled;
    await app.press('Accept');
    expect(again.calls, ['accept']);
    again.state = ComparisonState.confirmed;
    await app.settle();
    expect(find.textContaining('You are really writing with'), findsOneWidget);
    await app.press('Done');
    expect(dialog, findsNothing);
  });

  testWidgets('numbers stand in for pictures', (tester) async {
    final (app, identity) = await open(tester, allDone);
    identity.ask(
      FakeComparison(
        state: ComparisonState.comparing,
        pictures: const [],
        numbers: const [1234, 5678, 9012],
      ),
    );
    await app.settle();
    expect(dialog, findsNothing, reason: 'it was not asked for');
    identity.comparison = FakeComparison(
      pictures: const [],
      numbers: const [1234, 5678, 9012],
    );
    identity.status = unconfirmed;
    await app.settle();
    await app.press('Compare with another device');
    identity.comparison.state = ComparisonState.comparing;
    await app.settle();
    expect(
      tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text,
      '1234-5678-9012',
    );
  });

  group('a workplace device', () {
    const waiting = IdentityStatus(
      state: IdentityState.unconfirmed,
      keepsSecrets: false,
      hasOtherDevices: true,
    );
    const confirmed = IdentityStatus(
      state: IdentityState.confirmed,
      keepsSecrets: false,
      hasOtherDevices: true,
    );

    testWidgets('misses nothing once it is confirmed', (tester) async {
      final (app, identity) = await open(tester, waiting);
      identity.status = confirmed;
      await app.settle();
      expect(find.text('This device is confirmed'), findsOneWidget);
      expect(find.textContaining('share the keys'), findsNothing);
      // It knows nothing about the backup, and nobody waits for one.
      expect(find.byType(AppNotice), findsNothing);
      expect(find.text('Enter recovery key'), findsNothing);
      await app.press('Done');
      expect(page, findsNothing);
      // Nor does the note above the chats ask for anything.
      expect(find.text('See what to do'), findsNothing);
    });

    testWidgets('hears of no key after a reset', (tester) async {
      final (app, _) = await open(
        tester,
        const IdentityStatus(
          state: IdentityState.changed,
          keepsSecrets: false,
          hasOtherDevices: true,
        ),
      );
      await app.press('See what to do');
      expect(
        find.textContaining('by comparing it with that app'),
        findsOneWidget,
      );
      expect(find.textContaining('recovery key'), findsNothing);
    });

    testWidgets('is confirmed by another one and by no key', (tester) async {
      final (app, identity) = await open(tester, waiting);
      expect(page, findsOneWidget);
      expect(find.text('Enter recovery key'), findsNothing);
      expect(find.text('I have neither of them'), findsNothing);
      await app.press('Compare with another device');
      expect(identity.calls, contains(startsWith('compareDevice')));
    });

    for (final state in [IdentityState.missing, IdentityState.incomplete]) {
      testWidgets('creates no identity: ${state.name}', (tester) async {
        final (app, identity) = await open(
          tester,
          IdentityStatus(state: state, keepsSecrets: false),
        );
        expect(find.text('Set up'), findsNothing);
        expect(find.text('Start again'), findsNothing);
        // It says where it can be done instead.
        expect(find.text('Set up your identity'), findsNothing);
        expect(find.textContaining('on a device of your own'), findsOneWidget);
        expect(find.textContaining('older messages'), findsNothing);
        await app.press('Check again');
        expect(identity.calls, ['refresh']);
      });
    }
  });

  testWidgets('a reset says what is lost and can be left', (tester) async {
    final (app, identity) = await open(
      tester,
      const IdentityStatus(state: IdentityState.unconfirmed),
    );
    expect(find.textContaining('no other confirmed device'), findsOneWidget);
    expect(find.text('Enter recovery key'), findsNothing);
    await app.tap(find.text('I have neither of them'));
    expect(find.textContaining('never be read again'), findsOneWidget);
    // The harmless answer has the keyboard.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(identity.calls, isEmpty);
    await app.tap(find.text('I have neither of them'));
    await app.press('Create a new one');
    expect(identity.calls, ['begin true']);
    expect(find.byType(AppKeySheet), findsOneWidget);
  });

  testWidgets('an incomplete identity is first looked for again', (
    tester,
  ) async {
    final (app, identity) = await open(
      tester,
      const IdentityStatus(state: IdentityState.incomplete),
    );
    await app.press('Check again');
    expect(identity.calls, ['refresh']);
    await app.press('Start again');
    expect(find.text('Create a new identity?'), findsOneWidget);
    expect(identity.calls, ['refresh']);
  });

  testWidgets('a changed identity of one’s own needs a proof', (tester) async {
    final (app, identity) = await open(tester, allDone);
    await app.tap(find.text('Ben'));
    identity.status = const IdentityStatus(
      state: IdentityState.changed,
      takesKey: true,
    );
    app.account.timelines['a']!.issues = const [
      RecipientIssue(
        anna,
        RecipientProblem.identityChanged,
        name: 'Anna',
        identity: 'k3Jd8sPq2mVx',
      ),
    ];
    await app.settle();
    // It does not take the screen away from somebody who writes.
    expect(page, findsNothing);
    await app.press('Check');
    expect(page, findsOneWidget);
    expect(find.textContaining('Change the account password'), findsNothing);
    expect(find.textContaining('change the account password'), findsOneWidget);
    expect(find.text('Enter recovery key'), findsOneWidget);
    expect(app.account.calls, isNot(contains(startsWith('confirmIdentity'))));
  });

  testWidgets('a missing or foreign backup can be replaced', (tester) async {
    final (app, identity) = await open(
      tester,
      const IdentityStatus(
        state: IdentityState.confirmed,
        backup: BackupState.foreign,
        takesKey: true,
        hasSecrets: true,
      ),
    );
    expect(page, findsNothing);
    await app.press('See what to do');
    expect(find.textContaining('Nothing is written to it'), findsOneWidget);
    await app.press('Create a backup');
    await tester.enterText(find.byType(EditableText), testRecoveryKey);
    await app.press('Create a backup');
    expect(identity.calls, ['renewBackup $testRecoveryKey']);
    expect(find.textContaining('Encrypted on your server'), findsOneWidget);
  });

  testWidgets('a backup that the server hides is not replaced lightly', (
    tester,
  ) async {
    final (app, identity) = await open(
      tester,
      allDone.copyWith(backup: BackupState.withheld),
    );
    await app.press('See what to do');
    expect(find.textContaining('does not show it now'), findsOneWidget);
    await app.press('Check again');
    expect(identity.calls, ['refresh']);
    await app.press('Create a backup');
    expect(find.textContaining('never be read again'), findsOneWidget);
    expect(identity.calls, ['refresh']);
  });

  testWidgets('without recovery in the account, nothing is replaced', (
    tester,
  ) async {
    const status = IdentityStatus(
      state: IdentityState.confirmed,
      backup: BackupState.locked,
      hasOtherDevices: true,
    );
    final (app, identity) = await open(tester, status);
    await app.press('See what to do');
    expect(find.text('Set up recovery'), findsOneWidget);
    expect(find.text('I have neither of them'), findsNothing);
    // It would bring nothing.
    expect(find.text('Compare with another device'), findsNothing);
    await app.press('Check again');
    expect(identity.calls, ['refresh']);
    // Only when no device is left that has it.
    identity.status = const IdentityStatus(
      state: IdentityState.confirmed,
      backup: BackupState.locked,
    );
    await app.settle();
    expect(find.text('I have neither of them'), findsOneWidget);
  });

  testWidgets('secrets that are missing can still be fetched', (tester) async {
    final (app, _) = await open(
      tester,
      const IdentityStatus(
        state: IdentityState.confirmed,
        backup: BackupState.locked,
        takesKey: true,
      ),
    );
    await app.press('See what to do');
    expect(find.text('Something is still missing'), findsOneWidget);
    expect(find.text('Enter recovery key'), findsOneWidget);
  });

  testWidgets('restoring shows how far it is', (tester) async {
    await open(
      tester,
      const IdentityStatus(
        state: IdentityState.confirmed,
        backup: BackupState.restoring,
        takesKey: true,
        hasSecrets: true,
        restoredChats: 3,
        chatsToRestore: 12,
      ),
    );
    expect(find.textContaining('3 of 12'), findsOneWidget);
  });

  testWidgets('one’s devices are listed, compared and signed out', (
    tester,
  ) async {
    final (app, identity) = await open(tester, allDone);
    OwnDevice device(String id, {bool isThis = false, bool isOk = true}) =>
        OwnDevice(
          id: id,
          name: id == 'NONAME' ? '' : 'Name of $id',
          lastUse: DateTime.now(),
          isThis: isThis,
          isConfirmed: isOk,
          canCompare: true,
          isFull: isOk && !isThis,
        );
    identity
      ..known = [
        device('THIS', isThis: true),
        device('LAPTOP'),
        device('NONAME', isOk: false),
      ]
      ..failure = AccountFailure.unreachable;
    await app.tap(find.bySemanticsLabel('Account'));
    await app.press('Devices');
    expect(find.textContaining('LAPTOP'), findsNothing);
    await app.press('Try again');
    expect(find.textContaining('Name of LAPTOP'), findsOneWidget);
    expect(find.textContaining('Device without a name'), findsOneWidget);
    // Only what is not confirmed yet, and never this one.
    expect(find.widgetWithText(AppButton, 'Compare'), findsOneWidget);
    await app.press('Compare');
    expect(identity.calls.last, 'compareDevice NONAME');
    identity.comparison.state = ComparisonState.confirmed;
    await app.settle();
    await app.press('Done');

    identity.approval = const ApprovalRequest();
    await app.tap(find.widgetWithText(AppButton, 'Sign out').at(1));
    // The question names it as the list does: anyone can choose a name.
    expect(find.textContaining('Name of LAPTOP'), findsOneWidget);
    expect(find.textContaining('LAPTOP\u2069'), findsWidgets);
    expect(find.textContaining('last used'), findsOneWidget);
    expect(identity.calls, isNot(contains('signOutDevice LAPTOP')));
    await app.tap(find.widgetWithText(AppButton, 'Sign out').last);
    await tester.enterText(find.byType(EditableText).last, 'invented');
    await app.press('Continue');
    expect(identity.approved, 'invented');
    expect(find.textContaining('Name of LAPTOP'), findsNothing);
    expect(find.textContaining('Name of THIS'), findsOneWidget);
  });

  /// Opens the question whose device it is, right after a comparison that the
  /// other device has asked for.
  Future<(AppTester, FakeComparison)> question(WidgetTester tester) async {
    final (app, identity) = await open(tester, allDone);
    final comparison = FakeComparison(state: ComparisonState.asked);
    identity.ask(comparison);
    await app.settle();
    await app.press('Accept');
    comparison.state = ComparisonState.comparing;
    await app.settle();
    await app.press('They are the same');
    comparison
      ..calls.clear()
      ..asksOwner = true
      ..state = ComparisonState.confirmed;
    await app.settle();
    // Not the one in the hand: it is named, as the list names it.
    expect(find.text('Whose is the other device?'), findsOneWidget);
    expect(find.textContaining('Work computer'), findsOneWidget);
    expect(find.textContaining('OTHER\u2069'), findsOneWidget);
    return (app, comparison);
  }

  AppButton done(WidgetTester tester) =>
      tester.widget(find.widgetWithText(AppButton, 'Done'));

  for (final (how, leave) in <(String, Future<void> Function(AppTester))>[
    ('Esc', (app) => app.tester.sendKeyEvent(LogicalKeyboardKey.escape)),
    ('the close button', (app) => app.tap(find.bySemanticsLabel('Close').last)),
    ('a click beside it', (app) => app.tester.tapAt(const Offset(5, 400))),
    (
      'the way back of the system',
      (app) async => app.tester.binding.handlePopRoute(),
    ),
    ('the lock', (app) => app.lock()),
  ]) {
    testWidgets('the question whose device it is ends by $how without a yes', (
      tester,
    ) async {
      final (app, comparison) = await question(tester);
      // Even if it was chosen, but not said.
      await app.tap(find.text('Mine'));
      await leave(app);
      await app.settle();
      expect(dialog, findsNothing);
      expect(comparison.calls, isNot(contains(startsWith('setOwner'))));
    });
  }

  testWidgets('no key answers whose device it is by accident', (tester) async {
    final (app, comparison) = await question(tester);
    expect(
      tester.widget<AppChoices<bool>>(find.byType(AppChoices<bool>)).value,
      isNull,
    );
    expect(done(tester).onPressed, isNull);
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await app.settle();
    }
    // It is still open, and nothing is chosen.
    expect(done(tester).onPressed, isNull);
    expect(comparison.calls, isEmpty);
    // What a yes gives away.
    expect(
      find.textContaining('your older messages and can confirm'),
      findsOneWidget,
    );
    expect(find.textContaining('Other Matrix apps'), findsOneWidget);

    await app.tap(find.text('Somebody else manages it'));
    await app.press('Done');
    expect(comparison.calls, ['setOwner false', 'cancel']);
    expect(dialog, findsNothing);
  });

  testWidgets('a yes to whose device it is takes two steps', (tester) async {
    final (app, comparison) = await question(tester);
    await app.tap(find.text('Mine'));
    expect(comparison.calls, isEmpty);
    comparison.failure = AccountFailure.wrongState;
    await app.press('Done');
    // It did not work, and can be tried again.
    expect(find.byType(AppNotice), findsWidgets);
    expect(comparison.calls, isEmpty);
    await app.press('Done');
    expect(comparison.calls, ['setOwner true', 'cancel']);
    expect(dialog, findsNothing);
  });

  testWidgets('the list says whose a device is and takes it back', (
    tester,
  ) async {
    final (app, identity) = await open(tester, allDone);
    OwnDevice device(
      String id, {
      bool isFull = false,
      bool asksOwner = false,
      bool isThis = false,
    }) => OwnDevice(
      id: id,
      name: 'Name of $id',
      lastUse: null,
      isThis: isThis,
      isConfirmed: true,
      canCompare: !isThis,
      isFull: isFull,
      asksOwner: asksOwner,
    );
    identity.known = [
      device('THIS', isThis: true),
      device('PHONE', isFull: true),
      device('WORK', asksOwner: true),
      device('OTHER'),
    ];
    await app.tap(find.bySemanticsLabel('Account'));
    await app.press('Devices');
    expect(find.text('Confirmed · yours'), findsOneWidget);
    expect(
      find.text('Confirmed · only new messages from here'),
      findsOneWidget,
    );
    expect(find.text('Confirmed · not compared here'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Compare'), findsOneWidget);
    // One for each of the other three, and the one of the account behind them.
    expect(find.widgetWithText(AppButton, 'Sign out'), findsNWidgets(4));

    // Taken back, but not by Enter.
    await app.press('Not mine any more');
    expect(find.textContaining('cannot be taken back'), findsOneWidget);
    expect(find.textContaining('Name of PHONE'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(identity.calls, ['devices']);
    await app.press('Not mine any more');
    await app.press('Not mine any more');
    expect(identity.calls, ['devices', 'setOwner PHONE false', 'devices']);
    expect(find.text('Confirmed · yours'), findsNothing);

    // And the question again, without another comparison.
    identity.calls.clear();
    final asks = find.widgetWithText(AppButton, 'Whose device is this?');
    expect(asks, findsNWidgets(2));
    await app.tap(asks.last);
    expect(find.textContaining('Name of WORK'), findsOneWidget);
    expect(done(tester).onPressed, isNull);
    await app.tap(find.text('Mine'));
    await app.press('Cancel');
    expect(identity.calls, isEmpty);
    await app.tap(asks.last);
    // What was chosen before is gone.
    expect(done(tester).onPressed, isNull);
    await app.tap(find.text('Mine'));
    await app.press('Done');
    expect(identity.calls, ['setOwner WORK true', 'devices']);
    expect(find.text('Confirmed · yours'), findsOneWidget);

    // Without the secrets nothing can be decided here.
    identity.status = const IdentityStatus(state: IdentityState.confirmed);
    await app.settle();
    expect(asks, findsNothing);
    expect(find.widgetWithText(AppButton, 'Not mine any more'), findsNothing);
    expect(find.widgetWithText(AppButton, 'Compare'), findsNothing);
  });

  testWidgets('a sign-out that fails shows what the device gets now', (
    tester,
  ) async {
    final (app, identity) = await open(tester, allDone);
    OwnDevice device({required bool isFull}) => OwnDevice(
      id: 'TABLET',
      name: 'Tablet',
      lastUse: null,
      isThis: false,
      isConfirmed: true,
      canCompare: true,
      isFull: isFull,
      asksOwner: !isFull,
    );
    identity
      ..known = [device(isFull: true)]
      ..left = device(isFull: false)
      ..approval = const ApprovalRequest();
    await app.tap(find.bySemanticsLabel('Account'));
    await app.press('Devices');
    await app.tap(find.widgetWithText(AppButton, 'Sign out').last);
    expect(find.text('Confirmed · yours'), findsOneWidget);
    await app.tap(find.widgetWithText(AppButton, 'Sign out').last);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    const less = 'Confirmed · only new messages from here';
    expect(find.text(less), findsOneWidget);
    expect(find.byType(AppNotice), findsWidgets);
    await app.press('Cancel');
    expect(find.text(less), findsOneWidget);
    expect(find.text('Confirmed · yours'), findsNothing);
  });

  testWidgets('the title of a chat leads to the other person', (tester) async {
    final (app, identity) = await open(tester, allDone);
    identity.person = const PersonIdentity(
      userId: ben,
      key: 'k3Jd8sPq2mVx',
      isCompared: false,
    );
    await app.tap(find.text('Ben'));
    await app.tap(find.byType(AppTitlePill));
    final row = find.widgetWithText(AppRow, 'Not compared yet');
    // A check mark would say that it was.
    expect(tester.widget<AppRow>(row).icon, AppIcons.shieldOpen);
    await app.tap(row);
    expect(find.textContaining('is certain only once'), findsOneWidget);
    expect(
      tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text,
      'k3Jd-8sPq-2mVx',
    );
    await app.press('Compare with pictures');
    expect(identity.calls, ['comparePerson a']);
    identity
      ..person = const PersonIdentity(
        userId: ben,
        key: 'k3Jd8sPq2mVx',
        isCompared: true,
      )
      ..comparison.state = ComparisonState.confirmed;
    await app.settle();
    await app.press('Done');
    expect(find.textContaining('You have compared'), findsOneWidget);
    // Not without a proven identity of one's own.
    identity.status = const IdentityStatus(
      state: IdentityState.confirmed,
      backup: BackupState.locked,
    );
    await app.settle();
    expect(find.textContaining('Finish your own identity'), findsOneWidget);
    // A workplace device never can, so it promises nothing.
    identity.status = const IdentityStatus(
      state: IdentityState.confirmed,
      keepsSecrets: false,
    );
    await app.settle();
    expect(find.textContaining('Finish your own identity'), findsNothing);
    expect(find.textContaining('on a device of your own'), findsOneWidget);
    expect(find.text('Compare with pictures'), findsNothing);
    // Back in the details, which know it too.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(
      tester.widget<AppRow>(find.widgetWithText(AppRow, 'Compared')).icon,
      AppIcons.shield,
    );
  });

  testWidgets('a new identity of somebody is accepted before it is compared', (
    tester,
  ) async {
    final (app, identity) = await open(tester, allDone);
    identity.person = const PersonIdentity(
      userId: ben,
      key: 'oldkey12',
      isCompared: true,
    );
    await app.tap(find.text('Ben'));
    await app.tap(find.byType(AppTitlePill));
    expect(find.widgetWithText(AppRow, 'Compared'), findsOneWidget);
    // While the details are open.
    identity.person = const PersonIdentity(
      userId: ben,
      key: null,
      isCompared: false,
    );
    app.account.timelines['a']!.issues = const [
      RecipientIssue(
        ben,
        RecipientProblem.identityChanged,
        name: 'Ben',
        identity: 'newkey12',
      ),
    ];
    await app.settle();
    expect(find.text('Compared'), findsNothing);
    final row = find.widgetWithText(AppRow, 'Identity');
    // The shield has a check mark.
    expect(tester.widget<AppRow>(row).icon, AppIcons.warning);
    await app.tap(row);
    expect(find.byType(IdentityDialog), findsOneWidget);
    expect(find.text('Compare with pictures'), findsNothing);
  });

  testWidgets('who is alone or in a group is not compared', (tester) async {
    final (app, _) = await open(tester, allDone);
    await app.tap(find.text('Ben'));
    await app.tap(find.byType(AppTitlePill));
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.widgetWithText(AppRow, 'Identity'), findsNothing);
  });

  testWidgets('messages from the backup say so', (tester) async {
    final (app, _) = await open(tester, allDone);
    app.account.timelines['a']!.messages = [
      message('From before', protection: Protection.restored),
    ];
    await app.tap(find.text('Ben'));
    expect(find.textContaining('from the backup'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('From before.*from the backup')),
      findsOneWidget,
    );
    await app.tester.tap(
      find.text('From before').last,
      buttons: kSecondaryButton,
    );
    await app.settle();
    await app.tap(find.text('Details'));
    expect(find.textContaining('does not show who wrote it'), findsOneWidget);
  });
}
