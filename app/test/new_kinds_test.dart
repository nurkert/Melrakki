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
      // High enough for all of it, as the list builds only what shows.
      await app.start(size: Size(desktop.width, 1500));
      await app.unlock();
      expect(find.bySemanticsLabel(RegExp('Jonas.*Place')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Mira.*Poll: .*Lunch')), findsOne);
      expect(find.bySemanticsLabel(_numbers), findsNothing);
      await app.tap(find.text('Ben Brandt'));
      await app.settle();
      final bubbles = tester.widgetList<AppBubble>(find.byType(AppBubble));
      final place = bubbles.singleWhere(
        (b) => b.semanticLabel.contains('old pier'),
      );
      expect(
        place.semanticLabel,
        contains(
          'Place: \u206612.34560, -98.76540\u2069 · '
          '\u2068The old pier\u2069',
        ),
      );
      expect(place.isQuiet, isFalse);
      expect(place.media, isNotNull);
      final answer = bubbles.singleWhere((b) => b.quote != null);
      expect(answer.quote!.text, 'Place');
      // Two places: this one and the one without encryption.
      expect(
        find.bySemanticsLabel(RegExp('Place:.*12.34560')),
        findsAtLeast(2),
      );
      for (final (words, isQuiet) in [
        ('Poll: ', false),
        ('Poll ended: ', true),
        ('not confirmed', true),
        ('Live location', true),
      ]) {
        // A poll stands above the text of its bubble.
        final found = bubbles.where(
          (b) => (words == 'Poll: ' ? b.semanticLabel : b.text).contains(words),
        );
        expect(found, isNotEmpty, reason: words);
        expect(found.map((b) => b.isQuiet), everyElement(isQuiet));
      }
      // A sticker has no bubble that could hold its words.
      final sticker = bubbles.singleWhere(
        (b) => b.semanticLabel.contains('Sticker: '),
      );
      expect((sticker.text, sticker.media!.isBare), ('', true));
      // A poll, a place and the rest say what is wrong with them.
      for (final (words, doubt) in [
        ('ماذا نطبخ', 'Sender not confirmed'),
        ('المرسى القديم', 'Was not encrypted'),
      ]) {
        expect(find.bySemanticsLabel(RegExp('$words.*$doubt')), findsOne);
      }
      semantics.dispose();
    },
  );

  for (final (name, content) in [
    ('a poll', _poll('Lunch?')),
    ('the end of a poll', const PollEndedContent(pollId: 'p')),
    ('a sticker', _sticker('Fox')),
    ('a place', _place),
    ('a live place', const LivePlaceContent()),
  ]) {
    testWidgets(
      '$name says that nobody vouches for it',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
        final app = await AppTester.create(tester);
        await app.createVault();
        app.account = FakeAccount(
          chats: [chat('a', name: 'Ben Brandt', last: message('last'))],
        );
        final timeline = app.account.timelines['a'] = FakeTimeline(const []);
        await app.start();
        await app.unlock();
        await app.tap(find.text('Ben Brandt'));
        for (final (protection, words) in [
          (Protection.none, 'Was not encrypted'),
          (Protection.unconfirmed, 'Sender not confirmed'),
          (Protection.confirmed, null),
        ]) {
          timeline.messages = [
            message('', content: content, protection: protection),
          ];
          await app.settle();
          for (final doubt in ['Was not encrypted', 'Sender not confirmed']) {
            expect(
              find.textContaining(doubt),
              doubt == words ? findsOneWidget : findsNothing,
              reason: '$protection',
            );
          }
        }
      },
    );
  }

  final noon = DateTime(2026, 1, 1, 12);
  Message at(int minute, String text, [MessageContent? content]) => message(
    text,
    content: content,
    time: noon.add(Duration(minutes: minute)),
  );
  for (final (name, content) in [
    ('a text', null),
    ('the end of a poll', const PollEndedContent(pollId: 'p')),
    ('a live place', const LivePlaceContent()),
  ]) {
    final read = at(2, 'read', content);
    for (final (how, talk, unread, readUpTo) in [
      // Synapse does not count a poll that is not encrypted.
      (
        'after $name, up to which it was read',
        [at(4, 'soup'), at(3, '', _poll('Lunch?')), read, at(0, 'before')],
        1,
        read.id,
      ),
      if (content != null)
        (
          'by their number, without $name',
          [at(4, 'soup'), read, at(1, '', _poll('Lunch?')), at(0, 'before')],
          2,
          null,
        ),
    ]) {
      testWidgets(
        'new messages begin $how',
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
        (tester) async {
          final app = await AppTester.create(tester);
          await app.createVault();
          app.account = FakeAccount(
            chats: [
              chat('a', name: 'Ben Brandt', last: talk.first, unread: unread),
            ],
          )..timelines['a'] = (FakeTimeline(talk)..readUpTo = readUpTo);
          await app.start();
          await app.unlock();
          await app.tap(find.text('Ben Brandt'));
          final bubbles = tester
              .widgetList<AppBubble>(find.byType(AppBubble))
              .where((b) => b.semanticLabel.contains('Lunch?'));
          expect(bubbles, hasLength(1));
          double top(Finder finder) => tester.getTopLeft(finder).dy;
          final line = top(find.byType(AppNewLabel));
          expect(line, lessThan(top(find.byWidget(bubbles.single))));
          // Directly above it.
          final others = [
            for (final bubble in tester.widgetList<AppBubble>(
              find.byType(AppBubble),
            ))
              top(find.byWidget(bubble)),
          ]..sort();
          final below = others.where((y) => y > line);
          expect(below.length, talk.length - (readUpTo == null ? 1 : 2));
        },
      );
    }
  }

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
      expect(words.text, texts.placeOther);
    });

    test('only an own place is called a location in $locale', () {
      const own = PlaceContent(point: _point, isOwnPlace: true);
      expect(texts.content(own), texts.contentPlace);
      expect(texts.content(_place), texts.placeOther);
      expect(texts.contentPlace, isNot(texts.placeOther));
      for (final (place, word) in [
        (own, texts.contentPlace),
        (_place, texts.placeOther),
      ]) {
        expect(texts.contentInFull(place), startsWith('$word: \u2066'));
        expect(texts.hit(place, 'pier').$1, startsWith('$word: '));
      }
      // What is sent here is never said to be where somebody is.
      final sending = [
        texts.actionShareLocation,
        texts.placeOther,
        texts.placeUnencrypted,
        texts.placeArea,
        texts.placeExact,
      ].join(' ');
      expect(sending, isNot(matches(RegExp('Standort|[Ll]ocation'))));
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
