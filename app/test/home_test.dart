// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/src/home/new_chat_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// Runs as on a computer with Linux unless something else is asked for.
void testApp(
  String description,
  WidgetTesterCallback body, {
  TargetPlatform platform = TargetPlatform.linux,
}) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(platform),
);

void main() {
  Future<AppTester> open(
    WidgetTester tester,
    FakeAccount account, {
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = account;
    await app.start(size: size);
    await app.unlock();
    return app;
  }

  Future<void> keys(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool alt = false,
    bool control = false,
    bool shift = false,
  }) async {
    final held = [
      if (alt) LogicalKeyboardKey.altLeft,
      if (control) LogicalKeyboardKey.controlLeft,
      if (shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final k in held) {
      await tester.sendKeyDownEvent(k);
    }
    await tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await tester.sendKeyUpEvent(k);
    }
    await tester.pump();
  }

  /// What is copied from now on.
  List<String> clipboard(WidgetTester tester) {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    return copied;
  }

  void lifecycle(WidgetTester tester, AppLifecycleState state) =>
      tester.binding.handleAppLifecycleStateChanged(state);

  Finder composer() => find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  String typed(WidgetTester tester) =>
      tester.widget<EditableText>(composer()).controller.text;

  FakeAccount twoChats() => FakeAccount(
    chats: [
      chat('a', name: 'Ben Brandt', last: message('last')),
      chat('b', name: 'Mira', unread: 2, people: ['Mira']),
    ],
    messages: {
      'a': [message('first text')],
      'b': [message('other text', sender: mira)],
    },
  );

  group('sign-in', () {
    testApp('goes from the address to the chats', (tester) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.signedOut),
      );
      await tester.enterText(find.byType(EditableText), 'anna@example.org');
      await app.press('Continue');
      expect(find.textContaining('No Matrix server'), findsOneWidget);
      expect(app.account.calls, isEmpty);

      await tester.enterText(find.byType(EditableText), anna);
      app.account.failure = AccountFailure.unreachable;
      await app.press('Continue');
      expect(find.textContaining('Is the address right?'), findsOneWidget);
      await app.press('Continue');
      expect(app.account.calls.last, 'findServer example.org');
      expect(find.text(anna), findsOneWidget);

      // Back and forth loses the password, not the address.
      await tester.enterText(find.byType(EditableText).last, 'invented');
      await app.tap(find.bySemanticsLabel('Back'));
      expect(find.text(anna), findsOneWidget);
      await app.press('Continue');
      await app.press('Sign in');
      expect(app.account.calls.last, startsWith('findServer'));

      await tester.enterText(find.byType(EditableText).last, 'invented');
      final waiting = Completer<void>();
      app.account.delay = waiting.future;
      await app.press('Sign in');
      await app.press('Sign in');
      waiting.complete();
      await app.settle();
      expect(app.account.calls.where((c) => c.startsWith('signIn')), [
        'signIn $anna invented',
      ], reason: 'one attempt, however often it is pressed');
      expect(find.text('It is quiet here'), findsOneWidget);
    });

    testApp('says what cannot be done yet', (tester) async {
      final app = await open(
        tester,
        FakeAccount(state: AccountState.signedOut)
          ..methods = {SignInMethod.browser},
      );
      await tester.enterText(find.byType(EditableText), 'example.org');
      await app.press('Continue');
      expect(find.textContaining('only through the browser'), findsOneWidget);
      await app.press('Choose another server');
      expect(find.text('example.org'), findsOneWidget);
    });

    testApp('hides everything after a hard logout', (tester) async {
      final app = await open(tester, twoChats());
      await app.tap(find.text('Ben Brandt'));
      await tester.enterText(composer(), 'a draft');
      app.account.state = AccountState.ended;
      await app.settle();
      expect(find.text('Ben Brandt'), findsNothing);
      expect(find.text('a draft'), findsOneWidget);
      final copied = clipboard(tester);
      await app.press('Copy');
      expect(copied, ['a draft']);

      // An Enter that was meant for the message deletes nothing.
      await keys(tester, LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.byType(AppDialog), findsNothing);
      await app.press('Delete and sign in again');
      await keys(tester, LogicalKeyboardKey.enter);
      await app.settle();
      expect(find.byType(AppDialog), findsNothing);
      expect(app.account.calls, isNot(contains('deleteEndedData')));

      app.account.failure = AccountFailure.unexpected;
      await app.press('Delete and sign in again');
      await app.press('Delete');
      expect(find.textContaining('did not work'), findsOneWidget);
      await app.press('Delete and sign in again');
      await app.press('Delete');
      expect(find.text('Server or Matrix ID'), findsOneWidget);
    });

    testApp('continues after a soft logout', (tester) async {
      final app = await open(tester, twoChats());
      app.account.state = AccountState.passwordNeeded;
      await app.settle();
      expect(find.text('Ben Brandt'), findsOneWidget);
      await app.press('Enter password');
      app.account.failure = AccountFailure.wrongCredentials;
      await tester.enterText(find.byType(EditableText).last, 'wrong');
      await app.press('Continue');
      expect(find.textContaining('is not right'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, 'right');
      await app.press('Continue');
      expect(app.account.calls.last, 'continueSession right');
      expect(find.byType(AppDialog), findsNothing);
      expect(find.text('Enter password'), findsNothing);
    });

    testApp('warns before a sign-out that loses messages', (tester) async {
      final app = await open(tester, twoChats());
      await app.tap(find.bySemanticsLabel('Account'));
      await app.press('Sign out');
      app.account.failure = AccountFailure.keysNotBackedUp;
      await app.press('Sign out');
      expect(find.textContaining('they are lost'), findsOneWidget);
      expect(app.account.calls.last, 'signOut false');
      await app.press('Sign out and lose them');
      expect(app.account.calls.last, 'signOut true');
      expect(find.text('Server or Matrix ID'), findsOneWidget);
      expect(find.byType(AppDialog), findsNothing);
    });
  });

  group('chats', () {
    testApp('show the list beside the open one', (tester) async {
      final app = await open(tester, twoChats());
      expect(find.text('Choose a chat'), findsOneWidget);
      await app.tap(find.text('Ben Brandt'));
      expect(find.text('first text'), findsOneWidget);
      expect(find.text('Mira'), findsOneWidget);
      app.account.chats = [
        chat(
          'b',
          name: 'Mira',
          last: message('new one', sender: mira),
        ),
        ...app.account.chats.where((c) => c.id == 'a'),
      ];
      app.account.timelines['a']!.receive(message('just now'));
      await app.settle();
      expect(find.text('new one'), findsOneWidget);
      expect(find.text('just now'), findsOneWidget);
    });

    testApp('take turns on a phone', platform: TargetPlatform.android, (
      tester,
    ) async {
      final app = await open(tester, twoChats(), size: phone);
      final semantics = tester.ensureSemantics();
      await app.tap(find.text('Ben Brandt'));
      expect(find.text('first text'), findsOneWidget);
      expect(
        find.semantics.byLabel(RegExp('2 unread messages')),
        findsNothing,
        reason: 'the covered list is not read aloud',
      );
      // The gesture or button of Android.
      await tester.binding.handlePopRoute();
      await app.settle();
      expect(find.text('first text'), findsNothing);
      await app.tap(find.text('Mira'));
      await app.tap(find.bySemanticsLabel('Back'));
      expect(find.text('other text'), findsNothing);
      semantics.dispose();
    });

    testApp('can be searched', (tester) async {
      final app = await open(tester, twoChats());
      await keys(tester, LogicalKeyboardKey.keyF, control: true, shift: true);
      await app.settle();
      tester.testTextInput.enterText('mir');
      await app.settle();
      expect(find.text('Ben Brandt'), findsNothing);
      tester.testTextInput.enterText('nobody');
      await app.settle();
      expect(find.text('Nothing on this device matches.'), findsOneWidget);
      await app.tap(find.bySemanticsLabel('Clear the search'));
      expect(find.text('Ben Brandt'), findsOneWidget);
    });

    testApp('send text and keep drafts apart', (tester) async {
      final app = await open(tester, twoChats());
      await app.tap(find.text('Ben Brandt'));
      final timeline = app.account.timelines['a']!;
      // The field has the focus already.
      tester.testTextInput.enterText('  ');
      await keys(tester, LogicalKeyboardKey.enter);
      expect(timeline.calls, isEmpty);
      tester.testTextInput.enterText('hello');
      await keys(tester, LogicalKeyboardKey.enter);
      await app.settle();
      expect(timeline.calls, ['send hello']);
      expect(typed(tester), '');
      expect(find.text('hello'), findsOneWidget);

      await tester.enterText(composer(), 'half');
      await app.tap(find.text('Mira'));
      expect(typed(tester), '');
      await app.tap(find.text('Ben Brandt'));
      expect(typed(tester), 'half');

      timeline.failure = AccountFailure.unexpected;
      await app.tap(find.bySemanticsLabel('Send'));
      expect(typed(tester), 'half', reason: 'nothing typed is ever lost');
      expect(find.textContaining('did not work'), findsOneWidget);
    });

    testApp('offer a way out for failed messages', (tester) async {
      final account = twoChats();
      final failed = message('lost', sender: anna, delivery: Delivery.failed);
      account.timelines['a']!.receive(failed);
      final app = await open(tester, account);
      await app.tap(find.text('Ben Brandt'));
      final timeline = account.timelines['a']!..answer = FakeAnswer.refuses;
      await app.tap(find.text('Send again'));
      expect(timeline.calls.last, 'retry ${failed.id}');
      await keys(tester, LogicalKeyboardKey.keyW, alt: true);
      expect(timeline.calls, hasLength(2));
      // The key that undoes other things does not throw a text away, and the
      // one for this needs a chosen message.
      await keys(tester, LogicalKeyboardKey.keyZ, alt: true);
      await keys(tester, LogicalKeyboardKey.keyZ, alt: true, shift: true);
      await app.settle();
      expect(timeline.calls, hasLength(2));
      await keys(tester, LogicalKeyboardKey.keyK, alt: true);
      await keys(tester, LogicalKeyboardKey.keyZ, alt: true, shift: true);
      await app.settle();
      expect(timeline.calls.last, 'cancel ${failed.id}');
      expect(find.text('lost'), findsNothing);
    });

    testApp('stop sending while an identity is not confirmed', (tester) async {
      final app = await open(tester, twoChats());
      await app.tap(find.text('Ben Brandt'));
      final timeline = app.account.timelines['a']!
        ..issues = const [
          RecipientIssue(ben, RecipientProblem.identityChanged, identity: 'k1'),
        ];
      await app.settle();
      tester.testTextInput.enterText('hello');
      await keys(tester, LogicalKeyboardKey.enter);
      // A reaction would go to the unknown device as well.
      await keys(tester, LogicalKeyboardKey.keyL, alt: true);
      await keys(tester, LogicalKeyboardKey.keyR, alt: true);
      expect(timeline.calls, isEmpty);
      expect(find.bySemanticsLabel(RegExp('^React')), findsNothing);
      expect(typed(tester), 'hello');

      await app.press('Check');
      // Confirmed is what is shown, also when it changes underneath.
      timeline.issues = const [
        RecipientIssue(ben, RecipientProblem.identityChanged, identity: 'k2'),
      ];
      await app.settle();
      expect(find.textContaining('changed once more'), findsOneWidget);
      expect(tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text, 'k2');
      expect(find.textContaining('finds the same value'), findsOneWidget);
      app.account.failure = AccountFailure.identityChanged;
      await app.press('It is right, go on');
      expect(find.byType(AppDialog), findsOneWidget);
      await app.press('It is right, go on');
      expect(app.account.calls.last, 'confirmIdentity $ben k2');
      expect(find.byType(AppDialog), findsNothing);
      await app.tap(find.bySemanticsLabel('Send'));
      expect(timeline.calls, ['send hello']);
    });

    testApp('mention protection only if something is wrong', (tester) async {
      final account = FakeAccount(
        chats: [
          chat('a', name: 'Good'),
          chat('b', name: 'Open', isEncrypted: false),
        ],
        messages: {
          'a': [message('plain', protection: Protection.none), message('fine')],
          'b': [message('all plain', protection: Protection.none)],
        },
      );
      final app = await open(tester, account);
      await app.tap(find.text('Good'));
      expect(find.textContaining('Was not encrypted'), findsOneWidget);
      expect(find.text('Not encrypted'), findsNothing);
      await app.tap(find.text('Open'));
      expect(find.text('Not encrypted'), findsOneWidget);
      expect(find.textContaining('Was not encrypted'), findsNothing);
    });

    testApp('load older messages, and stop asking after a failure', (
      tester,
    ) async {
      final account = twoChats();
      final timeline = account.timelines['a']!
        ..older = [message('long ago')]
        ..failure = AccountFailure.unreachable;
      final app = await open(tester, account);
      await app.tap(find.text('Ben Brandt'));
      expect(timeline.calls, ['loadOlder']);
      expect(find.textContaining('does not answer'), findsOneWidget);
      await app.press('Try again');
      expect(find.text('long ago'), findsOneWidget);
      expect(timeline.calls, hasLength(2));
    });

    testApp('begin a new one, encrypted', (tester) async {
      final app = await open(tester, twoChats());
      await keys(tester, LogicalKeyboardKey.keyE, control: true);
      await app.settle();
      // The shortcut does not open a second one on top.
      await keys(tester, LogicalKeyboardKey.keyE, control: true);
      await app.settle();
      expect(find.byType(NewChatDialog), findsOneWidget);
      final field = find.descendant(
        of: find.byType(NewChatDialog),
        matching: find.byType(EditableText),
      );
      final found = find.descendant(
        of: find.byType(NewChatDialog),
        matching: find.text('Mira'),
      );
      await tester.enterText(field, 'mira');
      await app.settle();
      app.account.directory.failure = AccountFailure.unreachable;
      await app.tap(found);
      expect(find.textContaining('does not answer'), findsOneWidget);
      await app.tap(found);
      expect(app.account.directory.calls.last, 'startChat $mira');
      expect(find.byType(AppDialog), findsNothing);
      expect(app.account.calls.last, startsWith('openTimeline'));
      expect(typed(tester), '');
    });
  });

  group('reading', () {
    List<String> marks(AppTester app) => [
      for (final call in app.account.calls)
        if (call.startsWith('markRead')) call,
    ];
    AppConversationTile tile(WidgetTester tester, String name) =>
        tester.widget(find.widgetWithText(AppConversationTile, name));

    testApp('marks what is seen, and only that', (tester) async {
      final app = await open(tester, twoChats());
      expect(marks(app), isEmpty);
      await app.tap(find.text('Mira'));
      final timeline = app.account.timelines['b']!;
      final newest = timeline.state.messages.first.id;
      expect(marks(app), ['markRead b $newest false']);
      expect(tile(tester, 'Mira').unread, 0, reason: 'before the server knows');

      // Nobody looks at a window behind another one.
      lifecycle(tester, AppLifecycleState.inactive);
      timeline.receive(message('unseen', sender: mira));
      app.account.chats = [
        ...app.account.chats.where((c) => c.id == 'a'),
        chat('b', name: 'Mira', unread: 1, people: ['Mira']),
      ];
      await app.settle();
      expect(marks(app), hasLength(1));
      expect(tile(tester, 'Mira').unread, 1);
      lifecycle(tester, AppLifecycleState.resumed);
      await app.settle();
      expect(marks(app), hasLength(2));
      expect(tile(tester, 'Mira').unread, 0);
    });

    testApp('waits until the newest message is on the screen', (tester) async {
      final account = twoChats();
      final timeline = account.timelines['b'] = FakeTimeline([
        for (var i = 40; i > 0; i--) message('line $i', sender: mira),
      ]);
      final app = await open(tester, account);
      await app.tap(find.text('Mira'));
      await keys(tester, LogicalKeyboardKey.pageUp);
      await app.settle();
      expect(find.text('line 40'), findsNothing);
      final before = marks(app).length;
      timeline.receive(message('arrived below', sender: mira));
      account.chats = [chat('b', name: 'Mira', unread: 1)];
      await app.settle();
      expect(marks(app), hasLength(before));
      expect(tile(tester, 'Mira').unread, 1);
      await app.tap(find.text('1 new message'));
      expect(find.text('arrived below'), findsOneWidget);
      expect(marks(app), hasLength(before + 1));
    });

    testApp('tries again after it failed', (tester) async {
      final app = await open(tester, twoChats());
      app.account.timelines['b'] = FakeTimeline([message('x', sender: mira)]);
      await app.tap(find.text('Ben Brandt'));
      app.account.state = AccountState.offline;
      await app.tap(find.text('Mira'));
      app.account.calls.clear();
      app.account.failure = AccountFailure.unreachable;
      app.account.timelines['b']!.receive(message('y', sender: mira));
      app.account.changeChat('b', unread: 1);
      await app.settle();
      app.account.state = AccountState.online;
      await app.settle();
      expect(marks(app), hasLength(2));
      expect(marks(app).toSet(), hasLength(1));
    });
  });

  group('messages', () {
    testApp('can be reached and copied with the keyboard', (tester) async {
      final account = twoChats();
      account.timelines['a'] = FakeTimeline([
        for (var i = 40; i > 0; i--) message('line $i'),
      ]);
      final app = await open(tester, account);
      final copied = clipboard(tester);
      await app.tap(find.text('Ben Brandt'));
      tester.testTextInput.enterText('half');
      // The field keeps the keyboard while the messages move.
      await keys(tester, LogicalKeyboardKey.pageUp);
      await app.settle();
      expect(find.text('line 40'), findsNothing);
      await keys(tester, LogicalKeyboardKey.pageDown);
      await app.settle();
      expect(find.text('line 40'), findsOneWidget);
      await keys(tester, LogicalKeyboardKey.pageUp);
      await app.settle();
      await keys(tester, LogicalKeyboardKey.end, control: true);
      await app.settle();
      expect(find.text('line 40'), findsOneWidget);
      expect(typed(tester), 'half');

      await keys(tester, LogicalKeyboardKey.keyK, alt: true);
      await keys(tester, LogicalKeyboardKey.keyK, alt: true);
      await app.settle();
      await keys(tester, LogicalKeyboardKey.keyC, control: true);
      expect(copied, ['line 39']);
      await keys(tester, LogicalKeyboardKey.enter);
      await app.settle();
      await app.tap(find.text('Copy text'));
      expect(copied, ['line 39', 'line 39']);
      await keys(tester, LogicalKeyboardKey.escape);
      await app.settle();
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<AppComposer>(),
        isNotNull,
      );
    });

    testApp('offer a menu to the mouse', (tester) async {
      final app = await open(tester, twoChats());
      final copied = clipboard(tester);
      await app.tap(find.text('Ben Brandt'));
      await tester.tap(find.text('first text'), buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('Copy text'));
      expect(copied, ['first text']);
    });

    testApp('offer a menu to a finger', platform: TargetPlatform.iOS, (
      tester,
    ) async {
      final app = await open(tester, twoChats(), size: phone);
      final copied = clipboard(tester);
      await app.tap(find.text('Ben Brandt'));
      await tester.longPress(find.text('first text'));
      await app.settle();
      await app.tap(find.text('Copy text'));
      expect(copied, ['first text']);
    });

    testApp('open a link only after its address was shown', (tester) async {
      final account = twoChats();
      const address = 'https://bank.example@evil.example/login';
      account.timelines['a'] = FakeTimeline([message('Look: $address.')]);
      final app = await open(tester, account);
      await app.tap(find.text('Ben Brandt'));
      await tester.tapOnText(find.textRange.ofSubstring(address));
      await app.settle();
      expect(app.opened, isEmpty);
      expect(find.byType(AppDialog), findsOneWidget);
      expect(find.text('evil.example'), findsOneWidget);
      app.opens = false;
      await app.press('Open');
      expect(find.textContaining('did not work'), findsOneWidget);
      app.opens = true;
      await app.press('Open');
      expect(app.opened, [Uri.parse(address), Uri.parse(address)]);
      expect(find.byType(AppDialog), findsNothing);
    });

    testApp('say who wrote them if two have one name', (tester) async {
      final account = twoChats();
      account.timelines['a'] = FakeTimeline([
        message('from Mira', sender: mira, name: 'Ben', isNameShared: true),
        message('from Ben', isNameShared: true),
      ]);
      account.chats = [
        chat(
          'a',
          name: 'Group',
          isDirect: false,
          last: message('hi', isNameShared: true),
        ),
      ];
      final app = await open(tester, account);
      expect(find.textContaining(ben), findsOneWidget, reason: 'in the list');
      await app.tap(find.text('Group'));
      final bubbles = tester.widgetList<AppBubble>(find.byType(AppBubble));
      for (final (id, text) in [(mira, 'from Mira'), (ben, 'from Ben')]) {
        final bubble = bubbles.singleWhere(
          (b) => b.semanticLabel.contains(text),
        );
        expect(bubble.sender, contains(id));
        expect(bubble.semanticLabel, contains(id));
      }
    });
  });

  testApp('somebody who has left a chat with one person is named', (
    tester,
  ) async {
    final account = twoChats();
    final last = message('from Mira', sender: mira);
    account.timelines['a'] = FakeTimeline([last, message('from Ben')]);
    account.chats = [chat('a', name: 'Talk', contactId: ben, last: last)];
    final app = await open(tester, account);
    expect(find.textContaining('Mira'), findsOneWidget, reason: 'in the list');
    await app.tap(find.text('Talk'));
    final senders = {
      for (final bubble in tester.widgetList<AppBubble>(find.byType(AppBubble)))
        bubble.text: bubble.sender,
    };
    expect(senders['from Mira'], contains('Mira'));
    expect(senders['from Ben'], isNull);
  });

  testApp('the search ends with what was found', (tester) async {
    final app = await open(tester, twoChats());
    bool isInComposer() =>
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<AppComposer>() !=
        null;
    Future<void> search(String text) async {
      await keys(tester, LogicalKeyboardKey.keyF, control: true, shift: true);
      await app.settle();
      tester.testTextInput.enterText(text);
      await app.settle();
    }

    await search('mir');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await app.settle();
    expect(find.text('other text'), findsOneWidget);
    expect(find.text('Ben Brandt'), findsOneWidget, reason: 'the whole list');
    expect(isInComposer(), isTrue);

    // Also if that chat was open already.
    await search('mir');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await app.settle();
    expect(find.text('Ben Brandt'), findsOneWidget);
    expect(isInComposer(), isTrue);

    await search('mir');
    await keys(tester, LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.text('Ben Brandt'), findsOneWidget);
    expect(isInComposer(), isTrue);
  });

  testApp('who cannot read along is explained once', (tester) async {
    final account = twoChats();
    account.timelines['a']!.issues = const [
      RecipientIssue(ben, RecipientProblem.noKeys, name: 'Ben'),
    ];
    final app = await open(tester, account);
    await app.tap(find.text('Ben Brandt'));
    expect(find.byType(AppNotice), findsOneWidget);
    expect(find.textContaining(ben), findsOneWidget);
    await app.tap(find.text('Mira'));
    await app.tap(find.text('Ben Brandt'));
    expect(find.byType(AppNotice), findsNothing);
    await app.tap(find.text('Not everyone can read along'));
    expect(find.byType(AppDialog), findsOneWidget);
    expect(find.textContaining(ben), findsOneWidget);
  });

  testApp('the own identity can be compared', (tester) async {
    final app = await open(tester, twoChats());
    await app.tap(find.bySemanticsLabel('Account'));
    expect(
      tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text,
      'ownk-ey12-ownk-ey34',
    );
  });

  testApp('nothing typed is offered to a password manager', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = twoChats();
    Future<void> check(Finder field, {bool offered = false}) async {
      await tester.showKeyboard(field);
      expect(
        tester.testTextInput.setClientArgs!['autofill'],
        offered ? isNotNull : isNull,
      );
    }

    await app.start();
    await check(find.byType(EditableText));
    await app.press('Passphrase forgotten');
    await check(find.byType(EditableText));
    await app.press('Use the passphrase');
    await app.unlock();
    await check(find.byType(EditableText).first);
    await app.tap(find.text('Ben Brandt'));
    await check(composer());
    app.account.state = AccountState.signedOut;
    await app.settle();
    await check(find.byType(EditableText));
    await tester.enterText(find.byType(EditableText), anna);
    await app.press('Continue');
    await check(find.byType(EditableText).first, offered: true);
    await check(find.byType(EditableText).last, offered: true);
  });

  testApp('the button for the brightness says what comes next', (tester) async {
    final app = await open(tester, twoChats());
    await app.tap(find.bySemanticsLabel('Dark'));
    expect(find.bySemanticsLabel('Dark'), findsNothing);
    await app.tap(find.bySemanticsLabel('Light'));
    expect(find.bySemanticsLabel('Dark'), findsOneWidget);
  });

  testApp('everything works with the keyboard alone', (tester) async {
    final app = await open(tester, twoChats());
    await keys(tester, LogicalKeyboardKey.arrowDown, alt: true);
    await app.settle();
    expect(find.text('first text'), findsOneWidget);
    await keys(tester, LogicalKeyboardKey.arrowDown, alt: true);
    await app.settle();
    expect(find.text('other text'), findsOneWidget);
    tester.testTextInput.enterText('typed at once');
    await keys(tester, LogicalKeyboardKey.enter);
    expect(app.account.timelines['b']!.calls, ['send typed at once']);

    // The account dialog keeps the focus inside and gives it back.
    await keys(tester, LogicalKeyboardKey.keyA, control: true, shift: true);
    await app.settle();
    for (var i = 0; i < 6; i++) {
      await keys(tester, LogicalKeyboardKey.tab);
      expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<AppDialog>(),
        isNotNull,
      );
    }
    await keys(tester, LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.byType(AppDialog), findsNothing);
    await keys(tester, LogicalKeyboardKey.keyI, alt: true);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<AppComposer>(),
      isNotNull,
    );
  });

  testApp('reads the screen aloud in full sentences', (tester) async {
    final semantics = tester.ensureSemantics();
    final account = twoChats();
    account.timelines['a']!.receive(
      message('lost', sender: anna, delivery: Delivery.failed),
    );
    final app = await open(tester, account);
    await app.tap(find.text('Ben Brandt'));
    expect(find.semantics.byLabel(RegExp('Mira, 2 unread messages')), findsOne);
    expect(
      find.semantics.byLabel(RegExp('^You, .*: lost. Not sent')),
      findsOne,
    );
    expect(find.semantics.byLabel(RegExp('Ben.*, .*: first text')), findsOne);
    expect(find.semantics.byLabel('Message'), findsAtLeast(1));
    // Everything that can be pressed has a name.
    void check(SemanticsNode node) {
      final data = node.getSemanticsData();
      // A node that is read as a part of another one needs no own name.
      if (!node.isMergedIntoParent && data.hasAction(SemanticsAction.tap)) {
        expect('${data.label}${data.value}', isNotEmpty, reason: '$node');
      }
      node.visitChildren((child) {
        check(child);
        return true;
      });
    }

    check(
      tester
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    semantics.dispose();
  });
}
