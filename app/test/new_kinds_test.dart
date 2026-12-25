// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Polls, stickers and places by name, in the looks of screens_test.dart, which
// also says how to see the pictures. All places are invented.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/shared/chat_texts.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _point = GeoPoint(12.3456, -98.7654);
final _numbers = RegExp('12[.,]3|98[.,]7');

PollContent _poll(String question) => PollContent(
  question: question,
  options: const [PollOption('a', 'Soup'), PollOption('b', 'Bread')],
);
StickerContent _sticker(String name) => StickerContent(
  name: name,
  picture: AttachmentContent(kind: AttachmentKind.picture, name: name),
);
const _place = PlaceContent(point: _point, description: 'The old pier');

FakeAccount _account() {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int minutes) => noon.add(Duration(minutes: minutes));
  final poll = message(
    '',
    time: at(1),
    content: _poll('What do we cook on Friday, and who does the shopping?'),
  );
  final place = message('', time: at(8), content: _place);
  final talk = [
    message(
      'I will be there',
      sender: anna,
      time: at(9),
      replyTo: MessageReference(place.id, ReferenceState.found, place),
    ),
    place,
    message('', time: at(7), content: const LivePlaceContent()),
    message(
      '',
      time: at(6),
      content: const PollEndedContent(pollId: 'other'),
    ),
    message(
      '',
      time: at(5),
      content: PollEndedContent(
        pollId: poll.id,
        question: 'What do we cook on Friday, and who does the shopping?',
        isConfirmed: true,
      ),
    ),
    message(
      '',
      time: at(4),
      content: _poll('ماذا نطبخ يوم الجمعة؟'),
      protection: Protection.unconfirmed,
    ),
    message(
      '',
      time: at(3),
      content: const PlaceContent(point: _point, description: 'المرسى القديم'),
      protection: Protection.none,
    ),
    message('', sender: anna, time: at(2), content: _sticker('A waving fox')),
    poll,
    message('Hi', time: at(0)),
  ];
  return FakeAccount(
    chats: [
      chat('a', name: 'Ben Brandt', last: talk.first),
      for (final (id, name, content) in [
        ('b', 'Mira', _poll('Lunch?')),
        ('c', 'Lena', _sticker('A waving fox')),
        ('d', 'Jonas', _place),
        ('e', 'Omar', _poll('ماذا نطبخ يوم الجمعة؟')),
      ])
        chat(
          id,
          name: name,
          people: [name],
          last: message('', time: at(0), content: content),
        ),
    ],
  )..timelines['a'] = (FakeTimeline(talk)..pins = [poll.id, place.id]);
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
        final account = app.account = _account();
        account.search.hits = [
          hit(
            'Lunch in the old mill? Soup Bread',
            chatId: 'b',
            content: _poll('Lunch?'),
          ),
          hit('An old fox', chatId: 'b', content: _sticker('An old fox')),
          hit('The old pier', chatId: 'b', content: _place),
        ];
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        await app.picture('kinds-1-list-${look.name}');
        expect(find.textContaining(_numbers), findsNothing);
        await app.tap(find.text('Ben Brandt'));
        await app.settle();
        await app.picture('kinds-2-chat-${look.name}');
        await app.tap(find.byType(AppCountButton));
        await app.picture('kinds-3-pins-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        if (look.size != desktop) {
          await app.tap(find.bySemanticsLabel(texts.back).hitTestable().last);
          await app.settle();
        }
        await tester.enterText(
          find.descendant(
            of: find.byType(AppSearchField),
            matching: find.byType(EditableText),
          ),
          'old',
        );
        await app.settle();
        await app.picture('kinds-4-search-${look.name}');
        final hits = tester
            .widgetList<AppSearchHit>(find.byType(AppSearchHit))
            .toList();
        expect(hits, hasLength(3));
        for (final hit in hits) {
          expect(hit.found, isNotEmpty);
          for (final mark in hit.found) {
            expect(mark.textInside(hit.text), 'old');
          }
          expect(hit.text, isNot(contains(_numbers)));
        }
      },
    );
  }

  testWidgets(
    'the conversation has the coordinates, nothing else has them',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final semantics = tester.ensureSemantics();
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account = _account();
      await app.start();
      await app.unlock();
      expect(find.bySemanticsLabel(RegExp('Jonas.*Location')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Mira.*Poll: .*Lunch')), findsOne);
      expect(find.bySemanticsLabel(_numbers), findsNothing);
      await app.tap(find.text('Ben Brandt'));
      await app.settle();
      final bubbles = tester.widgetList<AppBubble>(find.byType(AppBubble));
      final place = bubbles.singleWhere((b) => b.text.contains('old pier'));
      expect(
        place.text,
        'Location: \u206612.34560, -98.76540\u2069 · '
        '\u2068The old pier\u2069',
      );
      expect(place.isQuiet, isFalse);
      final answer = bubbles.singleWhere((b) => b.quote != null);
      expect(answer.quote!.text, 'Location');
      // Two places: this one and the one without encryption.
      expect(
        find.bySemanticsLabel(RegExp('Location:.*12.34560')),
        findsAtLeast(2),
      );
      for (final (words, isQuiet) in [
        ('Poll: ', false),
        ('Sticker: ', false),
        ('Poll ended: ', true),
        ('not confirmed', true),
        ('Live location', true),
      ]) {
        final found = bubbles.where((b) => b.text.contains(words));
        expect(found, isNotEmpty, reason: words);
        expect(found.map((b) => b.isQuiet), everyElement(isQuiet));
      }
      semantics.dispose();
    },
  );

  for (final locale in AppLocalizations.supportedLocales) {
    final texts = lookupAppLocalizations(locale);
    test('each has one line of its own in $locale', () {
      final contents = [
        _poll('Lunch?'),
        const PollEndedContent(pollId: 'p'),
        const PollEndedContent(pollId: 'p', isConfirmed: true),
        const PollEndedContent(
          pollId: 'p',
          question: 'Lunch?',
          isConfirmed: true,
        ),
        _sticker(''),
        _sticker('Fox'),
        _place,
        const LivePlaceContent(),
        const UnsupportedContent(),
      ];
      final lines = {for (final content in contents) texts.content(content)};
      expect(lines, hasLength(contents.length));
      for (final line in lines) {
        expect(line, isNot(anyOf(contains('\n'), contains(_numbers))));
        expect(line.trim(), isNotEmpty);
      }
      // What only claims an end says nothing of its question.
      expect(
        texts.content(const PollEndedContent(pollId: 'p', question: 'Lunch?')),
        isNot(contains('Lunch')),
      );
    });

    test('a notice has no coordinates in $locale', () {
      final words = texts.notice(
        ChatNotice(
          'a',
          1,
          chat: chat('a', name: 'Ben', contactId: ben),
          message: message('', content: _place),
        ),
        const <String, String>{},
      );
      expect(words.text, texts.contentPlace);
    });
  }

  test('a hit is marked where it is, also with a space at its end', () {
    final texts = lookupAppLocalizations(const Locale('en'));
    for (final content in [_poll('x'), _sticker('x'), _place, null]) {
      final (line, start) = texts.hit(content, 'an old one ');
      expect(line.substring(start), startsWith('an old one '));
    }
  });
}
