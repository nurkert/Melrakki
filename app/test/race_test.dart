// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:app/src/chats/new_chat_controller.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// What happens when two things happen at once.
void main() {
  FakeAccount twoChats() => FakeAccount(
    chats: [
      chat('a', name: 'Ben Brandt'),
      chat('b', name: 'Mira'),
    ],
    messages: {
      'a': [message('something secret')],
      'b': [message('other text', sender: mira)],
    },
  );

  Future<AppTester> create(WidgetTester tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.newAccount = twoChats;
    return app;
  }

  final field = find.byType(EditableText).last;
  String typed(WidgetTester tester) =>
      tester.widget<EditableText>(field).controller.text;
  String? stored(AppTester app, String name) =>
      (app.phase as Unlocked).content.read(localStoreProvider)[name];
  void go(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);
  const hide = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const show = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];
  Future<void> wait(WidgetTester tester, [int milliseconds = 300]) =>
      tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: milliseconds)),
      );

  group('while the passphrase is checked', () {
    Future<void> submit(WidgetTester tester) async {
      await tester.enterText(find.byType(EditableText), testPassphrase);
      await tester.testTextInput.receiveAction(TextInputAction.done);
    }

    Future<void> staysLocked(WidgetTester tester, AppTester app) async {
      final seen = <AppPhase>[];
      app.container!.listen(appControllerProvider, (_, p) => seen.add(p));
      await app.until(() => seen.isNotEmpty);
      await app.lock();
      expect(seen, everyElement(isA<Locked>()));
      expect(find.text('Ben Brandt'), findsNothing);
      expect(typed(tester), '');
      await app.unlock();
      expect(find.text('Ben Brandt'), findsOneWidget);
    }

    testWidgets('the computer locks', (tester) async {
      final app = await create(tester);
      await app.start();
      await submit(tester);
      app.computerLocks.add(null);
      await staysLocked(tester, app);
    });

    testWidgets('the computer sleeps without saying so', (tester) async {
      final app = await create(tester);
      var uptime = Duration.zero;
      app.uptime = () => uptime;
      await app.start();
      await submit(tester);
      uptime = const Duration(minutes: 1);
      await staysLocked(tester, app);
    });
  });

  group('the texts of an account end with it', () {
    Future<AppTester> withDraft(WidgetTester tester) async {
      final app = await create(tester);
      await app.start();
      await app.unlock();
      await app.tap(find.text('Ben Brandt'));
      await tester.enterText(field, 'a draft of Anna');
      return app;
    }

    Future<void> isGone(AppTester app) async {
      app.newAccount = () => FakeAccount(state: AccountState.signedOut);
      await app.unlock();
      expect(app.storedDrafts, isEmpty);
      expect(stored(app, 'open_chat'), isNull);
    }

    testWidgets('when the time after a hard logout is over', (tester) async {
      final app = await withDraft(tester);
      expect(
        app.storedDrafts.values.single['a'],
        const Draft('a draft of Anna'),
      );
      app.account.state = AccountState.ended;
      await app.settle();
      app.account.state = AccountState.signedOut;
      await app.settle();
      await app.lock();
      await isGone(app);
    });

    testWidgets('when the app locks during the sign-out', (tester) async {
      final app = await withDraft(tester);
      final answer = Completer<void>();
      app.account
        ..delay = answer.future
        ..closing = answer.future;
      await app.tap(find.bySemanticsLabel('Account'));
      await app.press('Sign out');
      await app.press('Sign out');
      final locking = app.controller!.lock();
      await wait(tester);
      answer.complete();
      await app.lock();
      await locking;
      await isGone(app);
    });

    testWidgets('when another account is there at the next start', (
      tester,
    ) async {
      final app = await withDraft(tester);
      await app.lock();
      app.newAccount = () => twoChats()..userId = mira;
      await app.unlock();
      expect(find.text('a draft of Anna'), findsNothing);
      expect(find.text('something secret'), findsNothing);
    });

    testWidgets('also a new chat, a jump and what was typed about one', (
      tester,
    ) async {
      final app = await create(tester);
      await app.start();
      await app.unlock();
      final content = (app.phase as Unlocked).content;
      // As the screens do.
      content
        ..listen(newChatInputProvider, (_, _) {})
        ..listen(chatEditsProvider, (_, _) {});
      content.read(newChatInputProvider).search = 'a friend of Anna';
      content.read(chatEditsProvider)['a'] = ChatEdit();
      content.read(jumpProvider.notifier).open('a', messageId: 'far away');
      content.read(heldUnreadProvider.notifier).hold('a');
      expect(content.read(jumpProvider), isNotNull);
      app.account.state = AccountState.signedOut;
      await app.settle();
      app.account
        ..userId = mira
        ..state = AccountState.online;
      await app.settle();
      expect(content.read(newChatInputProvider).search, isEmpty);
      expect(content.read(chatEditsProvider), isEmpty);
      expect(content.read(jumpProvider), isNull);
      expect(content.read(heldUnreadProvider), isNull);
    });

    testWidgets('also the search and the open chat', (tester) async {
      final app = await create(tester);
      await app.start();
      await app.unlock();
      await app.tap(find.text('Ben Brandt'));
      await tester.enterText(find.byType(EditableText).first, 'brandt');
      await app.settle();
      app.account.state = AccountState.signedOut;
      await app.settle();
      app.account
        ..userId = mira
        ..chats = [chat('x', name: 'Mira')]
        ..state = AccountState.online;
      await app.settle();
      expect(find.text('Mira'), findsOneWidget);
      expect(find.text('Choose a chat'), findsOneWidget);
    });
  });

  group('a message that is being stored is no draft afterwards', () {
    Future<(AppTester, Completer<void>)> sending(WidgetTester tester) async {
      final app = await create(tester);
      await app.start();
      await app.unlock();
      final storing = Completer<void>();
      app.account.timelines['a']!.storing = storing.future;
      app.account.closing = storing.future;
      await app.tap(find.text('Ben Brandt'));
      await tester.enterText(field, 'only once');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      return (app, storing);
    }

    testWidgets('when the app locks', (tester) async {
      final (app, storing) = await sending(tester);
      final locking = app.controller!.lock();
      await wait(tester);
      storing.complete();
      await app.lock();
      await locking;
      expect(app.account.timelines['a']!.calls, ['send only once']);
      await app.unlock();
      expect(find.text('something secret'), findsOneWidget);
      expect(typed(tester), '');
    });

    testWidgets('when another chat is opened', (tester) async {
      final (app, storing) = await sending(tester);
      await app.tap(find.text('Mira'));
      storing.complete();
      await app.settle();
      await app.tap(find.text('Ben Brandt'));
      expect(typed(tester), '');
    });

    testWidgets('when its chat is open again', (tester) async {
      final (app, storing) = await sending(tester);
      await app.tap(find.text('Mira'));
      await app.tap(find.text('Ben Brandt'));
      await tester.enterText(field, 'only once and more');
      storing.complete();
      await app.settle();
      expect(typed(tester), ' and more');
    });
  });

  testWidgets('the program ends only when a running lock is done', (
    tester,
  ) async {
    final app = await create(tester);
    await app.start();
    await app.unlock();
    final closing = Completer<void>();
    app.account.closing = closing.future;
    final locking = app.controller!.lock();
    AppExitResponse? answer;
    final exit = tester.binding.handleRequestAppExit().then((a) => answer = a);
    await wait(tester);
    expect(answer, isNull);
    closing.complete();
    await app.until(() => answer != null);
    expect(app.account.isClosed, isTrue);
    await Future.wait([locking, exit]);
  });

  testWidgets('trying again after a lock shows the lock', (tester) async {
    final app = await create(tester);
    app.accountError = AccountFailure.startFailed;
    await app.start();
    await app.unlock();
    final retry = tester
        .widget<AppButton>(find.widgetWithText(AppButton, 'Try again'))
        .onPressed!;
    final locking = app.controller!.lock();
    retry();
    await app.lock();
    await locking;
    expect(app.phase, isA<Locked>());
    app.accountError = null;
  });

  testWidgets('a phone put away while it opens shows nothing', (tester) async {
    final app = await create(tester);
    app.suspendsInBackground = true;
    Completer<void>? opening;
    var isOpening = false;
    app.beforeAccount = () async {
      isOpening = opening != null;
      await opening?.future;
    };
    await app.start(size: phone);
    await app.unlock();
    go(tester, hide);
    await wait(tester);
    opening = Completer();
    final seen = <AppPhase>[];
    app.container!.listen(appControllerProvider, (_, p) => seen.add(p));
    go(tester, show);
    // Until it waits for the account.
    for (var i = 0; !isOpening; i++) {
      expect(i, lessThan(100));
      await wait(tester, 20);
      await tester.pump();
    }
    go(tester, hide);
    await wait(tester);
    opening.complete();
    for (var i = 0; i < 10; i++) {
      await wait(tester, 50);
      await tester.pump();
    }
    expect(seen.whereType<Unlocked>(), isEmpty);
    expect(app.phase, isA<Covered>());
    go(tester, show);
    await app.until(() => app.phase is Unlocked);
  });
}
