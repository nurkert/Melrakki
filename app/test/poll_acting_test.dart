// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Starting, voting, changing and ending in the conversation, with the mouse, a
// finger, the keyboard and a screen reader.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/polls/end_poll_dialog.dart';
import 'package:app/src/polls/poll_dialog.dart';
import 'package:app/src/polls/votes_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_polls.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);

const _command = LogicalKeyboardKey.metaLeft;
const _shift = LogicalKeyboardKey.shiftLeft;
const _alt = LogicalKeyboardKey.altLeft;

final _lunch = samplePoll('Lunch?', ['Soup', 'Bread', 'Nothing']);

void main() {
  late FakeTimeline timeline;
  final texts = lookupAppLocalizations(const Locale('en'));

  Future<AppTester> open(
    WidgetTester tester,
    List<Message> talk, {
    Size size = desktop,
    ChatRights? rights,
    double textScale = 1,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    timeline = FakeTimeline(talk);
    if (rights != null) timeline.rights = rights;
    app.newAccount = () {
      final rights = timeline.state.rights;
      timeline = FakeTimeline(timeline.state.messages)..rights = rights;
      return FakeAccount(
        chats: [
          chat('a', name: 'Ben Brandt', last: talk.firstOrNull),
          chat('z', name: 'Somewhere else'),
        ],
      )..timelines['a'] = timeline;
    };
    await app.start(size: size, textScale: textScale);
    await app.unlock();
    await app.tap(find.text('Ben Brandt'));
    return app;
  }

  Future<void> press(
    AppTester app,
    LogicalKeyboardKey key, [
    List<LogicalKeyboardKey> held = const [],
  ]) async {
    for (final each in held) {
      await app.tester.sendKeyDownEvent(each);
    }
    await app.tester.sendKeyEvent(key);
    for (final each in held.reversed) {
      await app.tester.sendKeyUpEvent(each);
    }
    await app.settle();
  }

  Future<void> openForm(AppTester app) =>
      press(app, LogicalKeyboardKey.keyY, [_command, _shift]);

  /// Into whatever has the keyboard, and Enter.
  Future<void> type(AppTester app, String text, {bool enters = true}) async {
    app.tester.testTextInput.enterText(text);
    await app.settle();
    if (!enters) return;
    await app.tester.testTextInput.receiveAction(TextInputAction.next);
    await app.settle();
  }

  Finder inForm(Finder finder) =>
      find.descendant(of: find.byType(PollDialog), matching: finder);
  List<AppTextField> fields(WidgetTester tester) => tester
      .widgetList<AppTextField>(inForm(find.byType(AppTextField)))
      .toList();
  List<String?> errors(WidgetTester tester) => [
    for (final field in fields(tester)) field.error,
  ];
  AppButton button(WidgetTester tester, String label) =>
      tester.widget<AppButton>(find.widgetWithText(AppButton, label));
  List<String> acts() => [
    for (final call in timeline.calls)
      if (RegExp('^(vote|end|change|sendNew|retry|cancel) ').hasMatch(call))
        call,
  ];
  AppPoll card(WidgetTester tester) =>
      tester.widget<AppPoll>(find.byType(AppPoll).first);

  Future<void> openMenu(AppTester app, [Finder? on]) async {
    await app.tester.tap(
      on ?? find.byType(AppPoll).first,
      buttons: kSecondaryButton,
      warnIfMissed: false,
    );
    await app.settle();
  }

  Finder entry(String label) => find.descendant(
    of: find.byType(AppMenuEntries),
    matching: find.text(label),
  );

  group('the form', () {
    testWidgets('can be filled by keys alone', variant: _mac, (tester) async {
      final app = await open(tester, [message('Hi')]);
      await openForm(app);
      expect(find.byType(PollDialog), findsOneWidget);
      await type(app, 'Lunch?');
      await type(app, 'Soup');
      await type(app, 'Bread');
      // The last one made another.
      expect(fields(tester), hasLength(4));
      await type(app, 'Salad');
      // An empty one leads on instead, past the way to take it out.
      expect(fields(tester), hasLength(5));
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await app.settle();
      String focused() {
        final node = FocusManager.instance.primaryFocus!.context!;
        final pressable = node.findAncestorWidgetOfExactType<AppPressable>()!;
        if (pressable.label case final label?) return label;
        final found = <String>[];
        void visit(Element e) {
          if (e.widget case Text(:final data?)) found.add(data);
          e.visitChildElements(visit);
        }

        node.visitChildElements(visit);
        return found.first;
      }

      final way = <String>[];
      for (var i = 0; i < 12 && !way.contains(texts.pollStart); i++) {
        way.add(focused());
        if (const ['Several', 'When the poll ends'].contains(way.last)) {
          await press(app, LogicalKeyboardKey.space);
        }
        if (way.last == texts.pollStart) break;
        await press(app, LogicalKeyboardKey.tab);
      }
      expect(way, [
        texts.pollRemoveAnswer(4),
        texts.pollAddAnswer,
        texts.pollChooseOne,
        texts.pollChooseSeveral,
        texts.pollShownNow,
        texts.pollShownAtEnd,
        texts.pollDiscard,
        texts.pollStart,
      ]);
      await press(app, LogicalKeyboardKey.enter);
      expect(find.byType(PollDialog), findsNothing);
      expect(timeline.sentNew, [
        NewPoll(
          question: 'Lunch?',
          options: ['Soup', 'Bread', 'Salad'],
          most: null,
          results: PollResults.hidden,
        ),
      ]);
      expect(find.byType(AppPoll), findsOneWidget);
    });

    testWidgets('says what is missing and goes there', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [message('Hi')]);
      await openForm(app);
      expect(errors(tester), [null, null, null]);
      await app.press(texts.pollStart);
      expect(errors(tester), [
        texts.pollNeedsQuestion,
        texts.pollNeedsAnswers,
        null,
      ]);
      EditableText focused() => tester.widget<EditableText>(
        find.byWidgetPredicate(
          (w) => w is EditableText && w.focusNode.hasFocus,
        ),
      );
      expect(focused().controller, fields(tester)[0].controller);
      await type(app, 'Lunch?');
      await type(app, 'Soup');
      expect(errors(tester), [null, null, texts.pollNeedsAnswers]);
      await type(app, 'Soup', enters: false);
      expect(errors(tester), [null, null, texts.pollTwice]);
      await app.press(texts.pollStart);
      expect(timeline.sentNew, isEmpty);
      expect(focused().controller, fields(tester)[2].controller);
      await type(app, 'x' * 243, enters: false);
      expect(errors(tester).last, texts.pollTooLong(3));
      await type(app, 'Soup and bread', enters: false);
      expect(errors(tester), [null, null, null]);
      await app.press(texts.pollStart);
      expect(timeline.sentNew, hasLength(1));
    });

    testWidgets(
      'shows what is wrong, also with large letters',
      variant: _phone,
      (tester) async {
        final app = await open(
          tester,
          [message('Hi')],
          size: const Size(360, 640),
          textScale: 2,
        );
        await app.tap(find.bySemanticsLabel(texts.attachButton));
        await app.tap(entry(texts.actionNewPoll));
        Rect placeOf(String text) => tester.getRect(inForm(find.text(text)));
        final button = placeOf(texts.pollStart);
        await app.press(texts.pollStart);
        expect(
          placeOf(texts.pollNeedsQuestion).bottom,
          lessThan(button.top - 20),
        );
        await tester.enterText(
          inForm(find.byType(EditableText)).at(0),
          'Film?',
        );
        await tester.enterText(inForm(find.byType(EditableText)).at(1), 'Old');
        await app.press(texts.pollStart);
        final discard = placeOf(texts.pollDiscard);
        expect(
          placeOf(texts.pollNeedsAnswers).bottom,
          lessThan(discard.top - 10),
        );
      },
    );

    testWidgets('waits with a doubled answer while somebody types', (
      tester,
    ) async {
      final app = await open(tester, [message('Hi')]);
      await openForm(app);
      await type(app, 'Drinks?');
      await type(app, 'Tea');
      await type(app, 'Tea', enters: false);
      expect(errors(tester).last, isNull);
      await type(app, 'Teacake', enters: false);
      await app.tap(inForm(find.byType(EditableText)).first);
      expect(errors(tester).last, isNull);
      await app.tap(inForm(find.byType(EditableText)).last);
      await type(app, ' Tea ', enters: false);
      await app.tap(inForm(find.byType(EditableText)).first);
      expect(errors(tester).last, texts.pollTwice);
    }, variant: _mac);

    testWidgets('takes 20 answers, and takes them out again', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [message('Hi')]);
      await openForm(app);
      await type(app, 'Which one?');
      for (var i = 0; i < 20; i++) {
        await type(app, 'Answer $i');
      }
      expect(fields(tester), hasLength(21));
      expect(find.text(texts.pollAddAnswer), findsNothing);
      expect(find.text(texts.pollFull(20)), findsOneWidget);
      await app.tap(find.bySemanticsLabel(texts.pollRemoveAnswer(3)));
      expect(fields(tester), hasLength(20));
      expect(fields(tester)[3].controller.text, 'Answer 3');
      expect(find.text(texts.pollAddAnswer), findsOneWidget);
      await app.press(texts.pollStart);
      expect((timeline.sentNew.single as NewPoll).options, hasLength(19));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'is kept when it closes, over a lock and a restart',
      variant: _mac,
      (tester) async {
        final app = await open(tester, [message('Hi')]);
        await openForm(app);
        await type(app, 'Secret plan?');
        await type(app, 'Yes', enters: false);
        await app.tap(find.text(texts.pollShownAtEnd));
        await app.lock();
        expect(find.byType(PollDialog), findsNothing);
        await app.unlock();
        await app.settle();
        // The chat is open again. Nothing opens by itself, and the clip has it.
        expect(find.byType(PollDialog), findsNothing);
        await app.tap(find.bySemanticsLabel(texts.attachButton));
        await app.tap(entry(texts.pollContinue));
        expect(fields(tester).map((f) => f.controller.text), [
          'Secret plan?',
          'Yes',
          '',
        ]);
        expect(
          tester
              .widget<AppChoices<PollResults>>(
                find.byType(AppChoices<PollResults>),
              )
              .value,
          PollResults.hidden,
        );
        await press(app, LogicalKeyboardKey.escape);
        expect(find.text(texts.pollKept), findsOneWidget);
        await app.tap(find.text(texts.pollKeptGo));
        expect(fields(tester).first.controller.text, 'Secret plan?');

        // Discarding is a press, and it can be taken back.
        await app.press(texts.pollDiscard);
        expect(find.byType(PollDialog), findsNothing);
        await app.tap(find.text(texts.undo));
        expect(fields(tester)[1].controller.text, 'Yes');
        await app.press(texts.pollDiscard);
        await openForm(app);
        expect(fields(tester).first.controller.text, '');
        expect(find.text(texts.pollDiscard), findsNothing);
        // An empty one leaves nothing behind.
        await press(app, LogicalKeyboardKey.escape);
        expect(find.text(texts.pollKept), findsNothing);
        await app.tap(find.bySemanticsLabel(texts.attachButton));
        expect(entry(texts.actionNewPoll), findsOneWidget);
      },
    );

    testWidgets(
      'leaves the field alone and settles its answer',
      variant: _mac,
      (tester) async {
        final talk = [message('Shall we eat?')];
        final app = await open(tester, talk);
        final content = (app.phase as Unlocked).content;
        final drafts = content.read(draftsProvider)
          ..reply('a', talk.first.id, threadId: null)
          ..keep('a', 'half a sentence');
        await app.settle();
        await openForm(app);
        await type(app, 'Lunch?');
        await type(app, 'Yes');
        await type(app, 'No', enters: false);
        timeline.failure = AccountFailure.unexpected;
        await app.press(texts.pollStart);
        // Nothing is lost by a failure.
        expect(find.byType(PollDialog), findsOneWidget);
        expect(find.text(texts.failureUnexpected), findsOneWidget);
        await app.press(texts.pollStart);
        expect(acts().last, 'sendNew NewPoll > ${talk.first.id}');
        expect(drafts.of('a'), 'half a sentence');
        expect(drafts.targetOf('a'), isNull);
        expect(content.read(pollDraftsProvider).of('a'), isNull);
      },
    );

    testWidgets(
      'goes to the thread that is chosen, and never elsewhere',
      variant: _mac,
      (tester) async {
        const all = ChatRights(
          canSend: true,
          canStartPoll: true,
          canVote: true,
          canStartThread: true,
          sendsThreads: true,
        );
        final root = message('Trip');
        final app = await open(tester, [root], rights: all);
        final content = (app.phase as Unlocked).content;
        content.read(draftsProvider).setThread('a', root.id);
        await app.settle();
        await openForm(app);
        expect(inForm(find.textContaining('Trip')), findsOneWidget);
        await type(app, 'When?');
        await type(app, 'Friday');
        await type(app, 'Sunday', enters: false);
        // The chat takes nothing into threads any more.
        timeline.rights = const ChatRights(
          canSend: true,
          canStartPoll: true,
          canVote: true,
        );
        await app.settle();
        expect(find.text(texts.threadBlockedText), findsWidgets);
        expect(button(tester, texts.pollStart).onPressed, isNull);
        timeline.rights = all;
        await app.settle();
        await app.press(texts.pollStart);
        expect(acts(), ['sendNew NewPoll in ${root.id}']);
      },
    );

    testWidgets('is not offered where a poll cannot go', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        message('Hi'),
      ], rights: const ChatRights(canSend: true));
      await app.tap(find.bySemanticsLabel(texts.attachButton));
      expect(entry(texts.placeOther), findsOneWidget);
      expect(entry(texts.actionNewPoll), findsNothing);
      await press(app, LogicalKeyboardKey.escape);
      await openForm(app);
      expect(find.byType(PollDialog), findsNothing);
      // Without the right while it is open it says so.
      timeline.rights = FakeTimeline.everything;
      await app.settle();
      await openForm(app);
      timeline.rights = const ChatRights(canSend: true);
      await app.settle();
      expect(inForm(find.text(texts.pollNoStart)), findsOneWidget);
      timeline.rights = const ChatRights();
      await app.settle();
      expect(inForm(find.text(texts.readOnly)), findsOneWidget);
      expect(button(tester, texts.pollStart).onPressed, isNull);
    });
  });

  group('voting', () {
    Message poll(
      PollContent content, {
      String sender = ben,
      List<PollVote> votes = const [],
    }) => message('', sender: sender, content: content.counted(votes));

    testWidgets(
      'a press chooses, another one changes, and one takes back',
      variant: _mac,
      (tester) async {
        final semantics = tester.ensureSemantics();
        final talk = [
          poll(_lunch, votes: someVotes([1, 2])),
        ];
        final app = await open(tester, talk);
        final id = talk.first.id;
        expect(card(tester).onShow, isNotNull);
        await app.tap(find.text('Soup'));
        expect(find.text('2 · 50%'), findsNWidgets(2));
        expect(card(tester).onShow, isNull);
        await app.tap(find.text('Bread'));
        expect(find.text('3 · 75%'), findsOneWidget);
        expect(
          tester.getSemantics(find.bySemanticsLabel(RegExp('Bread.*answer 2'))),
          isSemantics(
            isSelected: true,
            isButton: true,
            isEnabled: true,
            hasTapAction: true,
          ),
        );
        await app.tap(find.text('Bread'));
        expect(card(tester).options.every((o) => !o.isOwn), isTrue);
        expect(acts(), ['vote $id a', 'vote $id b', 'vote $id ']);
        // The menu says it in words.
        await app.tap(find.text('Nothing'));
        await openMenu(app);
        await app.tap(entry(texts.pollTakeBack));
        expect(acts().last, 'vote $id ');
        semantics.dispose();
      },
    );

    testWidgets('two quick presses are no reaction', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        poll(_lunch, votes: [sampleVote(anna, 'b')]),
      ]);
      await tester.tap(find.text('Soup'), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.text('Soup'), kind: PointerDeviceKind.mouse);
      await app.settle();
      expect(acts(), hasLength(2));
      expect(timeline.calls.where((c) => c.startsWith('react')), isEmpty);
    });

    testWidgets('several can be chosen, but not too many', variant: _phone, (
      tester,
    ) async {
      final several = samplePoll('Which days?', [
        'Friday',
        'Saturday',
        'Sunday',
      ], most: 2);
      final app = await open(tester, [
        poll(several),
      ], size: const Size(360, 640));
      await app.tap(find.text('Friday'));
      await app.tap(find.text('Sunday'));
      expect(acts().last, endsWith(' ac'));
      await app.tap(find.text('Saturday'));
      expect(acts(), hasLength(2));
      expect(find.text(texts.pollChoicesFull(2)), findsOneWidget);
      await app.tap(find.text('Friday'));
      await app.tap(find.text('Saturday'));
      expect(acts().last, endsWith(' bc'));
    });

    testWidgets(
      'what waits says so, and what failed can be sent again',
      variant: _mac,
      (tester) async {
        final semantics = tester.ensureSemantics();
        final app = await open(tester, [
          poll(_lunch, votes: someVotes([1])),
        ]);
        timeline.answer = FakeAnswer.waits;
        await app.tap(find.text('Soup'));
        expect(card(tester).isWaiting, isTrue);
        expect(find.textContaining(texts.pollOwnSending), findsOneWidget);
        expect(
          find.bySemanticsLabel(RegExp(texts.pollSpokenOwnWaits)),
          findsOneWidget,
        );
        timeline.answer = FakeAnswer.refuses;
        await app.settle();
        expect(card(tester).options.first.isOwn, isFalse);
        expect(find.text(texts.changeFailedVote), findsOneWidget);
        timeline.answer = FakeAnswer.accepts;
        await app.tap(find.text(texts.retry));
        expect(card(tester).options.first.isOwn, isTrue);
        expect(card(tester).isWaiting, isFalse);
        expect(find.text(texts.changeFailedVote), findsNothing);

        timeline.answer = FakeAnswer.refuses;
        await app.tap(find.text('Bread'));
        await app.settle();
        await app.tap(find.text(texts.changeDrop));
        expect(find.text(texts.changeFailedVote), findsNothing);
        expect(card(tester).options.first.isOwn, isTrue);
        semantics.dispose();
      },
    );

    testWidgets('goes by keys alone', variant: _mac, (tester) async {
      final talk = [
        poll(_lunch, votes: [sampleVote(anna, 'b')]),
        message('Above'),
      ];
      final app = await open(tester, talk);
      await press(app, LogicalKeyboardKey.keyK, [_command, _alt]);
      int? at() {
        final i = card(tester).options.indexWhere((o) => o.isAt);
        return i < 0 ? null : i;
      }

      expect(at(), isNull);
      await press(app, LogicalKeyboardKey.arrowDown);
      expect(at(), 0);
      await press(app, LogicalKeyboardKey.space);
      expect(acts().last, endsWith(' a'));
      await press(app, LogicalKeyboardKey.arrowDown);
      await press(app, LogicalKeyboardKey.arrowDown);
      await press(app, LogicalKeyboardKey.arrowDown);
      expect(at(), 2);
      await press(app, LogicalKeyboardKey.enter);
      expect(acts().last, endsWith(' c'));
      for (var i = 0; i < 3; i++) {
        await press(app, LogicalKeyboardKey.arrowUp);
      }
      // Back at the message, where Enter opens the menu. It names the way.
      expect(at(), isNull);
      await press(app, LogicalKeyboardKey.enter);
      await app.tap(entry(texts.pollByKeys));
      expect(at(), 2);
      await press(app, LogicalKeyboardKey.arrowUp);
      await press(app, LogicalKeyboardKey.space);
      expect(acts().last, endsWith(' b'));
      // To another message and back begins anew.
      await press(app, LogicalKeyboardKey.keyK, [_command, _alt]);
      expect(at(), isNull);
    });

    testWidgets('keys bring an answer into view', variant: _mac, (
      tester,
    ) async {
      final long = samplePoll('Which one?', [
        for (var i = 0; i < 20; i++) 'Answer $i',
      ]);
      final app = await open(tester, [poll(long)], size: const Size(1000, 600));
      await press(app, LogicalKeyboardKey.keyK, [_command, _alt]);
      final composer = tester.getTopLeft(find.byType(AppComposer)).dy;
      for (var i = 0; i < 20; i++) {
        await press(app, LogicalKeyboardKey.arrowDown);
        final place = tester.getRect(find.text('Answer $i'));
        expect(place.top, greaterThan(70), reason: '$i');
        expect(place.bottom, lessThan(composer), reason: '$i');
      }
      for (var i = 18; i >= 0; i--) {
        await press(app, LogicalKeyboardKey.arrowUp);
        final place = tester.getRect(find.text('Answer $i'));
        expect(place.top, greaterThan(70), reason: '$i');
        expect(place.bottom, lessThan(composer), reason: '$i');
      }
    });

    testWidgets(
      'a screen reader chooses at the answer itself',
      variant: _phone,
      (tester) async {
        final semantics = tester.ensureSemantics();
        final app = await open(tester, [poll(_lunch)], size: phone);
        final node = tester.getSemantics(
          find.bySemanticsLabel(RegExp('Bread.*answer 2 of 3')),
        );
        tester.binding.performSemanticsAction(
          SemanticsActionEvent(
            type: SemanticsAction.tap,
            viewId: tester.view.viewId,
            nodeId: node.id,
          ),
        );
        await app.settle();
        expect(acts().single, endsWith(' b'));
        semantics.dispose();
      },
    );

    testWidgets('waits until a changed identity is confirmed', variant: _mac, (
      tester,
    ) async {
      final own = message('', sender: anna, content: _lunch.counted([]));
      final app = await open(tester, [own]);
      timeline.issues = const [
        RecipientIssue(ben, RecipientProblem.identityChanged, identity: 'k'),
      ];
      await app.settle();
      await tester.tap(find.text('Soup'));
      await app.settle();
      await openMenu(app);
      for (final gone in [texts.pollByKeys, texts.pollEnd, texts.pollChange]) {
        expect(entry(gone), findsNothing);
      }
      await press(app, LogicalKeyboardKey.escape);
      expect(acts(), isEmpty);
      timeline.issues = const [];
      await app.settle();
      await app.tap(find.text('Soup'));
      expect(acts(), ['vote ${own.id} a']);
    });

    testWidgets('without the right the card says so', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        poll(_lunch),
      ], rights: const ChatRights(canSend: true));
      expect(find.textContaining(texts.pollNoRight), findsOneWidget);
      await tester.tap(find.text('Soup'));
      await app.settle();
      expect(acts(), isEmpty);
      await openMenu(app);
      expect(entry(texts.pollByKeys), findsNothing);
      expect(entry(texts.pollEnd), findsNothing);
    });

    testWidgets(
      'nothing but the poll moves the messages above it',
      variant: _mac,
      (tester) async {
        // The status changes its words while the vote is on its way.
        final app = await open(tester, [
          message('Below'),
          poll(_lunch, votes: [sampleVote(anna, 'a')]),
          message('Above'),
        ]);
        final height = tester.getSize(find.byType(AppPoll)).height;
        timeline.answer = FakeAnswer.waits;
        await app.tap(find.text('Bread'));
        expect(tester.getSize(find.byType(AppPoll)).height, height);
        timeline.answer = FakeAnswer.accepts;
        await app.settle();
        expect(tester.getSize(find.byType(AppPoll)).height, height);
      },
    );
  });

  group('ending', () {
    testWidgets('asks once and says that it waits', variant: _mac, (
      tester,
    ) async {
      final own = message('', sender: anna, content: _lunch.counted([]));
      final app = await open(tester, [own]);
      await openMenu(app);
      await app.tap(entry(texts.pollEnd));
      expect(find.byType(EndPollDialog), findsOneWidget);
      expect(find.text(texts.pollEndText), findsOneWidget);
      await app.press(texts.cancel);
      expect(acts(), isEmpty);
      await openMenu(app);
      await app.tap(entry(texts.pollEnd));
      timeline.failure = AccountFailure.unexpected;
      await app.press(texts.pollEnd);
      expect(find.text(texts.failureUnexpected), findsOneWidget);
      timeline.answer = FakeAnswer.waits;
      await app.press(texts.pollEnd);
      expect(find.byType(EndPollDialog), findsNothing);
      expect(find.text(texts.pollEnding), findsOneWidget);
      expect(card(tester).options.first.onPressed, isNull);
      timeline.answer = FakeAnswer.accepts;
      await app.settle();
      expect(card(tester).status, startsWith(texts.contentPollEnded));
      await openMenu(app);
      for (final gone in [
        texts.pollEnd,
        texts.pollChange,
        texts.pollTakeBack,
        texts.pollByKeys,
      ]) {
        expect(entry(gone), findsNothing);
      }
    });

    testWidgets('says why it is not possible any more', variant: _mac, (
      tester,
    ) async {
      final own = message('', sender: anna, content: _lunch.counted([]));
      final app = await open(tester, [own]);
      await openMenu(app);
      await app.tap(entry(texts.pollEnd));
      expect(find.text(texts.pollEndNotNow), findsNothing);
      // On another device of the same person.
      await timeline.endPoll(own.id);
      await app.settle();
      expect(find.text(texts.pollEndNotNow), findsOneWidget);
      expect(button(tester, texts.pollEnd).onPressed, isNull);
    });

    testWidgets('of others is for who may delete', variant: _mac, (
      tester,
    ) async {
      final app = await open(
        tester,
        [message('', content: _lunch.counted([]))],
        rights: const ChatRights(
          canSend: true,
          canVote: true,
          canEndPoll: true,
          canStartPoll: true,
        ),
      );
      await openMenu(app);
      expect(entry(texts.pollEnd), findsNothing);
      expect(entry(texts.pollChange), findsNothing);
      await press(app, LogicalKeyboardKey.escape);
      timeline.rights = FakeTimeline.everything;
      await app.settle();
      await openMenu(app);
      expect(entry(texts.pollEnd), findsOneWidget);
      expect(entry(texts.pollChange), findsNothing);
    });
  });

  group('changing', () {
    for (final results in PollResults.values) {
      testWidgets(
        'asks for a reason only when pressed, ${results.name}',
        variant: _mac,
        (tester) async {
          final own = message(
            '',
            sender: anna,
            content: samplePoll('Lunch?', [
              'Soup',
              'Bread',
            ], results: results).counted(someVotes([1])),
          );
          final app = await open(tester, [own]);
          for (final (barrier, text) in [
            (PollBarrier.voted, texts.pollBarrierVoted),
            (PollBarrier.ended, texts.pollBarrierEnded),
            (PollBarrier.unknown, texts.pollBarrierUnknown),
          ]) {
            timeline.polls.barrier = barrier;
            await openMenu(app);
            await app.tap(entry(texts.pollChange));
            expect(find.byType(PollDialog), findsNothing);
            expect(find.text(text), findsOneWidget);
          }
        },
      );
    }

    testWidgets('fills the form and sends the other words', variant: _mac, (
      tester,
    ) async {
      final own = message(
        '',
        sender: anna,
        content: samplePoll('Lunch?', [
          'Soup',
          'Bread',
          'Nothing',
        ], most: 2).counted([]),
      );
      final app = await open(tester, [own]);
      await press(app, LogicalKeyboardKey.keyK, [_command, _alt]);
      // The key for changing the last message is about the chosen one.
      await press(app, LogicalKeyboardKey.keyB, [_command, _alt]);
      expect(fields(tester).map((f) => f.controller.text), [
        'Lunch?',
        'Soup',
        'Bread',
        'Nothing',
      ]);
      expect(find.text(texts.pollChooseUpTo(2)), findsOneWidget);
      expect(find.text(texts.pollDiscard), findsNothing);
      await tester.enterText(inForm(find.byType(EditableText)).at(1), 'Salad');
      await app.settle();
      // It waits as well, beside a new one.
      await press(app, LogicalKeyboardKey.escape);
      await app.tap(find.text(texts.pollKeptGo));
      expect(fields(tester)[1].controller.text, 'Salad');
      // Somebody votes meanwhile.
      timeline.polls.barrier = PollBarrier.voted;
      timeline.receive(message('Voted!'));
      await app.settle();
      expect(inForm(find.text(texts.pollBarrierVoted)), findsOneWidget);
      expect(button(tester, texts.editSave).onPressed, isNull);
      // Then nothing of the words that nobody can use any more stays.
      final drafts = (app.phase as Unlocked).content.read(pollDraftsProvider);
      final typed = drafts.of('a', changes: own.key)!;
      await press(app, LogicalKeyboardKey.escape);
      await openMenu(app);
      await app.tap(entry(texts.pollChange));
      expect(drafts.of('a', changes: own.key), isNull);
      drafts.keep('a', typed, changes: own.key);
      timeline.polls.barrier = null;
      await openMenu(app);
      await app.tap(entry(texts.pollChange));
      timeline.receive(message('No, sorry'));
      await app.settle();
      await app.press(texts.editSave);
      expect(find.byType(PollDialog), findsNothing);
      expect(
        timeline.polls.changed.single,
        NewPoll(
          question: 'Lunch?',
          options: ['Salad', 'Bread', 'Nothing'],
          most: 2,
        ),
      );
      expect(find.text('Salad'), findsOneWidget);
    });
  });

  group('the votes', () {
    testWidgets('stand with their names below each answer', variant: _mac, (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final app = await open(tester, [
        message(
          '',
          content: _lunch.counted([
            sampleVote(ben, 'a'),
            sampleVote(anna, 'a'),
            sampleVote('@ben:elsewhere.example', 'b'),
          ]),
        ),
      ]);
      expect(find.bySemanticsLabel('3 votes, Show votes'), findsOneWidget);
      card(tester).onVotes!();
      await app.settle();
      expect(find.byType(VotesDialog), findsOneWidget);
      final said = [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(VotesDialog),
            matching: find.byType(Text),
          ),
        ))
          ?text.data?.replaceAll(RegExp('[\u2068\u2069]'), ''),
      ];
      expect(
        said,
        containsAllInOrder([
          texts.pollVotesTitle,
          'Lunch?',
          'Soup · 2 · 67%',
          texts.you,
          'Ben',
          // Somebody else is called the same.
          ben,
          'Bread · 1 · 33%',
          'ben',
          '@ben:elsewhere.example',
          'Nothing · 0 · 0%',
          texts.pollNobody,
        ]),
      );
      semantics.dispose();
    });

    testWidgets('are not to be seen before the result is', variant: _mac, (
      tester,
    ) async {
      final app = await open(tester, [
        message('', content: _lunch.counted(someVotes([2]))),
      ]);
      expect(card(tester).onVotes, isNull);
      await openMenu(app);
      expect(entry(texts.pollShowVotes), findsNothing);
      await app.tap(entry(texts.pollShowResult));
      expect(card(tester).onVotes, isNotNull);
      await openMenu(app);
      await app.tap(entry(texts.pollShowVotes));
      expect(find.byType(VotesDialog), findsOneWidget);
      // The poll goes while somebody looks.
      timeline.messages = [message('Hi')];
      await app.settle();
      expect(find.text(texts.quoteMissing), findsOneWidget);
    });

    testWidgets('of thousands of people open at once', variant: _phone, (
      tester,
    ) async {
      await open(
        tester,
        [
          message(
            '',
            content: _lunch.counted([
              ...someVotes([3000, 1999]),
              sampleVote(anna, 'a'),
            ]),
          ),
        ],
        size: phone,
        textScale: 2,
      );
      card(tester).onVotes!();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AppPersonRow).evaluate().length, lessThan(60));
      expect(tester.takeException(), isNull);
    });
  });
}
