// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Fingers on the screens of the app. What a swipe does by itself is tested in
// app_ui.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/new_chat_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  final onPhone = TargetPlatformVariant.only(TargetPlatform.iOS);

  FakeAccount account({int messages = 3}) => FakeAccount(
    chats: [
      chat('a', name: 'Harz', last: message('last')),
      chat('b', name: 'Flat', last: message('other')),
    ],
    messages: {
      'a': [for (var i = 0; i < messages; i++) message('text $i')],
      'b': [message('in the flat')],
    },
  );

  Future<AppTester> open(
    WidgetTester tester, {
    FakeAccount? account,
    bool withVault = true,
  }) async {
    final app = await AppTester.create(tester);
    if (withVault) await app.createVault();
    if (account != null) app.account = account;
    await app.start(size: phone);
    if (withVault) await app.unlock();
    return app;
  }

  /// From the edge to [to], and stays there.
  Future<TestGesture> swipe(WidgetTester tester, double to) async {
    final finger = await tester.startGesture(const Offset(4, 420));
    for (var x = 4.0; x < to; x += 12) {
      await finger.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    return finger;
  }

  Future<void> swipeBack(AppTester app) async {
    await (await swipe(app.tester, 330)).up();
    await app.settle();
  }

  String? openChat(AppTester app) =>
      (app.phase as Unlocked).content.read(openChatProvider);

  testWidgets('leads from the conversation to the list and keeps the draft', (
    tester,
  ) async {
    final app = await open(tester, account: account());
    await app.tap(find.text('Harz'));
    await tester.enterText(find.byType(EditableText), 'half a thought');
    // With the keyboard open.
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    // Changing one's mind keeps text and keyboard.
    final finger = await swipe(tester, 200);
    expect(find.text('Flat'), findsOneWidget);
    expect(find.text('half a thought'), findsOneWidget);
    await finger.cancel();
    await app.settle();
    expect(openChat(app), 'a');
    expect(tester.testTextInput.isVisible, isTrue);
    expect(find.text('Flat'), findsNothing);

    await swipeBack(app);
    expect(openChat(app), isNull);
    expect(find.byType(AppComposer), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
    await app.tap(find.text('Harz').first);
    expect(find.text('half a thought'), findsOneWidget);
  }, variant: onPhone);

  testWidgets('ends with the lock, whatever the finger does', (tester) async {
    final app = await open(tester, account: account());
    await app.tap(find.text('Harz'));
    await tester.enterText(find.byType(EditableText), 'half a thought');
    final finger = await swipe(tester, 330);
    await app.lock();
    expect(app.phase, isA<Locked>());
    expect(find.text('text 0'), findsNothing);
    expect(find.text('Flat'), findsNothing);
    await finger.moveBy(const Offset(20, 0));
    await finger.up();
    await app.settle();
    expect(app.phase, isA<Locked>());

    // Nothing leads back from the lock.
    await swipeBack(app);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(await tester.binding.handlePopRoute(), isFalse);
    await app.settle();
    expect(app.phase, isA<Locked>());
    expect(find.text('Harz'), findsNothing);

    // The swipe did not count.
    await app.unlock();
    expect(openChat(app), 'a');
    expect(find.text('half a thought'), findsOneWidget);
  }, variant: onPhone);

  testWidgets('also a lock while the page is on its way', (tester) async {
    final app = await open(tester, account: account());
    await app.tap(find.text('Harz'));
    await (await swipe(tester, 330)).up();
    await tester.pump(const Duration(milliseconds: 16));
    await app.lock();
    expect(find.text('text 0', skipOffstage: false), findsNothing);
    expect(find.text('Flat', skipOffstage: false), findsNothing);
  }, variant: onPhone);

  testWidgets('and a lock while a finger holds the keyboard', (tester) async {
    final app = await open(tester, account: account(messages: 60));
    await app.tap(find.text('Harz'));
    await tester.enterText(find.byType(EditableText), 'half a thought');
    tester.view.display.size = phone * 2;
    addTearDown(tester.view.display.reset);
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await tester.pump();
    final told = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.textInput,
      (call) async {
        if (call.method.contains('Interactive')) told.add(call.method);
        return null;
      },
    );
    addTearDown(tester.testTextInput.register);
    final finger = await tester.startGesture(const Offset(200, 300));
    for (var i = 0; i < 25; i++) {
      await finger.moveBy(const Offset(0, 14));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(told, isNotEmpty);
    expect(told.last, contains('Move'));
    await app.lock();
    expect(app.phase, isA<Locked>());
    expect(told.last, contains('Up'));
    told.clear();
    await finger.moveBy(const Offset(0, 14));
    await finger.up();
    await app.settle();
    expect(told, isEmpty);
    expect(app.phase, isA<Locked>());
    expect(find.text('text 0', skipOffstage: false), findsNothing);
  }, variant: onPhone);

  testWidgets('a tap on the list opens the leaving chat again', (tester) async {
    final app = await open(tester, account: account());
    for (final (name, id, text) in [
      ('Harz', 'a', 'text 0'),
      ('Flat', 'b', 'in the flat'),
    ]) {
      if (openChat(app) == null) await app.tap(find.text('Harz'));
      await (await swipe(tester, 330)).up();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(openChat(app), 'a', reason: 'still on its way');
      await tester.tapAt(tester.getTopLeft(find.text(name).first));
      await app.settle();
      expect(openChat(app), id);
      expect(find.text(text).hitTestable(), findsOneWidget);
    }
  }, variant: onPhone);

  testWidgets('a phone turned on its side shows both and ends the swipe', (
    tester,
  ) async {
    final app = await open(tester, account: account());
    await app.tap(find.text('Harz'));
    await tester.enterText(find.byType(EditableText), 'half a thought');
    final finger = await swipe(tester, 330);
    tester.view.physicalSize = phone.flipped * 2;
    await tester.pump();
    await finger.moveBy(const Offset(50, 0));
    await finger.up();
    await app.settle();
    expect(openChat(app), 'a');
    expect(find.text('half a thought'), findsOneWidget);
    expect(find.text('Flat'), findsOneWidget);
    tester.view.physicalSize = phone * 2;
    await app.settle();
    expect(find.text('Flat'), findsNothing);
    expect(find.text('half a thought'), findsOneWidget);
  }, variant: onPhone);

  testWidgets('goes through the set-up without losing anything', (
    tester,
  ) async {
    final app = await open(tester, withVault: false);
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
    await tester.enterText(find.byType(EditableText), key.substring(0, 9));
    await swipeBack(app);
    expect(find.byType(AppKeySheet), findsOneWidget);
    await swipeBack(app);
    expect(find.byType(EditableText), findsNWidgets(2));
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      testPassphrase,
    );
    await app.press('Continue');
    expect(tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text, key);
    await app.press('I have written it down');
    expect(find.text(key.substring(0, 9)), findsOneWidget);
    for (var i = 0; i < 4; i++) {
      await swipeBack(app);
    }
    expect(find.text('Get started'), findsOneWidget);
    expect(app.vaultFolder.existsSync(), isFalse);
  }, variant: onPhone);

  testWidgets('goes back in the sign-in, but not while it works', (
    tester,
  ) async {
    final app = await open(
      tester,
      account: FakeAccount(state: AccountState.signedOut),
    );
    await tester.enterText(find.byType(EditableText), 'example.org');
    await app.press('Continue');
    expect(find.text('User name'), findsOneWidget);
    await swipeBack(app);
    expect(find.text('User name'), findsNothing);
    expect(find.text('example.org'), findsOneWidget);
    await app.press('Continue');
    await tester.enterText(find.byType(EditableText).first, 'anna');
    await tester.enterText(find.byType(EditableText).last, 'invented');
    app.account.delay = Future.delayed(const Duration(seconds: 20));
    await app.press('Sign in');
    await swipeBack(app);
    expect(find.text('User name'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    await app.settle();
  }, variant: onPhone);

  testWidgets('goes back inside the account, and away with a pull', (
    tester,
  ) async {
    final app = await open(tester, account: account());
    await app.tap(find.bySemanticsLabel('Account'));
    await app.press('Sign out');
    expect(find.text('Cancel'), findsOneWidget);
    final sheet = tester.getRect(find.byType(AppPageStack).last);
    final finger = await tester.startGesture(sheet.centerLeft);
    for (var i = 0; i < 25; i++) {
      await finger.moveBy(const Offset(12, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await app.settle();
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('Matrix ID'), findsOneWidget);
    await tester.fling(find.text('Account'), const Offset(0, 300), 1500);
    await app.settle();
    expect(find.byType(AppDialog), findsNothing);
    expect(app.account.calls, isNot(contains(startsWith('signOut'))));
  }, variant: onPhone);

  testWidgets('a new chat that was pulled away is still there', (tester) async {
    final app = await open(tester, account: account());
    Future<void> openDialog() =>
        app.tap(find.bySemanticsLabel('New conversation').first);
    final people = find
        .descendant(
          of: find.byType(NewChatDialog),
          matching: find.byType(EditableText),
        )
        .first;
    await openDialog();
    await tester.enterText(people, '@ben:example.org');
    await tester.fling(
      find.text('New conversation').last,
      const Offset(0, 400),
      1500,
    );
    await app.settle();
    expect(find.byType(NewChatDialog), findsNothing);
    await openDialog();
    expect(tester.widget<EditableText>(people).controller.text, isNotEmpty);
    // Whoever cancels means it.
    await app.press('Cancel');
    await openDialog();
    expect(tester.widget<EditableText>(people).controller.text, isEmpty);
  }, variant: onPhone);

  testWidgets('a tap on the status bar leads to the top', (tester) async {
    final app = await open(tester, account: account(messages: 60));
    Future<void> tapStatusBar() async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.statusBar.name,
        const JSONMethodCodec().encodeMethodCall(
          const MethodCall('handleScrollToTop'),
        ),
        (_) {},
      );
      await app.settle();
    }

    await app.tap(find.text('Harz'));
    expect(find.text('text 59'), findsNothing);
    // Not below a dialog.
    await tester.longPress(find.text('text 0'));
    await app.settle();
    await tapStatusBar();
    expect(find.text('text 59'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    await tapStatusBar();
    expect(find.text('text 59'), findsOneWidget);
    await swipeBack(app);

    app.account.chats = [for (var i = 0; i < 60; i++) chat('$i', name: 'c$i')];
    await app.settle();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await app.settle();
    expect(find.text('c0'), findsNothing);
    await tapStatusBar();
    expect(find.text('c0'), findsOneWidget);
  }, variant: onPhone);

  testWidgets('Esc and the command lead back in a narrow window', (
    tester,
  ) async {
    final app = await open(tester, account: account());
    for (final keys in [
      [LogicalKeyboardKey.escape],
      [LogicalKeyboardKey.altLeft, LogicalKeyboardKey.keyG],
    ]) {
      await app.tap(find.text('Harz').first);
      expect(openChat(app), 'a');
      for (final key in keys) {
        await tester.sendKeyDownEvent(key);
      }
      for (final key in keys.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await app.settle();
      expect(openChat(app), isNull, reason: '$keys');
    }
    // Side by side there is nothing to go back to.
    await app.tap(find.text('Harz').first);
    tester.view.physicalSize = desktop * 2;
    await app.settle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(openChat(app), 'a');
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}
