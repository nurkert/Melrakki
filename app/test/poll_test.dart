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
      expect(find.bySemanticsLabel(RegExp('[AP]M:.*Poll: .*Lunch')), findsOne);
      final all = heard(tester)
          .map((l) => l.replaceAll('\u2068', '').replaceAll('\u2069', ''));
      expect(
        all,
        containsAllInOrder([
          texts.pollOneChoice,
          'Soup, answer 1 of 3, 4 of 7 votes, 57%, most votes',
          'Bread, answer 2 of 3, your vote, 3 of 7 votes, 43%',
          'Nothing, answer 3 of 3, 0 of 7 votes, 0%',
          'Poll ended · 7 votes, ${texts.pollShowVotes}',
        ]),
      );
      expect(
        seen(tester),
        containsAll([
          '4 · 57%',
          '3 · 43%',
          '0 · 0%',
          'Poll ended · 7 votes · '
              '${texts.pollShowVotes.replaceAll(' ', '\u00A0')}',
        ]),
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
      expect(find.textContaining('1 vote cannot be read here'), findsOneWidget);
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
        find.bySemanticsLabel(RegExp('[AP]M:.*Poll: ')),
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
    expect(find.textContaining('Poll ended · 5 votes'), findsOneWidget);

    await show(
      _lunch.counted(votes, isEnded: true, state: PollVotesState.waiting),
    );
    expect(check, findsNothing);
    expect(
      find.textContaining('Poll ended · At least 5 votes'),
      findsOneWidget,
    );
    expect(find.textContaining(texts.pollMayMiss), findsNothing);

    await show(
      _lunch.counted(votes, isEnded: true, state: PollVotesState.missing),
    );
    expect(check, findsNothing);
    expect(find.textContaining(texts.pollMayMiss), findsOneWidget);

    await show(
      _lunch.counted([
        ...votes,
        sampleVote('@x:example.org', '', isReadable: false),
      ], isEnded: true),
    );
    expect(check, findsNothing);
    expect(find.textContaining(texts.pollUnreadable(1)), findsOneWidget);
  });

  /// The poll with everything that can be uncertain, and what is said of it in
  /// the order of the card.
  (PollContent, List<String>) doubtful() => (
    _lunch.counted(
      [
        ...someVotes([3, 2]),
        sampleVote('@v:example.org', '', isReadable: false),
        sampleVote('@w:example.org', 'a', protection: Protection.unconfirmed),
        sampleVote('@x:example.org', 'a', protection: Protection.none),
        sampleVote('@y:example.org', 'a', minute: 40),
        sampleVote('@z:example.org', 'x'),
        sampleVote(anna, 'c', minute: 40),
      ],
      isEnded: true,
      wasChangedLate: true,
      leavesOutIgnored: true,
      state: PollVotesState.missing,
    ),
    [
      texts.pollOwnLate,
      texts.pollMayMissWhy,
      texts.pollUnreadable(1),
      texts.pollChangedLate,
      texts.pollUnconfirmed(1),
      texts.pollUnencrypted(1),
      texts.pollRejected(2),
      texts.pollIgnored,
    ],
  );

  final warnings = find.descendant(
    of: find.byType(AppPoll),
    matching: find.byWidgetPredicate(
      (w) => w is AppIcon && w.icon == AppIcons.warning,
    ),
  );

  testWidgets(
    'the card says one thing that is uncertain, and the rest is one press away',
    variant: _onMac,
    (tester) async {
      final semantics = tester.ensureSemantics();
      final (poll, all) = doubtful();
      final app = await open(tester, [message('', content: poll)]);
      expect(warnings, findsOneWidget);
      // The own vote is never behind the press.
      expect(find.text(texts.pollOwnLate), findsOneWidget);
      for (final text in all.skip(1)) {
        expect(find.textContaining(text), findsNothing, reason: text);
      }
      expect(
        heard(tester),
        containsAllInOrder([
          'Poll ended · At least 6 votes, ${texts.pollShowVotes}',
          texts.pollOwnLate,
          '${texts.pollMayMiss}, ${texts.menuDetails}',
        ]),
      );
      final more = find.descendant(
        of: find.byType(AppPoll),
        matching: find.byWidgetPredicate(
          (w) =>
              w is AppPressable && (w.label ?? '').contains(texts.menuDetails),
        ),
      );
      expect(tester.getSize(more).height, greaterThanOrEqualTo(44));
      await app.tap(more);
      await app.settle();
      final said = [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(AppDialog),
            matching: find.byType(Text),
          ),
        ))
          ?text.data,
      ];
      expect(said, containsAllInOrder([texts.pollAboutResult, ...all]));
      semantics.dispose();
    },
  );

  testWidgets('each doubt has its words', variant: _onMac, (tester) async {
    final app = await open(tester, [message('Hi')]);
    final own = sampleVote(anna, 'a');
    PollVote other({
      String chosen = 'a',
      Protection protection = Protection.confirmed,
      bool isReadable = true,
      int minute = 0,
    }) => sampleVote(
      mira,
      chosen,
      protection: protection,
      isReadable: isReadable,
      minute: minute,
    );
    // Whether it is a warning, what is on the card, and what is behind it.
    for (final (doubt, own, rule, poll) in [
      (null, null, null, _lunch.counted([own])),
      (
        texts.pollChangedLateShort,
        null,
        null,
        _lunch.counted([own], wasChangedLate: true),
      ),
      (
        texts.pollFalseEndShort,
        null,
        null,
        _lunch.counted([own], hasFalseEnd: true),
      ),
      (
        texts.pollMayMiss,
        null,
        null,
        _lunch.counted([own], state: PollVotesState.missing),
      ),
      (
        texts.pollUnreadable(1),
        null,
        null,
        _lunch.counted([own, other(isReadable: false)]),
      ),
      (
        texts.pollUnconfirmed(1),
        null,
        null,
        _lunch.counted([own, other(protection: Protection.unconfirmed)]),
      ),
      (
        texts.pollUnencrypted(1),
        null,
        null,
        _lunch.counted([own, other(protection: Protection.none)]),
      ),
      // What only follows from the rules is no warning.
      (
        null,
        null,
        texts.pollRejected(1),
        _lunch.counted([own, other(chosen: 'x')]),
      ),
      (
        null,
        null,
        texts.pollRejected(1),
        _lunch.counted([own, other(minute: 40)], isEnded: true),
      ),
      (
        null,
        null,
        texts.pollIgnored,
        _lunch.counted([own], leavesOutIgnored: true),
      ),
      // Nor is what happened to the own vote, which is said at once.
      (
        null,
        texts.pollOwnLate,
        null,
        _lunch.counted([sampleVote(anna, 'a', minute: 40)], isEnded: true),
      ),
      (
        null,
        texts.pollOwnChangeLate,
        null,
        _lunch.counted([own, sampleVote(anna, 'b', minute: 40)], isEnded: true),
      ),
      (
        null,
        texts.pollOwnInvalid,
        null,
        _lunch.counted([sampleVote(anna, 'x')], isEnded: true),
      ),
      (
        null,
        texts.pollOwnUnencrypted,
        null,
        _lunch.counted([
          sampleVote(anna, 'a', protection: Protection.none),
        ], isEnded: true),
      ),
      (
        null,
        texts.pollOwnUnreadable,
        null,
        _lunch.counted([
          sampleVote(anna, '', isReadable: false),
        ], isEnded: true),
      ),
    ]) {
      timeline.messages = [message('', content: poll)];
      await app.settle();
      final card = tester.widget<AppPoll>(find.byType(AppPoll));
      final reason = '$doubt, $own, $rule';
      expect((card.doubt, card.ownNote), (doubt, own), reason: reason);
      expect(card.onMore != null, doubt != null || rule != null);
      expect(warnings, doubt == null ? findsNothing : findsOneWidget);
      if (doubt != null) {
        expect(find.textContaining(doubt), findsOneWidget, reason: reason);
      }
      if (own != null) expect(find.text(own), findsOneWidget);
      if (rule == null) continue;
      card.onMore!();
      await app.settle();
      expect(find.text(rule), findsOneWidget, reason: reason);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
    }
  });

  testWidgets(
    'before the result is shown nothing is said about it either',
    variant: _onMac,
    (tester) async {
      final app = await open(tester, [
        message(
          '',
          content: _lunch.counted(
            [
              ...someVotes([3, 2]),
              sampleVote(mira, 'x'),
            ],
            leavesOutIgnored: true,
            state: PollVotesState.missing,
          ),
        ),
      ]);
      AppPoll card() => tester.widget<AppPoll>(find.byType(AppPoll));
      expect((card().doubt, card().onMore), (null, null));
      timeline.messages = [
        message('', content: _lunch.counted(const [], hasFalseEnd: true)),
      ];
      await app.settle();
      expect(card().doubt, texts.pollFalseEndShort);
    },
  );

  testWidgets(
    'every answer has a ring from the start, unless nobody can choose',
    variant: _onMac,
    (tester) async {
      final app = await open(tester, [message('Hi')]);
      for (final (chosen, most, canVote) in [
        ('', 1, true),
        ('b', 1, true),
        ('ab', 2, true),
        ('', 1, false),
        ('b', 1, false),
        ('ab', 2, false),
      ]) {
        timeline.rights = ChatRights(canSend: true, canVote: canVote);
        timeline.messages = [
          message(
            '',
            content: samplePoll(
              'Lunch?',
              ['Soup', 'Bread', 'Nothing'],
              most: most,
            ).counted([if (chosen.isNotEmpty) sampleVote(anna, chosen)]),
          ),
        ];
        await app.settle();
        final rings = find.descendant(
          of: find.byType(AppPoll),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                switch (w.decoration) {
                  BoxDecoration(:final border?) => border is Border,
                  _ => false,
                },
          ),
        );
        expect(rings, findsNWidgets(canVote ? 3 : chosen.length));
        expect(
          find.textContaining(texts.pollNoRight),
          canVote ? findsNothing : findsOneWidget,
        );
        final left = {
          for (final text in ['Soup', 'Bread', 'Nothing'])
            tester.getTopLeft(find.text(text)).dx,
        };
        expect(left, hasLength(1));
      }
    },
  );

  for (final size in [desktop, const Size(360, 640)]) {
    testWidgets(
      'a result that comes moves nothing that is read at ${size.width}',
      variant: _onMac,
      (tester) async {
        Message at(String id, String text, [PollContent? poll]) => Message(
          id: id,
          senderId: ben,
          senderName: 'Ben',
          time: DateTime(2026, 1, 1, 12),
          content: poll ?? TextContent(text),
          protection: Protection.confirmed,
        );
        final (counted, _) = doubtful();
        final before = _lunch.counted([
          sampleVote(anna, 'a'),
        ], state: PollVotesState.waiting);
        List<Message> talk(PollContent poll) => [
          for (var i = 0; i < 12; i++) at('new$i', 'Newer $i'),
          at('low', 'Below'),
          at('poll', '', poll),
          at('high', 'Above'),
          for (var i = 0; i < 30; i++) at('old$i', 'Older $i'),
        ];
        final app = await open(tester, talk(before), size: size);
        // Both directions: from the newest up to it, and back from far above.
        for (final far in [false, true]) {
          timeline.messages = talk(before);
          await app.settle();
          final view = find.byType(AppTimelineView);
          await tester.drag(view, const Offset(0, -5000));
          await app.settle();
          if (far) {
            await tester.drag(view, const Offset(0, 1400));
            await app.settle();
          }
          for (final what in ['Below', 'Above']) {
            final words = find.text(what);
            // Up first when it comes from the newest.
            for (final step in far ? [-60.0, 60.0] : [60.0, -60.0]) {
              for (var i = 0; i < 60 && words.evaluate().isEmpty; i++) {
                await tester.drag(view, Offset(0, step));
                await app.settle();
              }
            }
            // Into the middle, where it is what somebody reads.
            await Scrollable.ensureVisible(
              tester.element(words),
              alignment: 0.5,
            );
            await app.settle();
            final place = tester.getTopLeft(words);
            final height = tester.getSize(find.byType(AppPoll)).height;
            timeline.messages = talk(counted);
            await app.settle();
            expect(tester.getTopLeft(words), place, reason: '$what, $far');
            expect(tester.getSize(find.byType(AppPoll)).height, isNot(height));
            timeline.messages = talk(before);
            await app.settle();
            expect(tester.getTopLeft(words), place, reason: '$what, $far');
          }
        }
      },
    );
  }

  testWidgets('showing the result moves nothing else', variant: _onMac, (
    tester,
  ) async {
    final app = await open(tester, [
      for (var i = 0; i < 20; i++) message('Newer $i'),
      message('', content: _lunch.counted(someVotes([3, 2]))),
      message('Above'),
      for (var i = 0; i < 20; i++) message('Older $i'),
    ]);
    final button = find.text(texts.pollShowResult).hitTestable();
    final above = find.text('Above').hitTestable();
    for (var i = 0; i < 60 && above.evaluate().isEmpty; i++) {
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 100));
      await app.settle();
    }
    final place = tester.getTopLeft(above);
    final height = tester.getSize(find.byType(AppPoll)).height;
    // Not by a helper that would scroll to it first.
    await tester.tap(button);
    await app.settle();
    expect(find.text('3 · 60%'), findsOneWidget);
    expect(tester.getSize(find.byType(AppPoll)).height, isNot(height));
    expect(tester.getTopLeft(above), place);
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
    ('a phone with 130 %', const Size(360, 640), 1.3),
    ('a phone with 200 %', const Size(360, 640), 2.0),
  ]) {
    testWidgets('long and odd texts fit on $name', variant: _onMac, (
      tester,
    ) async {
      final app = await open(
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
                  '\u{1F355}\u{1F355}\u{1F355}',
                  'No',
                  for (var i = 0; i < 14; i++) 'Answer $i of many',
                ], most: 20).counted([
                  ...someVotes([5000, 1]),
                  sampleVote(anna, 'abc'),
                ], state: PollVotesState.missing),
          ),
        ],
        size: size,
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
      final card = tester.widget<AppPoll>(find.byType(AppPoll));
      expect(card.options, hasLength(20));
      card.onMore!();
      await app.settle();
      expect(find.text(texts.pollAboutResult), findsOneWidget);
      expect(tester.takeException(), isNull);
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
