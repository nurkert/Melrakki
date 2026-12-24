// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  const go = 'Sign in with the browser';
  final platform = TargetPlatformVariant.only(TargetPlatform.linux);

  Future<AppTester> open(WidgetTester tester, FakeAccount account) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..account = account
      // Another one after a lock, with what the first has stored.
      ..newAccount = () => account = FakeAccount(state: account.state)
        ..methods = account.methods
        ..failure = account.failure
        ..hasAccountPage = account.hasAccountPage
        ..browserSignIn = account.browserSignIn;
    await app.start();
    await app.unlock();
    return app;
  }

  Future<AppTester> atServer(
    WidgetTester tester, {
    Set<SignInMethod> methods = const {SignInMethod.browser},
  }) async {
    final app = await open(
      tester,
      FakeAccount(state: AccountState.signedOut)..methods = methods,
    );
    await tester.enterText(find.byType(EditableText), 'example.org');
    await app.press('Continue');
    return app;
  }

  testWidgets('goes to the browser and back', variant: platform, (
    tester,
  ) async {
    final app = await atServer(tester);
    expect(find.textContaining('never sees your password'), findsOneWidget);
    expect(find.text('With user name and password'), findsNothing);
    // By keyboard, without having to look for the button.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(app.browser.opened.single.host, 'login.example.org');
    expect(find.text('Continue in the browser'), findsOneWidget);
    expect(find.textContaining('login.example.org'), findsOneWidget);

    await app.press('Open the page again');
    expect(app.browser.opened, hasLength(2));
    expect(app.browser.answer(state: 'other'), isFalse);
    expect(app.browser.answer(), isTrue);
    await app.settle();
    expect(app.account.calls.last, startsWith('finishInBrowser '));
    expect(find.text('New chats appear here.'), findsOneWidget);
  });

  testWidgets('a password stays possible beside it', variant: platform, (
    tester,
  ) async {
    final app = await atServer(
      tester,
      methods: {SignInMethod.browser, SignInMethod.password},
    );
    expect(find.byType(EditableText), findsNothing);
    await app.press('With user name and password');
    await tester.enterText(find.byType(EditableText).first, 'anna');
    await tester.enterText(find.byType(EditableText).last, 'invented');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.text(go), findsOneWidget);
    await app.press('With user name and password');
    await tester.enterText(find.byType(EditableText).first, 'anna');
    await tester.enterText(find.byType(EditableText).last, 'invented');
    await app.press('Sign in');
    expect(app.account.calls.last, 'signIn anna invented');
  });

  testWidgets('says when a server offers nothing', variant: platform, (
    tester,
  ) async {
    await atServer(tester, methods: {});
    expect(find.textContaining('offers no way to sign in'), findsOneWidget);
    expect(find.text(go), findsNothing);
  });

  testWidgets('a cancel works at once', variant: platform, (tester) async {
    final app = await atServer(tester);
    await app.press(go);
    await app.press('Cancel');
    expect(find.text(go), findsOneWidget);
    expect(app.account.browserSignIn, isNull);
    expect(app.browser.answer(), isFalse);

    // Also while the server does not answer.
    final slow = Completer<void>();
    app.account.delay = slow.future;
    await app.press(go);
    expect(app.browser.opened, hasLength(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    slow.complete();
    await app.settle();
    expect(app.browser.opened, hasLength(1));
    expect(app.account.browserSignIn, isNull);
    expect(find.text(go), findsOneWidget);
  });

  testWidgets('says why it did not work', variant: platform, (tester) async {
    final app = await atServer(tester);
    app.browser.opens = false;
    await app.press(go);
    expect(find.textContaining('No browser could be opened'), findsOneWidget);

    app.browser.opens = true;
    await app.press(go);
    // Closing the page is an answer of its own, and needs no word.
    app.browser.closePage();
    await app.settle();
    expect(find.textContaining('interrupted'), findsNothing);
    expect(find.text(go), findsOneWidget);

    await app.press(go);
    await tester.pump(const Duration(minutes: 11));
    await app.settle();
    expect(find.textContaining('took too long'), findsOneWidget);
    expect(app.account.browserSignIn, isNull);

    await app.press(go);
    app.account.failure = AccountFailure.refused;
    app.browser.answer();
    await app.settle();
    expect(find.textContaining('refused'), findsOneWidget);
    expect(find.text(go), findsOneWidget);
  });

  testWidgets('leaves no way back open that nobody needs', variant: platform, (
    tester,
  ) async {
    final app = await atServer(tester);
    app.account.failure = AccountFailure.refused;
    await app.press(go);
    expect(app.browser.opened, isEmpty);
    expect(app.browser.isListening, isFalse);

    app.account.failure = null;
    final slow = Completer<void>();
    app.account.delay = slow.future;
    await app.press(go);
    expect(app.browser.isListening, isTrue);
    await app.lock();
    expect(app.browser.isListening, isFalse);
    slow.complete();
    await app.settle();
    expect(app.browser.opened, isEmpty);

    // One that is open waits through a lock.
    await app.unlock();
    app.account.delay = Future.value();
    await tester.enterText(find.byType(EditableText), 'example.org');
    await app.press('Continue');
    await app.press(go);
    await app.lock();
    expect(app.browser.isListening, isTrue);
  });

  testWidgets('a problem stays with its server', variant: platform, (
    tester,
  ) async {
    final app = await atServer(tester);
    app.account.failure = AccountFailure.refused;
    await app.press(go);
    expect(find.textContaining('refused'), findsOneWidget);
    app.account.failure = null;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.textContaining('refused'), findsNothing);
    await tester.enterText(find.byType(EditableText), 'two.example');
    await app.press('Continue');
    expect(find.text(go), findsOneWidget);
    expect(find.textContaining('refused'), findsNothing);
  });

  testWidgets('an answer waits behind the lock', variant: platform, (
    tester,
  ) async {
    final app = await atServer(tester);
    await app.press(go);
    await app.lock();
    expect(app.browser.answer(), isTrue);
    await app.settle();
    expect(app.phase, isA<Locked>());
    expect(app.account.calls, isNot(contains(startsWith('finishInBrowser'))));
    await app.unlock();
    await app.settle();
    expect(app.account.calls.last, startsWith('finishInBrowser '));
    expect(find.text('New chats appear here.'), findsOneWidget);
  });

  testWidgets('goes on waiting after a lock', variant: platform, (
    tester,
  ) async {
    final app = await atServer(tester);
    await app.press(go);
    await app.lock();
    await app.unlock();
    expect(find.text('Continue in the browser'), findsOneWidget);
    expect(app.browser.opened, hasLength(1));
    await app.press('Cancel');
    expect(find.text('Server or Matrix ID'), findsOneWidget);
  });

  testWidgets('after a restart it says that it is over', variant: platform, (
    tester,
  ) async {
    final account = FakeAccount(state: AccountState.signedOut)
      ..browserSignIn = BrowserSignIn(
        server: Uri.https('example.org'),
        page: Uri.https('login.example.org'),
        state: 'before',
        until: DateTime.now().add(const Duration(minutes: 5)),
        isRenewal: false,
      );
    final app = await open(tester, account);
    expect(find.textContaining('was interrupted'), findsOneWidget);
    expect(app.account.browserSignIn, isNull);
    expect(app.browser.opened, isEmpty);
  });

  group('a session that goes on', () {
    testWidgets('in the browser', variant: platform, (tester) async {
      final app = await open(
        tester,
        FakeAccount()..methods = {SignInMethod.browser},
      );
      app.account.state = AccountState.passwordNeeded;
      await app.settle();
      await app.press('Sign in again');
      expect(find.byType(EditableText), findsNWidgets(1)); // the search
      await app.press(go);
      expect(find.text('Continue in the browser'), findsOneWidget);
      app.browser.answer();
      await app.settle();
      expect(find.byType(AppDialog), findsNothing);
      expect(find.text('Sign in again'), findsNothing);
      expect(app.account.state, AccountState.online);
    });

    testWidgets('without a dialog, after a lock', variant: platform, (
      tester,
    ) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.passwordNeeded)
          ..methods = {SignInMethod.browser},
      );
      await app.press('Sign in again');
      await app.press(go);
      await app.lock();
      app.account.failure = AccountFailure.refused;
      app.browser.answer();
      await app.unlock();
      await app.settle();
      expect(find.byType(AppDialog), findsNothing);
      expect(find.textContaining('refused'), findsOneWidget);
    });

    testWidgets('ends with the session', variant: platform, (tester) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.passwordNeeded)
          ..methods = {SignInMethod.browser},
      );
      await app.press('Sign in again');
      await app.press(go);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(app.browser.isListening, isTrue);
      app.account.state = AccountState.signedOut;
      await app.settle();
      expect(find.text('Server or Matrix ID'), findsOneWidget);
      expect(find.text('Continue in the browser'), findsNothing);
      expect(app.browser.isListening, isFalse);
      expect(app.account.browserSignIn, isNull);
    });

    testWidgets('and what went wrong ends with it too', variant: platform, (
      tester,
    ) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.passwordNeeded)
          ..methods = {SignInMethod.browser},
      );
      await app.press('Sign in again');
      app.account.failure = AccountFailure.refused;
      await app.press(go);
      await app.press('Cancel');
      expect(find.textContaining('refused'), findsOneWidget);
      app.account
        ..failure = null
        ..state = AccountState.online;
      await app.settle();
      app.account.state = AccountState.passwordNeeded;
      await app.settle();
      expect(find.textContaining('refused'), findsNothing);
      expect(find.textContaining('wants you to sign in'), findsOneWidget);
    });

    testWidgets('closing it opens no page afterwards', variant: platform, (
      tester,
    ) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.passwordNeeded)
          ..methods = {SignInMethod.browser},
      );
      await app.press('Sign in again');
      final slow = Completer<void>();
      app.account.delay = slow.future;
      await app.press(go);
      await app.press('Cancel');
      slow.complete();
      await app.settle();
      expect(app.browser.opened, isEmpty);
      expect(app.browser.isListening, isFalse);
    });

    testWidgets('the browser first, a password beside it', variant: platform, (
      tester,
    ) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.passwordNeeded)
          ..methods = {SignInMethod.browser, SignInMethod.password},
      );
      await app.press('Sign in again');
      expect(find.text('Account password'), findsNothing);
      await app.press('With user name and password');
      await tester.enterText(find.byType(EditableText).last, 'invented');
      await app.press('Continue');
      expect(app.account.calls.last, 'continueSession invented');

      app.account.state = AccountState.passwordNeeded;
      await app.settle();
      await app.press('Sign in again');
      // By keyboard, as on the page for signing in.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(app.browser.opened, hasLength(1));
    });

    testWidgets('asks the server which way, also again', variant: platform, (
      tester,
    ) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.passwordNeeded),
      );
      app.account.failure = AccountFailure.unreachable;
      await app.press('Sign in again');
      expect(find.textContaining('does not answer'), findsOneWidget);
      app.account.failure = null;
      await app.press('Try again');
      expect(find.text('Account password'), findsOneWidget);
    });
  });

  testWidgets('the page of the account opens after a look at its address', (
    tester,
  ) async {
    final app = await open(tester, FakeAccount()..hasAccountPage = true);
    await app.tap(find.bySemanticsLabel('Account'));
    await app.tap(find.text('Account on your server'));
    expect(find.text('login.example.org'), findsOneWidget);
    expect(app.opened, isEmpty);
    app.opens = false;
    await app.press('Open in browser');
    expect(find.textContaining('No browser could be opened'), findsOneWidget);
    app.opens = true;
    await app.press('Open in browser');
    expect(app.opened.last.host, 'login.example.org');
  }, variant: platform);
}
