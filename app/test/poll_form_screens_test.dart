// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The form of a poll, voting, the votes with their names and the end, in the
// looks of screens_test.dart, which also says how to see the pictures.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/polls/end_poll_dialog.dart';
import 'package:app/src/polls/poll_dialog.dart';
import 'package:app/src/polls/votes_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'screens_test.dart' show looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_polls.dart';

final _small = (
  name: 'small-large',
  size: const Size(360, 640),
  scale: 2.0,
  brightness: Brightness.dark,
  locale: const Locale('de'),
);

void main() {
  setUpAll(loadPictureFont);

  for (final look in [...looks, _small]) {
    final texts = lookupAppLocalizations(look.locale);
    final isGerman = look.locale.languageCode == 'de';
    String say(String german, String english) => isGerman ? german : english;
    testWidgets(
      'fit in ${look.name}',
      variant: TargetPlatformVariant.only(
        look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
      ),
      (tester) async {
        final now = DateTime.now();
        final noon = DateTime(now.year, now.month, now.day, 12);
        final talk = [
          message(
            '',
            sender: anna,
            time: noon.add(const Duration(minutes: 8)),
            content: samplePoll(
              say('Was bringst du mit?', 'What do you bring?'),
              [
                say('Salat', 'Salad'),
                say('Brot und Aufstrich', 'Bread and spreads'),
                say('Nachtisch', 'Dessert'),
              ],
              most: 3,
            ).counted([sampleVote(ben, 'ab'), sampleVote(mira, 'b')]),
          ),
          message(
            '',
            time: noon,
            content: samplePoll(
              say('Wann fahren wir los?', 'When do we leave?'),
              [
                say('Freitag, 15 Uhr', 'Friday, 3 pm'),
                say(
                  'Samstag früh, nach dem Frühstück',
                  'Saturday, after breakfast',
                ),
              ],
            ).counted(const []),
          ),
        ];
        final app = await AppTester.create(tester);
        await app.createVault();
        final timeline = FakeTimeline(talk);
        app.account = FakeAccount(
          chats: [chat('a', name: 'Ben Brandt', last: talk.first)],
        )..timelines['a'] = timeline;
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        await app.tap(find.text('Ben Brandt'));
        await app.settle();
        // Clear of what floats at the edges, however large the letters are.
        Future<void> toMiddle(String text) async {
          for (var i = 0; i < 20 && find.text(text).evaluate().isEmpty; i++) {
            await tester.drag(
              find.byType(AppTimelineView),
              const Offset(0, -100),
            );
            await app.settle();
          }
          await Scrollable.ensureVisible(
            tester.element(find.text(text)),
            alignment: 0.5,
          );
          await app.settle();
        }

        Future<void> tapInTalk(String text) async {
          await toMiddle(text);
          await tester.tap(find.text(text));
          await app.settle();
        }

        Future<void> openMenu() async {
          final question = say('Was bringst du mit?', 'What do you bring?');
          await toMiddle(question);
          await (look.size == desktop
              ? tester.tap(find.text(question), buttons: kSecondaryButton)
              : tester.longPress(find.text(question)));
          await app.settle();
        }

        var number = 0;
        Future<void> picture(String name) => app.picture(
          'pollform-${'${++number}'.padLeft(2, '0')}-$name-${look.name}',
          isCut: true,
        );
        await picture('open');
        final first = find.byType(AppPoll).last;
        timeline.answer = FakeAnswer.waits;
        await tapInTalk(say('Brot und Aufstrich', 'Bread and spreads'));
        await picture('waits');
        timeline.answer = FakeAnswer.refuses;
        await app.settle();
        await tester.drag(find.byType(AppTimelineView), const Offset(0, -900));
        await app.settle();
        await picture('failed');
        timeline.answer = FakeAnswer.accepts;
        await tapInTalk(texts.retry);
        await tapInTalk(say('Nachtisch', 'Dessert'));
        await tester.drag(find.byType(AppTimelineView), const Offset(0, -900));
        await app.settle();
        await picture('voted');

        await openMenu();
        await picture('menu');
        await app.tap(
          find.descendant(
            of: find.byType(AppMenuEntries),
            matching: find.text(texts.pollShowVotes),
          ),
        );
        expect(find.byType(VotesDialog), findsOneWidget);
        await picture('names');
        Navigator.pop(tester.element(find.byType(VotesDialog)));
        await app.settle();
        await openMenu();
        await app.tap(
          find.descendant(
            of: find.byType(AppMenuEntries),
            matching: find.text(texts.pollEnd),
          ),
        );
        expect(find.byType(EndPollDialog), findsOneWidget);
        await picture('end');
        await app.press(texts.cancel);

        await app.tap(find.bySemanticsLabel(texts.attachButton));
        await picture('clip');
        await app.tap(find.text(texts.actionNewPoll).last);
        await picture('empty');
        Finder field(int i) => find
            .descendant(
              of: find.byType(PollDialog),
              matching: find.byType(EditableText),
            )
            .at(i);
        await tester.enterText(
          field(0),
          say('Welchen Film sehen wir?', 'Which film do we watch?'),
        );
        await tester.enterText(field(1), say('Den alten', 'The old one'));
        await app.settle();
        await app.press(texts.pollStart);
        await picture('missing');
        await tester.enterText(field(2), say('Den alten', 'The old one'));
        await app.press(texts.pollStart);
        await app.tap(find.text(texts.pollAddAnswer));
        await picture('twice');
        await tester.enterText(field(2), say('Den neuen', 'The new one'));
        await app.settle();
        await tester.drag(
          find
              .descendant(
                of: find.byType(PollDialog),
                matching: find.byType(SingleChildScrollView),
              )
              .first,
          const Offset(0, -900),
        );
        await app.settle();
        await app.tap(find.text(texts.pollShownAtEnd));
        await picture('choices');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        await picture('kept');
        expect(first, findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'stands from right to left with less motion',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await AppTester.create(tester);
      await app.start(size: const Size(360, 640));
      final database = await tester.runAsync(
        () => databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
      );
      final store = await tester.runAsync(() => LocalStore.open(database!));
      final account = FakeAccount(chats: [chat('a', name: 'Ben')])
        ..timelines['a'] = FakeTimeline([message('Hi')]);
      // An open vault of its own, as the app keeps one.
      final opened = ProviderContainer(
        overrides: [
          accountProvider.overrideWithValue(account),
          localStoreProvider.overrideWithValue(store!),
          lanesProvider.overrideWithBuild((_, _) => LanesView.none),
        ],
      );
      addTearDown(opened.dispose);
      await app.showMirrored(
        UncontrolledProviderScope(
          container: opened,
          child: const PollDialog(chatId: 'a', to: 'Ben'),
        ),
      );
      await tester.enterText(find.byType(EditableText).at(0), 'ماذا نطبخ؟');
      await tester.enterText(find.byType(EditableText).at(1), 'حساء');
      await app.settle();
      await app.picture('pollform-mirrored', isCut: true);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(database!.close);
    },
  );

  testWidgets(
    'stand from right to left in a conversation',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final own = message(
        '',
        sender: anna,
        content:
            samplePoll('ماذا نطبخ؟', [
              'حساء',
              'خبز مع الزبدة والجبن',
              'Pasta',
            ], most: 2).counted([
              sampleVote(anna, 'b'),
              ...someVotes([2, 1]),
            ]),
      );
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account = FakeAccount(
        chats: [chat('a', name: 'Ben', last: own)],
      )..timelines['a'] = FakeTimeline([own]);
      await app.start(size: const Size(360, 640));
      await app.unlock();
      await app.tap(find.text('Ben'));
      final content = (app.phase as Unlocked).content;
      for (final (name, child) in [
        ('talk', const ConversationView(chatId: 'a')),
        ('names', VotesDialog(chatId: 'a', messageKey: own.key)),
        ('end', EndPollDialog(chatId: 'a', messageKey: own.key)),
        ('change', PollDialog(chatId: 'a', to: 'Ben', changes: own.key)),
      ]) {
        await app.showMirrored(
          UncontrolledProviderScope(
            container: content,
            child: ActionScope(
              registry: ActionRegistry(),
              keymap: Keymap.defaults,
              child: child,
            ),
          ),
        );
        await app.settle();
        expect(find.textContaining('ماذا نطبخ؟'), findsWidgets, reason: name);
        await app.picture('pollform-mirrored-$name', isCut: true);
        expect(tester.takeException(), isNull, reason: name);
      }
    },
  );
}
