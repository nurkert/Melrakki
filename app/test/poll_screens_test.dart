// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Polls in the conversation, in the looks of screens_test.dart, which also says
// how to see the pictures.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_polls.dart';

FakeAccount _account({required bool isGerman}) {
  String say(String german, String english) => isGerman ? german : english;
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int minutes) => noon.add(Duration(minutes: minutes));
  final trip = samplePoll(say('Wann fahren wir los?', 'When do we leave?'), [
    say('Freitag, 15 Uhr', 'Friday, 3 pm'),
    say('Samstag früh, nach dem Frühstück', 'Saturday, after breakfast'),
    say('Samstag Mittag', 'Saturday at noon'),
  ]);
  final ended = message(
    '',
    sender: anna,
    time: at(20),
    content:
        samplePoll(
          say('Was kochen wir am Freitag?', 'What do we cook on Friday?'),
          [
            say('Suppe', 'Soup'),
            say('Nudelauflauf', 'Pasta bake'),
            say('Salat und Brot', 'Salad and bread'),
          ],
          most: 3,
        ).counted([
          ...someVotes([2, 3, 1]),
          sampleVote(anna, 'bc'),
          sampleVote(ben, 'ab'),
        ], isEnded: true),
  );
  final clear = [
    message(
      '',
      time: at(22),
      content: PollEndedContent(
        pollId: ended.id,
        question: say(
          'Was kochen wir am Freitag?',
          'What do we cook on Friday?',
        ),
        isConfirmed: true,
      ),
    ),
    ended,
    message(
      '',
      time: at(2),
      content: trip.counted([
        ...someVotes([3, 2]),
        sampleVote(anna, 'b'),
      ]),
    ),
    message(say('Kurz abstimmen, bitte', 'A quick vote, please'), time: at(0)),
  ];
  final odd = [
    message(
      '',
      time: at(12),
      content:
          samplePoll(say('Wer wird überrascht?', 'Who gets the surprise?'), [
            'Lena',
            'Omar',
          ], results: PollResults.hidden).counted([
            ...someVotes([3, 1]),
            sampleVote(anna, 'a'),
          ]),
    ),
    message(
      '',
      sender: anna,
      time: at(8),
      content: trip.counted(someVotes([3, 2])),
    ),
    message(
      '',
      time: at(4),
      content: trip.counted(
        [
          ...someVotes([3, 2]),
          sampleVote('@x:example.org', '', isReadable: false),
          sampleVote('@y:example.org', 'a', protection: Protection.unconfirmed),
          sampleVote('@z:example.org', 'a', protection: Protection.none),
          sampleVote('@w:example.org', 'a', minute: 40),
          sampleVote('@v:example.org', 'a', minute: 40),
          sampleVote(anna, 'c', minute: 40),
        ],
        isEnded: true,
        wasChangedLate: true,
        leavesOutIgnored: true,
        state: PollVotesState.missing,
      ),
    ),
  ];
  return FakeAccount(
    chats: [
      chat('a', name: 'Ben Brandt', last: clear.first),
      chat('b', name: 'Mira', last: odd.first),
    ],
    messages: {'a': clear, 'b': odd},
  );
}

void main() {
  setUpAll(loadPictureFont);

  for (final look in looks) {
    final texts = lookupAppLocalizations(look.locale);
    testWidgets(
      'fit in ${look.name}',
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
      (tester) async {
        final app = await AppTester.create(tester);
        await app.createVault();
        app.account = _account(isGerman: look.locale.languageCode == 'de');
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        await app.tap(find.text('Ben Brandt'));
        await app.settle();
        await app.picture('polls-1-chat-${look.name}');
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 420));
        await app.settle();
        await app.picture('polls-2-chat-${look.name}', isCut: true);
        if (look.size != desktop) {
          await app.tap(find.bySemanticsLabel(texts.back));
        }
        await app.tap(find.text('Mira').first);
        await app.settle();
        await app.picture('polls-3-odd-${look.name}');
        // With large text it lies further up.
        final button = find.text(texts.pollShowResult).hitTestable();
        for (var i = 0; i < 10 && button.evaluate().isEmpty; i++) {
          await tester.drag(find.byType(AppTimelineView), const Offset(0, 150));
          await app.settle();
        }
        await app.tap(button.last);
        await app.settle();
        await app.picture('polls-4-shown-${look.name}', isCut: true);
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 500));
        await app.settle();
        await app.picture('polls-5-notes-${look.name}', isCut: true);
        for (final poll in tester.widgetList<AppPoll>(find.byType(AppPoll))) {
          if (poll.onMore == null) continue;
          poll.onMore!();
          break;
        }
        await app.settle();
        expect(find.text(texts.pollAboutResult), findsOneWidget);
        await app.picture('polls-6-details-${look.name}', isCut: true);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'stand from right to left',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.start(size: const Size(360, 640), textScale: 2);
      await app.showMirrored(
        Builder(
          builder: (context) => ColoredBox(
            color: AppTheme.of(context).colors.bubbleTheirs,
            child: Center(
              child: SizedBox(
                width: 260,
                child: AppPoll(
                  question: 'ماذا نطبخ يوم الجمعة؟',
                  rule: 'إجابة واحدة',
                  status: '7',
                  options: [
                    for (final (text, count, isOwn) in [
                      ('حساء', 5, true),
                      ('خبز', 2, false),
                    ])
                      AppPollOption(
                        text: text,
                        label: text,
                        isOwn: isOwn,
                        share: (
                          text: '$count',
                          part: count / 7,
                          isWinner: isOwn,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await app.picture('polls-6-mirrored', isCut: true);
      expect(tester.takeException(), isNull);
      // The bar begins where the text does, on the right.
      final track = tester.getRect(
        find.byType(AnimatedFractionallySizedBox).first,
      );
      final bar = tester.getRect(
        find
            .descendant(
              of: find.byType(AnimatedFractionallySizedBox).first,
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(bar.right, track.right);
      expect(bar.left, greaterThan(track.left));
      expect(
        tester.getCenter(find.text('5')).dx,
        lessThan(tester.getCenter(find.text('حساء')).dx),
      );
    },
  );
}
