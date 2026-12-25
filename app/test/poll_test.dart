// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Polls in the conversation: what is seen, what is heard, and what is not given
// away.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_polls.dart';

final _onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

const _held = [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.altLeft];

final _lunch = samplePoll('Lunch?', ['Soup', 'Bread', 'Nothing']);

void main() {
  late FakeTimeline timeline;
  final texts = lookupAppLocalizations(const Locale('en'));

  Future<AppTester> open(
    WidgetTester tester,
    List<Message> talk, {
    Size size = desktop,
    double textScale = 1,
    Locale locale = const Locale('en'),
    Map<String, List<Message>> others = const {},
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    timeline = FakeTimeline(talk);
    app.account = FakeAccount(
      chats: [chat('a', name: 'Ben Brandt', last: talk.first)],
    )..timelines['a'] = timeline;
    await app.start(size: size, locale: locale, textScale: textScale);
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    await app.settle();
    return app;
  }

  /// All that a screen reader could say, on the whole screen.
  List<String> heard(WidgetTester tester) {
    final labels = <String>[];
    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      labels.addAll([data.label, data.value, data.hint, data.tooltip]);
      for (final id in data.customSemanticsActionIds ?? const <int>[]) {
        labels.add(CustomSemanticsAction.getAction(id)?.label ?? '');
      }
      node.visitChildren((child) {
        visit(child);
        return true;
      });
    }

    visit(
      tester
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!,
    );
    return labels.where((l) => l.isNotEmpty).toList();
  }

  List<String> seen(WidgetTester tester) => [
    for (final text in tester.widgetList<RichText>(
      find.descendant(
        of: find.byType(AppPoll),
        matching: find.byType(RichText),
      ),
    ))
      text.text.toPlainText(),
  ];

  List<double> bars(WidgetTester tester) => [
    for (final bar in tester.widgetList<AnimatedFractionallySizedBox>(
      find.descendant(
        of: find.byType(AppPoll),
        matching: find.byType(AnimatedFractionallySizedBox),
      ),
    ))
      bar.widthFactor!,
  ];

  testWidgets(
    'every answer says its number, its share and the own vote',
    variant: _onMac,
    (tester) async {
      final semantics = tester.ensureSemantics();
      await open(tester, [
        message(
          '',
          content: _lunch.counted([
            ...someVotes([3, 2]),
            sampleVote(anna, 'b'),
            sampleVote('@late:example.org', 'a'),
          ], isEnded: true),
        ),
      ]);
      expect(find.bySemanticsLabel(RegExp('PM:.*Poll: .*Lunch')), findsOne);
      final all = heard(tester)
          .map((l) => l.replaceAll('\u2068', '').replaceAll('\u2069', ''));
      expect(
        all,
        containsAllInOrder([
          texts.pollOneChoice,
          'Soup, answer 1 of 3, 4 of 7 votes, 57%, most votes',
          'Bread, answer 2 of 3, your vote, 3 of 7 votes, 43%',
          'Nothing, answer 3 of 3, 0 of 7 votes, 0%',
          'Poll ended · 7 votes',
        ]),
      );
      expect(
        seen(tester),
        containsAll(['4 · 57%', '3 · 43%', '0 · 0%', 'Poll ended · 7 votes']),
      );
      expect(bars(tester), [4 / 7, 3 / 7, 0]);
      // The winner is bold and has a sign, whatever the colour is.
      expect(
        find.descendant(
          of: find.byType(AppPoll),
          matching: find.byWidgetPredicate(
            (w) => w is AppIcon && w.icon == AppIcons.check,
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<Text>(find.text('Soup')).style!.fontWeight,
        FontWeight.w700,
      );
      expect(
        tester.widget<Text>(find.text('Bread')).style!.fontWeight,
        FontWeight.w400,
      );
      semantics.dispose();
    },
  );

  testWidgets(
    'before the own vote the result comes only when asked for',
    variant: _onMac,
    (tester) async {
      final semantics = tester.ensureSemantics();
      final poll = message(
        '',
        content: _lunch.counted([
          ...someVotes([3, 2]),
          sampleVote('@x:example.org', '', isReadable: false),
        ]),
      );
      final app = await open(tester, [poll]);
      void isSilent() {
        for (final text in [...seen(tester), ...heard(tester)]) {
          final said = text.replaceAll(RegExp(r'\d+:\d\d'), '');
          expect(said, isNot(matches(RegExp('60|40|%|3|cannot be read'))));
        }
        expect(bars(tester), everyElement(0));
      }

      // "of 3" is the number of answers.
      timeline.messages = [
        message(
          '',
          content: samplePoll('Lunch?', ['Soup', 'Bread']).counted([
            ...someVotes([3, 2]),
            sampleVote('@x:example.org', '', isReadable: false),
          ]),
        ),
      ];
      await app.settle();
      isSilent();
      expect(find.textContaining('5 votes'), findsOneWidget);

      await app.tap(find.text(texts.pollShowResult));
      await app.settle();
      expect(find.text('3 · 60%'), findsOneWidget);
      expect(find.text('1 vote cannot be read here'), findsOneWidget);
      expect(find.text(texts.pollShowResult), findsNothing);
      expect(bars(tester), [0.6, 0.4]);
      semantics.dispose();
    },
  );

  testWidgets(
    'the result can be reached by keys and by a screen reader',
    variant: _onMac,
    (tester) async {
      final semantics = tester.ensureSemantics();
      Message poll() => message('', content: _lunch.counted(someVotes([3, 2])));
      final app = await open(tester, [poll()]);
      // The way of every message: keys go to it, Enter opens its menu.
      for (final held in _held) {
        await tester.sendKeyDownEvent(held);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      for (final held in _held.reversed) {
        await tester.sendKeyUpEvent(held);
      }
      await app.settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      final entry = find.descendant(
        of: find.byType(AppMenuEntries),
        matching: find.text(texts.pollShowResult),
      );
      expect(entry, findsOneWidget);
      await app.tap(entry);
      await app.settle();
      expect(find.text('3 · 60%'), findsOneWidget);

      timeline.messages = [poll()];
      await app.settle();
      expect(find.text('3 · 60%'), findsNothing);
      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp('PM:.*Poll: ')),
      );
      final action = CustomSemanticsAction(label: texts.pollShowResult);
      tester.binding.performSemanticsAction(
        SemanticsActionEvent(
          type: SemanticsAction.customAction,
          viewId: tester.view.viewId,
          nodeId: node.id,
          arguments: CustomSemanticsAction.getIdentifier(action),
        ),
      );
      await app.settle();
      expect(find.text('3 · 60%'), findsOneWidget);
      semantics.dispose();
    },
  );

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      'a hidden poll gives nothing away before its end in $locale',
      variant: _onMac,
      (tester) async {
        final semantics = tester.ensureSemantics();
        final poll = samplePoll('Lunch?', [
          'Soup',
          'Bread',
        ], results: PollResults.hidden);
        final time = DateTime(2026, 1, 1, 12);
        Future<List<String>> all(
          List<PollVote> votes, {
          bool isEnded = false,
        }) async {
          final talk = [
            Message(
              id: 'poll',
              senderId: ben,
              senderName: 'Ben',
              time: time,
              content: poll.counted(votes, isEnded: isEnded),
              protection: Protection.confirmed,
            ),
          ];
          await open(tester, talk, locale: locale);
          await tester.tap(
            find.byType(AppPoll),
            buttons: kSecondaryButton,
            warnIfMissed: false,
          );
          await tester.pumpAndSettle();
          final result = [
            ...heard(tester),
            for (final text in tester.widgetList<RichText>(
              find.byType(RichText),
            ))
              text.text.toPlainText(),
            ...bars(tester).map((b) => '$b'),
          ];
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          return result;
        }

        final votes = [
          ...someVotes([7, 4]),
          sampleVote('@x:example.org', '', isReadable: false),
          sampleVote('@y:example.org', 'a', protection: Protection.none),
          sampleVote('@z:example.org', 'x'),
        ];
        final texts = lookupAppLocalizations(locale);
        // The whole screen with its menu is the same as if nobody had voted.
        final before = await all(votes);
        expect(before.join('\n'), contains(texts.pollWhenEnded));
        expect(before, isNot(contains(texts.pollShowResult)));
        await tester.pumpWidget(const SizedBox());
        expect(await all(const []), before);
        semantics.dispose();
      },
    );
  }

  testWidgets('nothing has won while something is missing', variant: _onMac, (
    tester,
  ) async {
    final app = await open(tester, [message('Hi')]);
    final check = find.descendant(
      of: find.byType(AppPoll),
      matching: find.byWidgetPredicate(
        (w) => w is AppIcon && w.icon == AppIcons.check,
      ),
    );
    Future<void> show(PollContent poll) async {
      timeline.messages = [message('', content: poll)];
      await app.settle();
    }

    final votes = someVotes([3, 2]);
    await show(_lunch.counted(votes, isEnded: true));
    expect(check, findsOneWidget);
    expect(find.text('Poll ended · 5 votes'), findsOneWidget);

    await show(
      _lunch.counted(votes, isEnded: true, state: PollVotesState.waiting),
    );
    expect(check, findsNothing);
    expect(find.text('Poll ended · At least 5 votes'), findsOneWidget);
    expect(find.text(texts.pollMayMiss), findsNothing);

    await show(
      _lunch.counted(votes, isEnded: true, state: PollVotesState.missing),
    );
    expect(check, findsNothing);
    expect(find.text(texts.pollMayMiss), findsOneWidget);

    await show(
      _lunch.counted([
        ...votes,
        sampleVote('@x:example.org', '', isReadable: false),
      ], isEnded: true),
    );
    expect(check, findsNothing);
    expect(find.text(texts.pollUnreadable(1)), findsOneWidget);
  });

  testWidgets('each doubt stands in words', variant: _onMac, (tester) async {
    final app = await open(tester, [message('Hi')]);
    final own = sampleVote(anna, 'a');
    final others = [
      texts.pollChangedLate,
      texts.pollFalseEnd,
      texts.pollOwnLate,
      texts.pollMayMiss,
      texts.pollUnreadable(1),
      texts.pollUnconfirmed(1),
      texts.pollUnencrypted(1),
      texts.pollRejected(1),
      texts.pollIgnored,
    ];
    for (final (note, poll) in [
      (null, _lunch.counted([own])),
      (texts.pollChangedLate, _lunch.counted([own], wasChangedLate: true)),
      (texts.pollFalseEnd, _lunch.counted([own], hasFalseEnd: true)),
      (
        texts.pollOwnLate,
        _lunch.counted([sampleVote(anna, 'a', minute: 40)], isEnded: true),
      ),
      (texts.pollMayMiss, _lunch.counted([own], state: PollVotesState.missing)),
      (
        texts.pollUnreadable(1),
        _lunch.counted([own, sampleVote(ben, '', isReadable: false)]),
      ),
      (
        texts.pollUnconfirmed(1),
        _lunch.counted([
          own,
          sampleVote(ben, 'a', protection: Protection.unconfirmed),
        ]),
      ),
      (
        texts.pollUnencrypted(1),
        _lunch.counted([
          own,
          sampleVote(ben, 'a', protection: Protection.none),
        ]),
      ),
      (texts.pollRejected(1), _lunch.counted([own, sampleVote(ben, 'x')])),
      (texts.pollIgnored, _lunch.counted([own], leavesOutIgnored: true)),
    ]) {
      timeline.messages = [message('', content: poll)];
      await app.settle();
      for (final other in others) {
        expect(
          find.text(other),
          other == note ? findsOneWidget : findsNothing,
          reason: '$note: $other',
        );
      }
    }
  });

  testWidgets(
    'the votes are asked for while somebody looks, and only then',
    variant: _onMac,
    (tester) async {
      // Far up it is not built.
      final app = await open(tester, [
        for (var i = 0; i < 60; i++) message('Message $i'),
        message(
          '',
          content: _lunch.counted(const [], state: PollVotesState.waiting),
        ),
      ]);
      List<String> asked() =>
          timeline.calls.where((c) => c.startsWith('votes')).toList();
      Message poll(PollVotesState state) => Message(
        id: 'p',
        senderId: ben,
        senderName: 'Ben',
        time: DateTime.now(),
        content: _lunch.counted(someVotes([1]), state: state),
        protection: Protection.confirmed,
      );
      expect(asked(), isEmpty);
      for (final state in [PollVotesState.complete, PollVotesState.missing]) {
        timeline.messages = [poll(state)];
        await app.settle();
        expect(asked(), isEmpty);
      }
      timeline.messages = [poll(PollVotesState.waiting)];
      await app.settle();
      expect(asked().toSet(), {'votes p'});
    },
  );

  testWidgets('the end leads to its poll', variant: _onMac, (tester) async {
    final poll = message('', content: _lunch.counted(someVotes([1])));
    final talk = [
      message(
        '',
        content: PollEndedContent(
          pollId: poll.id,
          question: 'Lunch?',
          isConfirmed: true,
        ),
      ),
      for (var i = 0; i < 40; i++) message('Message $i'),
      poll,
    ];
    final app = await open(tester, talk);
    expect(find.byType(AppPoll), findsNothing);
    await app.tap(find.textContaining('Poll ended').last);
    await app.settle();
    expect(find.byType(AppPoll), findsOneWidget);

    // A claim leads nowhere: it is not known to be about this poll.
    timeline.messages = [
      message('', content: PollEndedContent(pollId: poll.id)),
    ];
    await app.settle();
    final bubble = tester.widget<AppBubble>(find.byType(AppBubble));
    expect(bubble.links, isEmpty);
    expect(bubble.spokenActions.keys, isNot(contains(texts.pollShow)));
  });

  for (final (name, size, scale) in [
    ('a computer', desktop, 1.0),
    ('a phone with 200 %', const Size(360, 640), 2.0),
  ]) {
    testWidgets('long and odd texts fit on $name', variant: _onMac, (
      tester,
    ) async {
      await open(
        tester,
        [
          message(
            '',
            sender: anna,
            content:
                samplePoll('W' * 340, [
                  'x' * 340,
                  'e${'\u0301' * 300}',
                  'ماذا نطبخ',
                  '123.45 abc',
                  for (var i = 0; i < 16; i++) 'Answer $i of many',
                ], most: 20).counted([
                  ...someVotes([5000, 1]),
                  sampleVote(anna, 'abc'),
                ]),
          ),
        ],
        size: size,
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(AppPoll), findsOneWidget);
    });
  }

  testWidgets('a deleted poll shows nothing of itself', variant: _onMac, (
    tester,
  ) async {
    await open(tester, [message('', content: const RedactedContent())]);
    expect(find.byType(AppPoll), findsNothing);
  });

  testWidgets(
    'what is searched for is marked in the question and the answers',
    variant: _onMac,
    (tester) async {
      final app = await open(tester, [
        message('', content: _lunch.counted([sampleVote(anna, 'a')])),
      ]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await app.settle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AppFindBar),
          matching: find.byType(EditableText),
        ),
        'soup',
      );
      await app.settle();
      final poll = tester.widget<AppPoll>(find.byType(AppPoll));
      expect(poll.options.first.found, const [TextRange(start: 0, end: 4)]);
      expect(poll.found, isEmpty);
    },
  );
}
