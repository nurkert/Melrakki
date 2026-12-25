// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Places in the conversation, the way to a map, and the dialog that sends one,
// in the looks of screens_test.dart, which also says how to see the pictures.
// The coordinates are those of public landmarks.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/link_dialog.dart';
import 'package:app/src/place/place_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _gate = GeoPoint(52.51628, 13.3777);

FakeAccount _account({required bool isGerman}) {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int minutes) => noon.add(Duration(minutes: minutes));
  final talk = [
    message(
      '',
      time: at(6),
      content: const PlaceContent(
        point: GeoPoint(-33.85678, 151.2153, accuracy: 12),
        description: 'دار الأوبرا في سيدني',
      ),
    ),
    message(
      '',
      sender: anna,
      time: at(5),
      content: PlaceContent(point: _gate.area),
    ),
    message(
      '',
      time: at(4),
      content: PlaceContent(
        point: const GeoPoint(40.68925, -74.0445, accuracy: 35),
        isOwnPlace: true,
        time: at(-60),
      ),
    ),
    message(
      '',
      sender: anna,
      time: at(3),
      content: PlaceContent(
        point: _gate,
        description: isGerman
            ? 'Treffpunkt am Tor, auf der Seite zum Park'
            : 'Meeting point at the gate, on the side of the park',
      ),
    ),
    message(
      isGerman ? 'Wo treffen wir uns morgen?' : 'Where do we meet tomorrow?',
      time: at(0),
    ),
  ];
  return FakeAccount(
    chats: [
      chat('a', name: 'Ben Brandt', last: talk.first, isEncrypted: false),
    ],
  )..timelines['a'] = FakeTimeline(talk);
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
        final isGerman = look.locale.languageCode == 'de';
        final app = await AppTester.create(tester);
        await app.createVault();
        app.account = _account(isGerman: isGerman);
        await app.start(
          locale: look.locale,
          size: look.size,
          textScale: look.scale,
          brightness: look.brightness,
        );
        await app.unlock();
        await app.tap(find.text('Ben Brandt'));
        await app.settle();
        await app.picture('places-1-chat-${look.name}');

        await app.tap(find.text(texts.placeOpen).hitTestable().last);
        expect(find.byType(LinkDialog), findsOneWidget);
        await app.picture('places-2-map-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();

        await app.tap(find.bySemanticsLabel(texts.attachButton));
        await app.picture('places-3-clip-${look.name}');
        await app.tap(find.text(texts.placeOther).hitTestable().last);
        expect(find.byType(PlaceDialog), findsOneWidget);
        await app.picture('places-4-empty-${look.name}');

        final field = find.descendant(
          of: find.byType(PlaceDialog),
          matching: find.byType(EditableText),
        );
        await tester.enterText(field, '52,13');
        await app.settle();
        await app.picture('places-5-unclear-${look.name}');
        await tester.enterText(
          field,
          isGerman ? '52,51628 N  13,37770 O' : '52°30\'58.6"N 13°22\'39.7"E',
        );
        await app.settle();
        await app.tap(find.text(texts.placeArea));
        await app.picture('places-6-chosen-${look.name}');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'stand from right to left with their numbers in order',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await AppTester.create(tester);
      await app.start(size: const Size(360, 640), textScale: 1.3);
      var presses = 0;
      await app.showMirrored(
        Builder(
          builder: (context) => ColoredBox(
            color: AppTheme.of(context).colors.window,
            child: Center(
              child: SizedBox(
                width: AppPlaceCard.width,
                child: AppPlaceCard(
                  coordinates: '\u2066-33.85678, 151.21530\u2069',
                  text: 'مكان',
                  name: 'دار الأوبرا في سيدني',
                  openLabel: 'خرائط',
                  onOpen: () => presses++,
                ),
              ),
            ),
          ),
        ),
      );
      await app.picture('places-7-mirrored');
      // The symbol stands at the start, which is on the right.
      final numbers = find.textContaining('151.21530');
      expect(
        tester.getCenter(find.byType(AppIcon).first).dx,
        greaterThan(tester.getCenter(numbers).dx),
      );
      // The minus stays before its number, also if the second one wraps.
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: numbers, matching: find.byType(RichText)),
      );
      double left(int offset) => paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: offset, extentOffset: offset + 1),
          )
          .single
          .left;
      expect(left(1), lessThan(left(2)));
      expect(left(2), lessThan(left(6)));
      await app.tap(find.text('خرائط'));
      expect(presses, 1);

      // An open vault of its own, as the app keeps one.
      final opened = ProviderContainer(
        overrides: [
          accountProvider.overrideWithValue(_account(isGerman: false)),
          // The rest of the vault is not needed.
          draftsProvider.overrideWith(
            (ref) => Drafts(ref.watch(accountProvider)),
          ),
        ],
      );
      addTearDown(opened.dispose);
      await app.showMirrored(
        UncontrolledProviderScope(
          container: opened,
          child: const PlaceDialog(chatId: 'a', to: 'Ben'),
        ),
      );
      expect(tester.takeException(), isNull);
      await app.picture('places-8-dialog-mirrored');
    },
  );
}
