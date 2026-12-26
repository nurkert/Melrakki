// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Previews of links, in the looks of screens_test.dart, which also says how to
// see the pictures.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/messages/link_previews.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_links.dart';
import 'support/sample_pictures.dart';

const _more = <Look>[
  (
    name: 'phone-double',
    locale: Locale('de'),
    size: phone,
    scale: 2,
    brightness: Brightness.dark,
  ),
];

void main() {
  setUpAll(loadPictureFont);

  for (final look in [...looks, ..._more]) {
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
        DateTime at(int minutes) => noon.add(Duration(minutes: minutes));
        final wide = (await tester.runAsync(
          () => sample(Scene.lake, 1200, 630),
        ))!;
        final square = (await tester.runAsync(
          () => sample(Scene.forest, 400, 400),
        ))!;
        final plain = [
          linked(
            say('Hier steht der Plan: ', 'The plan is here: '),
            'https://example.org/garten/plan',
            title: say('Beetplan für den Frühling', 'Beds for the spring'),
            sender: anna,
            time: at(12),
          ),
          linked(
            '',
            'https://wiki.example.net/hochbeet',
            title: say(
              'Ein Hochbeet bauen, das viele Jahre hält und nicht schimmelt',
              'How to build a raised bed that lasts for many years',
            ),
            description: say(
              'Welches Holz sich eignet, wie tief es sein muss und was '
                  'zuunterst hineingehört.',
              'Which wood to take, how deep it has to be and what belongs at '
                  'the bottom.',
            ),
            picture: linkPicture(width: 400, height: 400),
            time: at(6),
          ),
          linked(
            say(
              'Schau mal, da könnten wir im Mai hin: ',
              'Look, we could go there in May: ',
            ),
            'https://example.org/see',
            title: say('Rundweg um den See', 'A walk around the lake'),
            description: say(
              'Elf Kilometer, fast ohne Steigung.',
              'Eleven kilometres, almost flat.',
            ),
            picture: linkPicture(width: 1200, height: 630),
            time: at(0),
          ),
        ];
        final question = message(
          say('Welche Seite war das?', 'Which page was it?'),
          sender: anna,
          time: at(-3),
        );
        final odd = [
          linked(
            '',
            'https://login.bank.example.with-a-very-long-name-that-goes-on'
                '.and-on.evil.example:8443/x',
            title:
                'Z\u0351\u0351\u0351\u0351\u0351\u0351\u0351a\u0352\u0352'
                '\u0352\u0352\u0352l\u0353\u0353\u0353\u0353go',
            description: 'x' * 280,
            sender: anna,
            time: at(9),
          ),
          linked(
            '',
            'https://example.org/he',
            title: '\u05D2\u05DF \u05D1\u05D0\u05D1\u05D9\u05D1',
            description: '\u05DB\u05DC \u05D4\u05E9\u05E0\u05D4',
            // Nothing comes for it.
            picture: linkPicture(width: 1200, height: 630),
            time: at(5),
          ),
          linked(
            say('Diese: ', 'This one: '),
            'https://example.org/',
            title: 'Ok',
            picture: linkPicture(),
            sender: anna,
            time: at(0),
            replyTo: MessageReference(
              question.id,
              ReferenceState.found,
              question,
            ),
          ),
          question,
        ];
        final app = await AppTester.create(tester);
        await app.createVault();
        final account = app.account = FakeAccount(
          chats: [
            chat(
              'a',
              name: 'Ben Brandt',
              last: plain.first,
              isEncrypted: false,
            ),
            chat('b', name: 'Mira', last: odd.first, isEncrypted: false),
          ],
          messages: {'a': plain, 'b': odd},
        );
        final files = account.timelines['a']!.attachments;
        files
          ..addLinkPicture(previewOf(plain[1]), pictureFile(square.full))
          ..addLinkPicture(previewOf(plain[2]), pictureFile(wide.full));
        account.timelines['b']!.attachments.addLinkPicture(
          previewOf(odd[2]),
          pictureFile(square.full),
        );
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        Future<void> load() async {
          for (var i = 0; i < 3; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)),
            );
            await app.settle();
          }
        }

        await app.tap(find.text('Ben Brandt'));
        await load();
        await app.picture('links-1-chat-${look.name}');
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 420));
        await load();
        await app.picture('links-2-chat-${look.name}', isCut: true);
        if (look.size != desktop) {
          await app.tap(find.bySemanticsLabel(texts.back));
        }
        await app.tap(find.text('Mira').first);
        await load();
        await app.picture('links-3-odd-${look.name}');
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 420));
        await load();
        await app.picture('links-4-odd-${look.name}', isCut: true);
        final context = tester.element(find.byType(AppTimelineView).first);
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const LinkPreviewsDialog(),
        ).ignore();
        await app.settle();
        await app.picture('links-5-switches-${look.name}');
      },
    );
  }

  testWidgets(
    'stand from right to left with the site in order',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.start(size: const Size(360, 640), textScale: 1.3);
      var presses = 0;
      await app.showMirrored(
        Builder(
          builder: (context) => ColoredBox(
            color: AppTheme.of(context).colors.window,
            child: Center(
              child: SizedBox(
                width: 300,
                child: AppLinkCard(
                  site: 'example.org:8443',
                  title: '\u062D\u062F\u064A\u0642\u0629',
                  description:
                      '\u0637\u0648\u0627\u0644 '
                      '\u0627\u0644\u0639\u0627\u0645',
                  picture: const AppPicture(key: ValueKey('picture')),
                  onPressed: () => presses++,
                ),
              ),
            ),
          ),
        ),
      );
      await app.picture('links-6-mirrored');
      final card = tester.getRect(find.byType(AppLinkCard));
      final title = tester.getRect(find.text('\u062D\u062F\u064A\u0642\u0629'));
      final picture = tester.getRect(find.byKey(const ValueKey('picture')));
      expect(card.right - title.right, lessThan(12));
      expect(picture.left - card.left, lessThan(12));
      await app.tap(find.byType(AppLinkCard));
      expect(presses, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
