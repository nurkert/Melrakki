// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What can be done with one message, through the whole app.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/message_dialogs.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

void testApp(
  String description,
  WidgetTesterCallback body, {
  TargetPlatform platform = TargetPlatform.linux,
}) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(platform),
);

final _start = DateTime.now().subtract(const Duration(days: 2));

/// Messages from Ben and Anna in turns, the newest first.
List<Message> _talk(int count, {String name = 'line'}) => [
  for (var i = count; i > 0; i--)
    message(
      '$name $i',
      sender: i.isEven ? anna : ben,
      time: _start.add(Duration(minutes: i)),
    ),
];

void main() {
  late FakeTimeline timeline;

  Future<AppTester> open(
    WidgetTester tester,
    FakeTimeline messages, {
    Size size = desktop,
    bool isDirect = true,
    void Function(FakeAccount account)? prepare,
  }) async {
    timeline = messages;
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat(
          'a',
          name: 'Ben Brandt',
          isDirect: isDirect,
          last: message('last'),
        ),
        chat('b', name: 'Mira', people: ['Mira']),
      ],
    )..timelines['a'] = messages;
    prepare?.call(app.account);
    await app.start(size: size);
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    return app;
  }

  Future<void> keys(
    AppTester app,
    LogicalKeyboardKey key, {
    bool alt = false,
    bool control = false,
    bool shift = false,
  }) async {
    final held = [
      if (control) LogicalKeyboardKey.controlLeft,
      if (alt) LogicalKeyboardKey.altLeft,
      if (shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final k in held) {
      await app.tester.sendKeyDownEvent(k);
    }
    await app.tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await app.tester.sendKeyUpEvent(k);
    }
    await app.settle();
  }

  final composer = find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  String typed(WidgetTester tester) =>
      tester.widget<EditableText>(composer).controller.text;
  Finder bubble(String text) => find.byWidgetPredicate(
    (w) => w is AppBubble && w.text == text,
    description: 'bubble "$text"',
  );
  Future<void> menu(AppTester app, String text) async {
    // The row is wider than what is drawn.
    await app.tester.tap(
      find.descendant(of: bubble(text), matching: find.byType(AppBubbleLook)),
      buttons: kSecondaryButton,
    );
    await app.settle();
  }

  bool isShown(WidgetTester tester, String text) => find
      .descendant(
        of: bubble(text),
        matching: find.byType(AppBubbleLook).hitTestable(),
      )
      .evaluate()
      .isNotEmpty;

  group('replying', () {
    testApp('from the menu, with the quote and the draft kept', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      await menu(app, 'line 3');
      await app.tap(find.text('Reply'));
      expect(find.byType(AppReplyBar), findsOneWidget);
      await tester.enterText(composer, 'an answer');
      await app.tap(find.text('Mira'));
      expect(find.byType(AppReplyBar), findsNothing);
      await app.tap(find.text('Ben Brandt'));
      expect(typed(tester), 'an answer');
      final answered = timeline.state.messages.first.id;
      await tester.testTextInput.receiveAction(TextInputAction.newline);
      await app.tap(find.bySemanticsLabel('Send'));
      expect(timeline.calls, contains('send an answer > $answered'));
      expect(find.byType(AppReplyBar), findsNothing);
      expect(typed(tester), isEmpty);
      expect(
        tester.widget<AppBubble>(bubble('an answer')).quote!.text,
        'line 3',
      );
    });

    testApp('by key answers what the other said last, Esc lets go', (
      tester,
    ) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      await tester.enterText(composer, 'half a tho');
      await keys(app, LogicalKeyboardKey.keyA, alt: true);
      expect(
        tester.widget<AppReplyBar>(find.byType(AppReplyBar)).text,
        'line 3',
      );
      await keys(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppReplyBar), findsNothing);
      expect(typed(tester), 'half a tho');
    });

    testApp('by a finger towards the middle', platform: TargetPlatform.iOS, (
      tester,
    ) async {
      final app = await open(tester, FakeTimeline(_talk(3)), size: phone);
      final look = find.descendant(
        of: bubble('line 2'),
        matching: find.byType(AppBubbleLook),
      );
      // An own message goes to the left, and too little does nothing.
      await tester.drag(look, const Offset(-30, 0));
      await app.settle();
      await tester.drag(look, const Offset(140, 0));
      await app.settle();
      expect(find.byType(AppReplyBar), findsNothing);
      await tester.drag(look, const Offset(-140, 0));
      await app.settle();
      expect(
        tester.widget<AppReplyBar>(find.byType(AppReplyBar)).text,
        'line 2',
      );
    });

    testApp('ends when the message is deleted, the text stays', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      await keys(app, LogicalKeyboardKey.keyA, alt: true);
      await tester.enterText(composer, 'my words');
      await timeline.delete(timeline.state.messages.first.id);
      await app.settle();
      expect(find.byType(AppReplyBar), findsNothing);
      expect(typed(tester), 'my words');
    });
  });

  group('the answered message', () {
    FakeTimeline withAnswer(MessageReference reference) => FakeTimeline([
      message('the answer', sender: anna, replyTo: reference),
      ..._talk(60),
    ], older: _talk(9, name: 'older'));

    testApp('is found far away, and even if it is not loaded', (tester) async {
      final old = message('the question', time: _start);
      final app = await open(
        tester,
        FakeTimeline(
          [
            message(
              'the answer',
              sender: anna,
              replyTo: MessageReference(old.id, ReferenceState.found, old),
            ),
            ..._talk(60),
          ],
          older: [
            ..._talk(30, name: 'older'),
            old,
          ],
        ),
      );
      expect(bubble('the question'), findsNothing);
      await app.tap(find.byType(AppQuote));
      await app.settle();
      expect(timeline.calls, contains('loadOlder'));
      expect(isShown(tester, 'the question'), isTrue);
      expect(find.byType(AppToast), findsNothing);
    });

    testApp('comes from this device, however far away it is', (tester) async {
      final old = message('the question', time: _start);
      final app = await open(
        tester,
        FakeTimeline([
            message(
              'the answer',
              sender: anna,
              replyTo: MessageReference(old.id, ReferenceState.found, old),
            ),
            ..._talk(60),
          ], older: _talk(5, name: 'not needed'))
          ..stored = [..._talk(30, name: 'older'), old],
      );
      await app.tap(find.byType(AppQuote));
      await app.settle();
      // The server would not have it.
      expect(timeline.calls.first, 'loadUntil ${old.id}');
      expect(isShown(tester, 'the question'), isTrue);
    });

    testApp('is said to be missing', (tester) async {
      final app = await open(
        tester,
        withAnswer(const MessageReference('x', ReferenceState.missing)),
      );
      expect(find.text('Message not available'), findsOneWidget);
      await app.tap(find.byType(AppQuote));
      expect(find.textContaining('This message is not here'), findsOneWidget);
      // The server has said so, nothing is searched.
      expect(timeline.calls, isEmpty);
    });

    testApp('can be deleted or unreadable', (tester) async {
      final gone = message('', content: const RedactedContent());
      final app = await open(
        tester,
        FakeTimeline([
          message(
            'the answer',
            sender: anna,
            replyTo: MessageReference(gone.id, ReferenceState.found, gone),
          ),
          ..._talk(60),
          gone,
        ]),
      );
      expect(
        tester.widget<AppQuote>(find.byType(AppQuote)).text,
        'Message deleted',
      );
      await app.tap(find.byType(AppQuote));
      expect(isShown(tester, 'Message deleted'), isTrue);
    });

    testApp('says when the search fails, and nothing moves', (tester) async {
      final app = await open(
        tester,
        FakeTimeline([
          message(
            'the answer',
            sender: anna,
            replyTo: const MessageReference('x', ReferenceState.notLoaded),
          ),
        ], older: _talk(2)),
      );
      await app.settle();
      timeline.older = _talk(2);
      timeline.failure = AccountFailure.unreachable;
      await app.tap(find.byType(AppQuote));
      expect(find.textContaining('could not be loaded'), findsOneWidget);
    });
  });

  group('editing', () {
    testApp('arrow up takes the last own message into the field', (
      tester,
    ) async {
      final app = await open(tester, FakeTimeline(_talk(5)));
      await keys(app, LogicalKeyboardKey.arrowUp);
      expect(typed(tester), 'line 4');
      await tester.enterText(composer, 'line four');
      final id = timeline.state.messages[1].id;
      await keys(app, LogicalKeyboardKey.enter);
      expect(timeline.calls.last, 'edit $id line four');
      expect(typed(tester), isEmpty);
      final edited = tester.widget<AppBubble>(bubble('line four'));
      expect(edited.mark, 'edited');
      expect(edited.semanticLabel, contains('edited'));

      // Every wording can be read.
      edited.onMark!();
      await app.settle();
      expect(find.byType(MessageDetailsDialog), findsOneWidget);
      expect(find.text('line 4'), findsOneWidget);
      expect(find.text('First version'), findsOneWidget);
    });

    testApp('not while something is written', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      await tester.enterText(composer, 'new words');
      await app.settle();
      await keys(app, LogicalKeyboardKey.arrowUp);
      expect(typed(tester), 'new words');
    });

    testApp('brings back what was written before', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      await keys(app, LogicalKeyboardKey.keyA, alt: true);
      await tester.enterText(composer, 'half a thought');
      await keys(app, LogicalKeyboardKey.keyB, alt: true);
      expect(typed(tester), 'line 4');
      expect(find.text('Edit message'), findsOneWidget);
      // It survives going away.
      await app.tap(find.text('Mira'));
      await app.tap(find.text('Ben Brandt'));
      expect(typed(tester), 'line 4');
      await keys(app, LogicalKeyboardKey.escape);
      expect(typed(tester), 'half a thought');
      expect(find.textContaining('Reply to'), findsOneWidget);
    });

    testApp('says when a newer version cannot be shown', (tester) async {
      await open(
        tester,
        FakeTimeline([
          message('old words', edit: MessageEdit(_start, hidesNewer: true)),
        ]),
      );
      expect(
        tester.widget<AppBubble>(bubble('old words')).semanticLabel,
        contains('A newer version cannot be shown'),
      );
      expect(
        find.textContaining('A newer version cannot be shown'),
        findsOneWidget,
      );
    });

    testApp('a failed change can be repeated or dropped', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(2)));
      timeline.answer = FakeAnswer.refuses;
      final id = timeline.state.messages.first.id;
      await timeline.edit(id, 'refused words');
      await app.settle();
      expect(bubble('line 2'), findsOneWidget);
      expect(find.text('Change not sent'), findsOneWidget);
      // Its text is not lost.
      await keys(app, LogicalKeyboardKey.arrowUp);
      expect(typed(tester), 'refused words');
      await keys(app, LogicalKeyboardKey.escape);
      await app.tap(find.text('Leave it'));
      expect(find.text('Change not sent'), findsNothing);
      await timeline.edit(id, 'refused words');
      await app.settle();
      timeline.answer = FakeAnswer.accepts;
      await keys(app, LogicalKeyboardKey.keyW, alt: true);
      expect(bubble('refused words'), findsOneWidget);
    });
  });

  group('deleting', () {
    testApp('can be undone for a moment', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      await menu(app, 'line 4');
      await app.tap(find.text('Delete'));
      expect(bubble('line 4'), findsNothing);
      expect(bubble('Message deleted'), findsOneWidget);
      expect(timeline.calls, isEmpty);
      await app.tap(find.text('Undo'));
      expect(bubble('line 4'), findsOneWidget);
      await tester.pump(AppDurations.undo);
      expect(timeline.calls, isEmpty);
      // Also not when somebody leaves, which ends the time to undo.
      await app.tap(find.text('Mira'));
      expect(timeline.calls, isEmpty);
    });

    testApp('happens after that', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      final id = timeline.state.messages.first.id;
      await menu(app, 'line 4');
      await app.tap(find.text('Delete'));
      await tester.pump(AppDurations.undo);
      await app.settle();
      expect(timeline.calls, ['delete $id null']);
      expect(find.byType(AppToast), findsNothing);
      expect(bubble('Message deleted'), findsOneWidget);
    });

    testApp('also happens when the chat is left before', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      final id = timeline.state.messages.first.id;
      await menu(app, 'line 4');
      await app.tap(find.text('Delete'));
      await app.tap(find.text('Mira'));
      expect(timeline.calls, ['delete $id null']);
    });

    testApp('is not forgotten when the app locks before', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      final id = timeline.state.messages.first.id;
      await menu(app, 'line 4');
      await app.tap(find.text('Delete'));
      // The account is closing and takes nothing more.
      timeline.failure = AccountFailure.wrongState;
      await app.lock();
      timeline.calls.clear();
      app.account = FakeAccount(chats: [chat('a', name: 'Ben Brandt')])
        ..timelines['a'] = timeline;
      await app.unlock();
      await app.settle();
      expect(timeline.calls, contains('delete $id null'));
    });

    testApp('says when the server refuses, and shows it again', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      timeline.answer = FakeAnswer.refuses;
      await menu(app, 'line 4');
      await app.tap(find.text('Delete'));
      await tester.pump(AppDurations.undo);
      await app.settle();
      expect(bubble('line 4'), findsOneWidget);
      expect(find.text('Not deleted'), findsOneWidget);
    });

    testApp('of others asks first and tells who reads the reason', (
      tester,
    ) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      final id = timeline.state.messages.first.id;
      await menu(app, 'line 3');
      await app.tap(find.text('Delete for everybody …'));
      expect(find.textContaining('it is not encrypted'), findsOneWidget);
      expect(timeline.calls, isEmpty);
      await tester.enterText(find.byType(EditableText).last, 'spam');
      await app.press('Delete');
      expect(timeline.calls, ['delete $id spam']);
      expect(find.textContaining('Deleted by you'), findsOneWidget);
    });
  });

  group('reacting', () {
    testApp('from the menu, and again to take it back', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      final id = timeline.state.messages.first.id;
      for (final call in ['react $id 👍', 'takeBackReaction $id 👍']) {
        await menu(app, 'line 3');
        await app.tap(find.text('👍').last);
        expect(timeline.calls.last, call);
      }
      expect(find.byType(AppReactions), findsNothing);
    });

    testApp('with two clicks for a heart, but not with one', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      final id = timeline.state.messages.first.id;
      final look = find.descendant(
        of: bubble('line 3'),
        matching: find.byType(AppBubbleLook),
      );
      await tester.tap(look, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
      expect(timeline.calls, isEmpty);
      await tester.tap(look, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(look, kind: PointerDeviceKind.mouse);
      await app.settle();
      expect(timeline.calls, ['react $id ❤️']);
    });

    testApp('with any emoji, found by its name', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      final id = timeline.state.messages.first.id;
      await keys(app, LogicalKeyboardKey.keyR, alt: true);
      await app.tap(find.bySemanticsLabel('More emoji'));
      await app.until(() => find.text('😀').evaluate().isNotEmpty);
      expect(find.textContaining('not encrypted'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, 'hedgehog');
      await app.settle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(timeline.calls, ['react $id 🦔']);
      // The next time it is there without a search.
      expect(find.text('Recently used'), findsNothing);
      await keys(app, LogicalKeyboardKey.keyR, alt: true);
      await app.tap(find.bySemanticsLabel('More emoji'));
      await app.until(() => find.text('Recently used').evaluate().isNotEmpty);
    });

    testApp('shows who did', (tester) async {
      final app = await open(
        tester,
        FakeTimeline([
          message(
            'hello',
            reactions: [
              Reaction('👍', [person(mira), person(anna)], isMine: true),
            ],
          ),
        ]),
      );
      expect(
        find.bySemanticsLabel(RegExp('from you and others: .*Mira')),
        findsOneWidget,
      );
      await tester.tap(find.text('👍'), buttons: kSecondaryButton);
      await app.settle();
      expect(find.byType(MessageDetailsDialog), findsOneWidget);
      expect(find.text('Mira'), findsWidgets);
      expect(find.textContaining('not encrypted'), findsOneWidget);
    });
  });

  group('a file', () {
    FakeTimeline talk({String sender = anna}) => FakeTimeline([
      message(
        '',
        sender: sender,
        content: AttachmentContent(
          kind: AttachmentKind.picture,
          name: 'sea.jpg',
          caption: 'Look',
        ),
      ),
      ..._talk(1),
    ]);
    const shown = 'sea.jpg\nLook';

    testApp('is answered and gets a reaction', (tester) async {
      final app = await open(tester, talk(sender: ben));
      final id = timeline.state.messages.first.id;
      await menu(app, shown);
      await app.tap(find.text('👍').last);
      expect(timeline.calls.last, 'react $id 👍');
      expect(find.byType(AppReactions), findsOneWidget);
      await menu(app, shown);
      await app.tap(find.text('Reply'));
      await tester.enterText(composer, 'nice');
      await keys(app, LogicalKeyboardKey.enter);
      expect(timeline.calls.last, 'send nice > $id');
      expect(
        tester.widget<AppBubble>(bubble('nice')).quote!.text,
        contains('sea.jpg'),
      );
    });

    testApp('has a caption that can be changed', (tester) async {
      final app = await open(tester, talk());
      final id = timeline.state.messages.first.id;
      await keys(app, LogicalKeyboardKey.arrowUp);
      expect(typed(tester), 'Look');
      await tester.enterText(composer, 'Look there');
      await keys(app, LogicalKeyboardKey.enter);
      expect(timeline.calls.last, 'edit $id Look there');
      expect(bubble('sea.jpg\nLook there'), findsOneWidget);
    });

    testApp('comes back with a word when it may not be deleted', (
      tester,
    ) async {
      final app = await open(tester, talk());
      timeline.answer = FakeAnswer.refuses;
      await menu(app, shown);
      await app.tap(find.text('Delete'));
      expect(bubble(shown), findsNothing);
      await tester.pump(AppDurations.undo);
      await app.settle();
      expect(bubble(shown), findsOneWidget);
      expect(find.text('Not deleted'), findsOneWidget);
    });
  });

  group('others', () {
    testApp('are writing, below the name', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)), isDirect: false);
      timeline.typing = [person(mira)];
      await app.settle();
      expect(find.textContaining('is writing …'), findsOneWidget);
      timeline.typing = [];
      await app.settle();
      expect(find.textContaining('is writing …'), findsNothing);
    });

    testApp('never hide that a chat is not encrypted', (tester) async {
      final app = await open(
        tester,
        FakeTimeline(_talk(3)),
        prepare: (account) => account.changeChat('a', isEncrypted: false),
      );
      timeline.typing = [person(ben)];
      await app.settle();
      expect(find.text('Not encrypted · writing …'), findsOneWidget);
    });

    testApp('are told about writing, but not about editing', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(4)));
      await tester.enterText(composer, 'h');
      await tester.enterText(composer, '');
      expect(timeline.typingTold, [true, false]);
      await keys(app, LogicalKeyboardKey.arrowUp);
      await tester.enterText(composer, 'other words');
      expect(timeline.typingTold, [true, false]);
    });

    testApp('have read it', (tester) async {
      final app = await open(
        tester,
        FakeTimeline([
          message(
            'mine',
            sender: anna,
            readBy: [ReadReceipt(person(ben), DateTime.now())],
          ),
        ]),
      );
      await app.tap(find.byType(AppReaders));
      expect(find.text('Read up to here'), findsOneWidget);
      expect(find.text('Ben'), findsOneWidget);
    });
  });

  group('new messages', () {
    testApp('begin below a line, which is where the chat opens', (
      tester,
    ) async {
      final talk = _talk(80);
      final app = await open(
        tester,
        FakeTimeline(talk)..readUpTo = talk[40].id,
        prepare: (account) => account.changeChat('a', unread: 20),
      );
      expect(find.byType(AppNewLabel).hitTestable(), findsOneWidget);
      expect(isShown(tester, 'line 41'), isTrue);
      expect(bubble('line 80'), findsNothing);
      // Nothing is read that nobody has seen.
      expect(app.account.calls, isNot(contains(startsWith('markRead'))));
      await keys(app, LogicalKeyboardKey.end, control: true);
      expect(isShown(tester, 'line 80'), isTrue);
      expect(app.account.calls, contains(startsWith('markRead a')));
    });

    testApp('can be marked as unread again', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      final answer = Completer<void>();
      app.account.delay = answer.future;
      await keys(app, LogicalKeyboardKey.keyU, alt: true);
      // The list knows it before the call has ended.
      app.account.changeChat('a', isMarkedUnread: true);
      await app.settle();
      app.account.delay = Future.value();
      answer.complete();
      await app.settle();
      expect(app.account.calls.last, 'markUnread a');
      expect(composer, findsOneWidget, reason: 'the chat stays');
      await tester.pump(const Duration(minutes: 1));
      expect(app.account.calls.last, 'markUnread a');
      (app.phase as Unlocked).content
          .read(openChatProvider.notifier)
          .open(null);
      await app.settle();
      expect(app.account.calls.last, 'markUnread a');
      expect(
        find.bySemanticsLabel(RegExp('Ben Brandt, marked as unread')),
        findsOneWidget,
      );
      await app.tap(find.text('Ben Brandt'));
      expect(app.account.calls.last, startsWith('markRead a'));
    });
  });

  group('pins', () {
    testApp('are listed, lead to the message and go', (tester) async {
      final talk = _talk(80);
      final app = await open(
        tester,
        FakeTimeline(talk)..pins = [talk[70].id, talk[2].id],
      );
      expect(find.bySemanticsLabel('2 pinned messages'), findsOneWidget);
      await keys(app, LogicalKeyboardKey.keyT, alt: true, shift: true);
      expect(timeline.calls, ['loadPins']);
      await app.tap(find.text('line 10'));
      expect(find.byType(PinsDialog), findsNothing);
      expect(isShown(tester, 'line 10'), isTrue);
      await menu(app, 'line 10');
      await app.tap(find.text('Unpin'));
      expect(timeline.calls.last, 'unpin ${talk[70].id}');
      expect(find.bySemanticsLabel('1 pinned message'), findsOneWidget);
    });

    testApp('that failed can be repeated', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      timeline.answer = FakeAnswer.refuses;
      await menu(app, 'line 3');
      await app.tap(find.text('Pin'));
      await app.tap(find.byType(AppCountButton));
      expect(find.text('Not pinned'), findsWidgets);
      timeline.answer = FakeAnswer.accepts;
      await app.tap(find.text('Send again').last);
      expect(find.text('Not pinned'), findsNothing);
    });
  });

  group('who is out', () {
    testApp('can read, with the reason, and nothing else', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      await app.account.endChat('a', reason: 'The trip is over');
      await app.settle();
      expect(bubble('line 3'), findsOneWidget);
      expect(composer, findsNothing);
      expect(find.textContaining('has removed you'), findsOneWidget);
      expect(find.textContaining('The trip is over'), findsOneWidget);
      await menu(app, 'line 3');
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Reply'), findsNothing);
      await keys(app, LogicalKeyboardKey.escape);
      await app.press('Close chat');
      expect(bubble('line 3'), findsNothing);
      expect(app.account.directory.entries.endings, isEmpty);
    });

    testApp('of the right to write is told so', (tester) async {
      final app = await open(tester, FakeTimeline(_talk(3)));
      timeline.rights = const ChatRights();
      await app.settle();
      expect(composer, findsNothing);
      expect(find.text('You are not allowed to write here.'), findsOneWidget);
    });
  });

  testApp('a report says who sees it', (tester) async {
    final app = await open(tester, FakeTimeline(_talk(3)));
    await menu(app, 'line 3');
    await app.tap(find.text('Report …'));
    expect(find.textContaining('cannot read an encrypted'), findsOneWidget);
    await app.press('Report');
    expect(timeline.calls.single, startsWith('report'));
    expect(find.byType(AppToast), findsOneWidget);
    await tester.pump(AppDurations.undo);
    await app.settle();
    expect(find.byType(AppToast), findsNothing);
  });

  testApp('a long press opens the menu', platform: TargetPlatform.android, (
    tester,
  ) async {
    final app = await open(tester, FakeTimeline(_talk(3)), size: phone);
    await tester.longPress(
      find.descendant(
        of: bubble('line 3'),
        matching: find.byType(AppBubbleLook),
      ),
    );
    await app.settle();
    expect(find.text('Details'), findsOneWidget);
    expect(find.text('👍'), findsOneWidget);
  });

  testApp('the keyboard reaches the menu and everything in it', (tester) async {
    final app = await open(tester, FakeTimeline(_talk(3)));
    await keys(app, LogicalKeyboardKey.keyK, alt: true);
    await keys(app, LogicalKeyboardKey.enter);
    expect(find.text('Details'), findsOneWidget);
    // Past the six symbols and the plus to "Reply".
    for (var i = 0; i < 7; i++) {
      await keys(app, LogicalKeyboardKey.tab);
    }
    await keys(app, LogicalKeyboardKey.enter);
    expect(find.byType(AppReplyBar), findsOneWidget);
  });
}
