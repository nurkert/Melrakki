// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

Future<AppTester> _open(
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

final _listField = find.descendant(
  of: find.byType(AppSearchField),
  matching: find.byType(EditableText),
);
final _findField = find.descendant(
  of: find.byType(AppFindBar),
  matching: find.byType(EditableText),
);
final _composer = find.descendant(
  of: find.byType(AppComposer),
  matching: find.byType(EditableText),
);

bool _hasFocus(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(field).focusNode.hasPrimaryFocus;

Future<void> _keys(
  AppTester app,
  LogicalKeyboardKey key, [
  List<LogicalKeyboardKey> held = const [],
]) async {
  for (final k in held) {
    await app.tester.sendKeyDownEvent(k);
  }
  await app.tester.sendKeyEvent(key);
  for (final k in held.reversed) {
    await app.tester.sendKeyUpEvent(k);
  }
  await app.settle();
}

const _control = LogicalKeyboardKey.controlLeft;
const _shift = LogicalKeyboardKey.shiftLeft;

/// Two chats, and messages in both that a search finds.
({FakeAccount account, List<Message> ben}) _sample() {
  final start = DateTime.now();
  final messages = [
    for (var i = 0; i < 60; i++)
      message(
        i % 20 == 5 ? 'a zebra number $i' : 'plain text $i',
        time: start.subtract(Duration(minutes: i)),
      ),
  ];
  final account = FakeAccount(
    chats: [
      chat('a', name: 'Ben Brandt', last: messages.first),
      chat('b', name: 'Mira', people: ['Mira']),
      for (var i = 0; i < 8; i++) chat('g$i', name: 'Zebra group $i'),
    ],
    messages: {
      'a': messages,
      'b': [message('other text', sender: mira)],
    },
  );
  account.search.hits = [
    for (final m in messages)
      if (m.content case TextContent(:final text) when text.contains('zebra'))
        hit(text, chatId: 'a', messageId: m.id, time: m.time),
  ];
  return (account: account, ben: messages);
}

void main() {
  group('in the list', () {
    testApp('finds chats at once and messages a moment later', (tester) async {
      final app = await _open(tester, _sample().account);
      await tester.enterText(_listField, 'zebra');
      await tester.pump();
      expect(find.text('Zebra group 0'), findsOneWidget);
      expect(find.byType(AppSearchHit), findsNothing);
      await app.settle();
      expect(find.byType(AppSearchHit), findsNWidgets(3));
      expect(find.textContaining('messages on this device'), findsOneWidget);
      // Five chats, then the way to the others.
      expect(find.text('Zebra group 5'), findsNothing);
      await app.tap(find.text('Show all 8'));
      expect(find.text('Zebra group 5'), findsOneWidget);
    });

    testApp('typing asks once, and one letter not at all', (tester) async {
      final app = await _open(tester, _sample().account);
      await tester.enterText(_listField, 'z');
      await app.settle();
      expect(app.account.search.calls, isEmpty);
      for (final text in ['ze', 'zeb', 'zebr']) {
        await tester.enterText(_listField, text);
        await tester.pump(const Duration(milliseconds: 20));
      }
      await app.settle();
      expect(app.account.search.calls, ['find zebr']);
    });

    testApp('a late answer to an older text is dropped', (tester) async {
      final app = await _open(tester, _sample().account);
      app.account.search.hits.add(hit('only a giraffe', chatId: 'b'));
      final late = Completer<void>();
      app.account.search.delay = late.future;
      await tester.enterText(_listField, 'zebra number');
      await app.settle();
      app.account.search.delay = Future.value();
      await tester.enterText(_listField, 'giraffe');
      await app.settle();
      expect(find.byType(AppSearchHit), findsOneWidget);
      late.complete();
      await app.settle();
      expect(find.byType(AppSearchHit), findsOneWidget);
      expect(find.textContaining('giraffe', findRichText: true), findsWidgets);
    });

    testApp('goes to a hit, and the search stays', (tester) async {
      final sample = _sample();
      final app = await _open(tester, sample.account);
      await tester.enterText(_listField, 'zebra 45');
      await app.settle();
      await app.tap(find.byType(AppSearchHit));
      expect(find.textContaining('a zebra number 45'), findsWidgets);
      expect(
        tester.widget<AppSearchHit>(find.byType(AppSearchHit)).selected,
        isTrue,
      );
      expect(
        tester.widget<EditableText>(_listField).controller.text,
        'zebra 45',
      );
      // A chat ends it.
      await tester.enterText(_listField, 'mira');
      await app.settle();
      await app.tap(find.text('Mira').first);
      expect(tester.widget<EditableText>(_listField).controller.text, '');
    });

    testApp('works by keys: down, up, Enter and Esc', (tester) async {
      final app = await _open(tester, _sample().account);
      await _keys(app, LogicalKeyboardKey.keyF, [_control, _shift]);
      expect(_hasFocus(tester, _listField), isTrue);
      await tester.enterText(_listField, 'zebra number');
      await app.settle();
      await _keys(app, LogicalKeyboardKey.arrowDown);
      expect(_hasFocus(tester, _listField), isFalse);
      await _keys(app, LogicalKeyboardKey.arrowDown);
      await _keys(app, LogicalKeyboardKey.arrowUp);
      expect(_hasFocus(tester, _listField), isFalse);
      await _keys(app, LogicalKeyboardKey.arrowUp);
      expect(_hasFocus(tester, _listField), isTrue);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
      expect(app.container, isNotNull);
      expect(find.textContaining('a zebra number 5'), findsWidgets);
      expect(find.byType(AppComposer), findsOneWidget);
    });

    testApp('says honestly what it could not look at', (tester) async {
      final app = await _open(tester, _sample().account);
      final search = app.account.search;
      await tester.enterText(_listField, 'nowhere');
      await app.settle();
      expect(find.text('Nothing on this device matches.'), findsOneWidget);

      search.status = const SearchStatus(SearchReadiness.preparing, waiting: 9);
      await app.settle();
      expect(find.textContaining('still being prepared'), findsOneWidget);

      search.hits = [hit('nowhere at all', chatId: 'a')];
      search.status = const SearchStatus(SearchReadiness.ready);
      await app.settle();
      expect(find.byType(AppSearchHit), findsOneWidget);

      search.status = const SearchStatus(SearchReadiness.unavailable);
      await app.settle();
      expect(find.textContaining('does not work right now'), findsOneWidget);
    });

    testApp('says when new messages are missing', (tester) async {
      final app = await _open(tester, _sample().account);
      app.account.search.status = const SearchStatus(SearchReadiness.behind);
      await tester.enterText(_listField, 'nowhere');
      await app.settle();
      expect(find.textContaining('New messages are missing'), findsOneWidget);
    });

    testApp('looks behind pages without a hit before it says "nothing"', (
      tester,
    ) async {
      final app = await _open(tester, _sample().account);
      app.account.search.emptyPages = 3;
      await tester.enterText(_listField, 'zebra number');
      await app.settle();
      expect(find.byType(AppSearchHit), findsNWidgets(3));
      expect(find.text('Nothing on this device matches.'), findsNothing);
      await tester.enterText(_listField, 'nowhere');
      await app.settle();
      expect(find.text('Nothing on this device matches.'), findsOneWidget);
    });

    testApp('one letter: says that messages need two', (tester) async {
      final app = await _open(tester, _sample().account);
      await tester.enterText(_listField, 'q');
      await app.settle();
      expect(find.text('Nothing on this device matches.'), findsNothing);
      expect(
        find.text('Messages are searched from two letters on.'),
        findsOneWidget,
      );
    });

    testApp('whoever types at a result goes on in the field', (tester) async {
      final app = await _open(tester, _sample().account);
      await tester.enterText(_listField, 'zebr');
      await app.settle();
      await _keys(app, LogicalKeyboardKey.arrowDown);
      expect(_hasFocus(tester, _listField), isFalse);
      await _keys(app, LogicalKeyboardKey.keyA);
      final field = tester.widget<EditableText>(_listField).controller;
      expect(field.text, 'zebra');
      expect(field.selection, const TextSelection.collapsed(offset: 5));
      expect(_hasFocus(tester, _listField), isTrue);
      await _keys(app, LogicalKeyboardKey.arrowDown);
      await _keys(app, LogicalKeyboardKey.backspace);
      expect(field.text, 'zebr');
      expect(_hasFocus(tester, _listField), isTrue);
      // A shortcut is no text.
      await _keys(app, LogicalKeyboardKey.arrowDown);
      await _keys(app, LogicalKeyboardKey.keyX, [LogicalKeyboardKey.altLeft]);
      expect(field.text, 'zebr');
    });

    testApp('its keys again take the text for the next one', (tester) async {
      final app = await _open(tester, _sample().account);
      await tester.enterText(_listField, 'zebra');
      await app.settle();
      await _keys(app, LogicalKeyboardKey.keyF, [_control, _shift]);
      expect(
        tester.widget<EditableText>(_listField).controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
      );
    });

    testApp('a deleted message is gone at once, and back after undo', (
      tester,
    ) async {
      final own = message('my zebra', sender: anna);
      final account = FakeAccount(
        chats: [chat('a', name: 'Ben Brandt', last: own)],
        messages: {
          'a': [own],
        },
      );
      account.search.hits = [
        hit('my zebra', chatId: 'a', messageId: own.id, sender: anna),
      ];
      final app = await _open(tester, account);
      await tester.enterText(_listField, 'zebra');
      await app.settle();
      await app.tap(find.byType(AppSearchHit));
      await _keys(app, LogicalKeyboardKey.keyK, [LogicalKeyboardKey.altLeft]);
      await _keys(app, LogicalKeyboardKey.keyX, [LogicalKeyboardKey.altLeft]);
      expect(find.byType(AppSearchHit), findsNothing);
      await app.tap(find.text('Undo'));
      expect(find.byType(AppSearchHit), findsOneWidget);
    });

    testApp('more hits come while scrolling', (tester) async {
      final sample = _sample();
      sample.account.search.hits = [
        for (var i = 0; i < 70; i++) hit('many a lion $i', chatId: 'a'),
      ];
      final app = await _open(tester, sample.account);
      await tester.enterText(_listField, 'lion');
      await app.settle();
      for (var i = 0; i < 12; i++) {
        await tester.dragFrom(const Offset(160, 500), const Offset(0, -400));
        await app.settle();
      }
      expect(find.textContaining('lion 69', findRichText: true), findsWidgets);
    });

    testApp('on a phone, going back leads to the results', (tester) async {
      final app = await _open(tester, _sample().account, size: phone);
      await tester.enterText(_listField, 'zebra number');
      await app.settle();
      await app.tap(find.byType(AppSearchHit).first);
      expect(find.byType(AppComposer), findsOneWidget);
      await app.tap(
        find.byWidgetPredicate((w) => w is AppIconButton && w.label == 'Back'),
      );
      expect(find.byType(AppSearchHit), findsNWidgets(3));
    }, platform: TargetPlatform.android);
  });

  group('in a chat', () {
    Future<AppTester> openBar(
      WidgetTester tester,
      FakeAccount account, [
      String text = 'zebra',
    ]) async {
      final app = await _open(tester, account);
      await app.tap(find.text('Ben Brandt').first);
      await _keys(app, LogicalKeyboardKey.keyF, [_control]);
      expect(_hasFocus(tester, _findField), isTrue);
      await tester.enterText(_findField, text);
      await app.settle();
      return app;
    }

    AppFindBar bar(WidgetTester tester) =>
        tester.widget(find.byType(AppFindBar));

    testApp('begins at the newest and goes up and down', (tester) async {
      final app = await openBar(tester, _sample().account);
      expect(bar(tester).count, '1 of 3');
      expect(find.text('Searched from the beginning.'), findsNothing);
      expect(bar(tester).below.onPressed, isNull);
      await _keys(app, LogicalKeyboardKey.enter);
      expect(bar(tester).count, '2 of 3');
      expect(find.textContaining('a zebra number 25'), findsWidgets);
      // The keyboard stays where somebody types.
      expect(_hasFocus(tester, _findField), isTrue);
      await _keys(app, LogicalKeyboardKey.enter, [_shift]);
      expect(bar(tester).count, '1 of 3');
      await _keys(app, LogicalKeyboardKey.keyG, [_control]);
      await _keys(app, LogicalKeyboardKey.keyG, [_control]);
      expect(bar(tester).count, '3 of 3');
      expect(find.text('Searched from the beginning.'), findsOneWidget);
      expect(bar(tester).above.onPressed, isNull);
      // It does not begin again.
      await _keys(app, LogicalKeyboardKey.enter);
      expect(bar(tester).count, '3 of 3');
    });

    testApp('one ring stays around the hit it is at', (tester) async {
      final sample = _sample();
      final short = [for (var i = 0; i < 4; i++) message('a zebra $i')];
      sample.account.timelines['a'] = FakeTimeline(short);
      sample.account.search.hits = [
        for (final (i, m) in short.indexed)
          hit('a zebra $i', chatId: 'a', messageId: m.id),
      ];
      final app = await openBar(tester, sample.account);
      List<String> ringed() => [
        for (final bubble in tester.widgetList<AppBubble>(
          find.byType(AppBubble),
        ))
          if (bubble.isCurrentHit) bubble.text,
      ];
      await tester.pump(const Duration(seconds: 3));
      expect(ringed(), ['a zebra 0']);
      await _keys(app, LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 3));
      expect(ringed(), ['a zebra 1']);
      await _keys(app, LogicalKeyboardKey.escape);
      expect(ringed(), isEmpty);
    });

    testApp('says that older messages are still being prepared', (
      tester,
    ) async {
      final sample = _sample();
      final search = sample.account.search;
      final hits = search.hits;
      search
        ..hits = []
        ..status = const SearchStatus(
          SearchReadiness.preparing,
          waiting: 90000,
        );
      final app = await openBar(tester, sample.account);
      expect(bar(tester).count, 'No hits');
      expect(find.text('Searched from the beginning.'), findsNothing);
      expect(find.textContaining('still being prepared'), findsOneWidget);
      // It looks again by itself.
      search
        ..hits = hits
        ..status = const SearchStatus(SearchReadiness.ready);
      await app.settle();
      expect(bar(tester).count, '1 of 3');
      expect(find.textContaining('still being prepared'), findsNothing);
    });

    testApp('Esc closes it from its buttons and from the composer', (
      tester,
    ) async {
      final app = await openBar(tester, _sample().account);
      await _keys(app, LogicalKeyboardKey.tab);
      expect(_hasFocus(tester, _findField), isFalse);
      await _keys(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppFindBar), findsNothing);
      expect(_hasFocus(tester, _composer), isTrue);

      await _keys(app, LogicalKeyboardKey.keyF, [_control]);
      await app.tap(_composer);
      expect(_hasFocus(tester, _composer), isTrue);
      await _keys(app, LogicalKeyboardKey.escape);
      expect(find.byType(AppFindBar), findsNothing);
      expect(find.byType(AppComposer), findsOneWidget);
    });

    testApp('its keys again take the text for the next one', (tester) async {
      final app = await openBar(tester, _sample().account);
      await _keys(app, LogicalKeyboardKey.keyF, [_control]);
      expect(
        tester.widget<EditableText>(_findField).controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 5),
      );
    });

    for (final size in [phone, desktop]) {
      testApp('one step back of the system ends only the search, '
          '${size.width.round()} wide', (tester) async {
        final app = await _open(tester, _sample().account, size: size);
        await app.tap(find.text('Ben Brandt').first);
        await app.tap(find.byType(AppTitlePill));
        await app.tap(find.text('Search this chat'));
        expect(_findField, findsOneWidget);
        await tester.binding.handlePopRoute();
        await app.settle();
        expect(_findField, findsNothing);
        expect(find.byType(AppComposer), findsOneWidget);
        if (size == desktop) return;
        await tester.binding.handlePopRoute();
        await app.settle();
        expect(find.byType(AppComposer), findsNothing);
      }, platform: TargetPlatform.android);
    }

    testApp('the oldest hit lies below what the bar says', (tester) async {
      final sample = _sample();
      final short = sample.ben.take(6).toList();
      sample.account.timelines['a'] = FakeTimeline(short);
      sample.account.search.hits = [
        hit(
          'a zebra number 5',
          chatId: 'a',
          messageId: short.last.id,
          time: short.last.time,
        ),
      ];
      await openBar(tester, sample.account);
      expect(find.text('Searched from the beginning.'), findsOneWidget);
      final found = find.ancestor(
        of: find.text('a zebra number 5'),
        matching: find.byType(AppBubble),
      );
      expect(
        tester.getRect(found).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(AppFindBar)).bottom),
      );
    });

    testApp('marks what was found, also in links', (tester) async {
      final found = message('see https://zebra.example.org for a Zebra');
      final account = FakeAccount(
        chats: [chat('a', name: 'Ben Brandt', last: found)],
        messages: {
          'a': [found],
        },
      );
      account.search.hits = [
        hit(
          'see https://zebra.example.org for a Zebra',
          chatId: 'a',
          messageId: found.id,
        ),
      ];
      final app = await openBar(tester, account);
      List<TextRange> marks() =>
          tester.widget<AppBubble>(find.byType(AppBubble)).found;
      expect(marks(), hasLength(2));
      expect(
        tester.widget<AppBubble>(find.byType(AppBubble)).links,
        hasLength(1),
      );
      await _keys(app, LogicalKeyboardKey.escape);
      expect(marks(), isEmpty);
      expect(find.byType(AppFindBar), findsNothing);
      expect(_hasFocus(tester, _composer), isTrue);
    });

    testApp('says "1,000+" where there are more', (tester) async {
      final sample = _sample();
      sample.account.search.hits.addAll([
        for (var i = 0; i < 1100; i++) hit('zebra again', chatId: 'a'),
      ]);
      await openBar(tester, sample.account);
      expect(bar(tester).count, '1 of 1,000+');
    });

    testApp('loads older messages only when asked, and can be stopped', (
      tester,
    ) async {
      final sample = _sample();
      final timeline = FakeTimeline(sample.ben)
        ..endless = () => [
          for (var i = 0; i < 5; i++)
            message('older', time: DateTime(2025, 1, 1)),
        ];
      sample.account.timelines['a'] = timeline;
      sample.account.search
        ..hits = []
        ..reach['a'] = ChatReach(
          since: DateTime(2026, 3, 3, 12),
          isComplete: false,
          hasGap: true,
          unreadable: 2,
        );
      final app = await openBar(tester, sample.account);
      expect(bar(tester).count, 'No hits');
      expect(
        find.text(
          'Searched back to March 3, 2026. '
          'Some messages from this time are not on this device. '
          '2 messages cannot be read here.',
        ),
        findsOneWidget,
      );
      final before = timeline.calls.where((c) => c == 'loadOlder').length;
      await app.settle();
      expect(timeline.calls.where((c) => c == 'loadOlder').length, before);

      final wait = Completer<void>();
      timeline.delay = wait.future;
      await app.press('Load older');
      expect(find.textContaining('Loading older messages'), findsOneWidget);
      await app.press('Stop');
      timeline.delay = Future.value();
      wait.complete();
      await app.settle();
      expect(timeline.calls.where((c) => c == 'loadOlder').length, before + 1);

      await app.press('Load older');
      await app.settle();
      expect(timeline.calls.where((c) => c == 'loadOlder').length, before + 11);
      expect(find.text('Load older'), findsOneWidget);
    });

    testApp('says that it is offline', (tester) async {
      final sample = _sample();
      final timeline = FakeTimeline(
        sample.ben,
        older: [message('older', time: DateTime(2025))],
      );
      sample.account.timelines['a'] = timeline;
      sample.account.search
        ..hits = []
        ..reach['a'] = const ChatReach(isComplete: false);
      final app = await openBar(tester, sample.account);
      timeline.failure = AccountFailure.unreachable;
      await app.press('Load older');
      expect(
        find.descendant(
          of: find.byType(AppFindBar),
          matching: find.textContaining('server'),
        ),
        findsOneWidget,
      );
    });

    testApp('a hit that is far away is reached by a deliberate step', (
      tester,
    ) async {
      final sample = _sample();
      final far = message('zebra long ago', time: DateTime(2025));
      final timeline = FakeTimeline(sample.ben, older: [far]);
      sample.account.timelines['a'] = timeline;
      sample.account.search.hits = [
        hit('zebra long ago', chatId: 'a', messageId: far.id),
      ];
      final app = await openBar(tester, sample.account);
      expect(find.textContaining('further back'), findsOneWidget);
      expect(timeline.calls, isNot(contains('loadOlder')));
      await app.press('Go to message');
      await app.settle();
      expect(find.textContaining('zebra long ago'), findsWidgets);
      expect(find.textContaining('further back'), findsNothing);
      expect(_hasFocus(tester, _findField), isTrue);
    });

    testApp('another chat closes it', (tester) async {
      final app = await openBar(tester, _sample().account);
      await app.tap(find.text('Mira').first);
      expect(find.byType(AppFindBar), findsNothing);
      await app.tap(find.text('Ben Brandt').first);
      expect(find.byType(AppFindBar), findsNothing);
    });

    testApp('a new hit is counted without moving the place', (tester) async {
      final sample = _sample();
      final app = await openBar(tester, sample.account);
      await _keys(app, LogicalKeyboardKey.enter);
      expect(bar(tester).count, '2 of 3');
      final next = message('one more zebra');
      sample.account.search.hits.insert(
        0,
        hit('one more zebra', chatId: 'a', messageId: next.id),
      );
      sample.account.timelines['a']!.receive(next);
      await app.settle();
      expect(bar(tester).count, '3 of 4');
    });

    testApp('still searches what is there after the chat has ended', (
      tester,
    ) async {
      final sample = _sample();
      final app = await _open(tester, sample.account);
      await app.tap(find.text('Ben Brandt').first);
      await sample.account.timelines['a']!.end();
      sample.account.search.hits = [];
      await app.settle();
      await _keys(app, LogicalKeyboardKey.keyF, [_control]);
      await tester.enterText(_findField, 'zebra');
      await app.settle();
      expect(bar(tester).count, '1 of 3');
    });

    testApp('begins from the details of the chat on a phone', (tester) async {
      final app = await _open(tester, _sample().account, size: phone);
      await app.tap(find.text('Ben Brandt').first);
      await app.tap(find.byType(AppTitlePill));
      await app.tap(find.text('Search this chat'));
      expect(_findField, findsOneWidget);
      expect(app.account.search.calls, isEmpty);
      await tester.enterText(_findField, 'zebra');
      await app.settle();
      expect(bar(tester).count, '1 of 3');
      await app.tap(
        find.byWidgetPredicate(
          (w) => w is AppIconButton && w.label == 'Close the search',
        ),
      );
      expect(find.byType(AppTitlePill), findsOneWidget);
    }, platform: TargetPlatform.android);
  });
}
