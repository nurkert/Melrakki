// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Stickers in every state and the way to forward one, in the looks of
// screens_test.dart, which also says how to see the pictures.
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/messages/forward_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_attachments.dart';
import 'support/media_chat.dart';
import 'support/sample_stickers.dart';

void main() {
  setUpAll(loadPictureFont);

  for (final look in [
    ...looks,
    (
      name: 'phone-large-text',
      locale: const Locale('de'),
      size: phone,
      scale: 2.0,
      brightness: Brightness.light,
    ),
  ]) {
    _stickers(look);
  }

  testWidgets(
    'stand from right to left',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      final fox = (await tester.runAsync(() => paintedSticker(Figure.fox)))!;
      final talk = MediaChat.of([stickered(fox, time: DateTime(2026, 5, 1))]);
      talk.account
        ..chats = [
          ...talk.account.chats,
          chat('p', name: 'ساحة المدينة', isDirect: false, isEncrypted: false),
        ]
        ..timelines['p'] = FakeTimeline([]);
      app.account = talk.account;
      await app.start(size: const Size(360, 720), textScale: 1.3);
      await app.unlock();
      final opened = (app.phase as Unlocked).content;
      await app.showMirrored(
        UncontrolledProviderScope(
          container: opened,
          child: ForwardDialog(
            chatId: talk.account.chats.first.id,
            messageKey: talk.timeline.state.messages.single.key,
          ),
        ),
      );
      await _decode(app);
      await app.picture('stickers-6-mirrored-chats');
      await app.tap(find.textContaining('ساحة'));
      await _decode(app);
      expect(tester.takeException(), isNull);
      await app.picture('stickers-7-mirrored-look');
    },
  );
}

void _stickers(Look look) {
  final texts = lookupAppLocalizations(look.locale);
  final isGerman = look.locale.languageCode == 'de';
  String t(String en, String de) => isGerman ? de : en;
  final platform = TargetPlatformVariant.only(
    look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
  );
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int minutes) => noon.add(Duration(minutes: minutes));

  Future<AppTester> open(
    WidgetTester tester,
    Future<List<MediaMessage>> Function() messages, {
    void Function(MediaChat chat)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final talk = MediaChat.of((await tester.runAsync(messages))!);
    talk.account
      ..chats = [
        ...talk.account.chats,
        chat('b', name: 'Ben Brandt', people: ['Ben']),
        chat(
          'p',
          name: t('Town square', 'Marktplatz'),
          isDirect: false,
          isEncrypted: false,
        ),
      ]
      ..timelines['b'] = FakeTimeline([])
      ..timelines['p'] = FakeTimeline([]);
    prepare?.call(talk);
    app.account = talk.account;
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    await app.tap(find.text('Harz in January'));
    await _decode(app);
    return app;
  }

  MediaMessage said(String text, int minute, {String sender = ben}) => (
    message: message(text, sender: sender, time: at(minute)),
    files: const {},
    states: const {},
  );

  /// Of the newest one.
  Future<void> openMenu(WidgetTester tester) {
    final sticker = find.byType(AppSticker).hitTestable();
    final newest = sticker.at(sticker.evaluate().length == 1 ? 0 : 1);
    return look.size == desktop
        ? tester.tap(newest, buttons: kSecondaryButton)
        : tester.longPress(newest);
  }

  group(look.name, () {
    testWidgets('in a chat', variant: platform, (tester) async {
      final app = await open(tester, () async {
        final question = message(
          t('Tea or coffee?', 'Tee oder Kaffee?'),
          sender: ben,
          time: at(3),
        );
        return [
          stickered(
            await paintedSticker(Figure.cup),
            name: t('A steaming cup', 'Eine dampfende Tasse'),
            sender: anna,
            time: at(4),
            replyTo: MessageReference(
              question.id,
              ReferenceState.found,
              question,
            ),
          ),
          (message: question, files: const {}, states: const {}),
          stickered(
            await movingSticker(Figure.cloud),
            name: t('Rain', 'Regen'),
            time: at(2),
            width: 160,
            height: 160,
            reactions: [
              Reaction('😂', [person(ben)], isMine: false),
            ],
          ),
          stickered(
            await paintedSticker(Figure.fox),
            name: t('A waving fox', 'Ein winkender Fuchs'),
            sender: anna,
            time: at(1),
          ),
          said(
            t(
              'We are at the hut. It rains, of course.',
              'Wir sind an der Hütte. Natürlich regnet es.',
            ),
            0,
          ),
        ];
      });
      await app.until(
        () => tester
            .widgetList<AppSticker>(find.byType(AppSticker))
            .any((s) => s.isResting && s.corner != null),
      );
      await app.picture('stickers-1-chat-${look.name}');
      await openMenu(tester);
      await app.settle();
      await app.picture('stickers-2-menu-${look.name}');
      expect(tester.takeException(), isNull);
    });

    testWidgets('that are not shown', variant: platform, (tester) async {
      final app = await open(tester, () async {
        final fox = await paintedSticker(Figure.fox);
        const damaged = {
          AttachmentPart.full: AttachmentStatus(
            problem: AttachmentProblem.damaged,
          ),
        };
        return [
          stickered(
            fox,
            time: at(5),
            sender: anna,
            delivery: Delivery.failed,
            states: {
              AttachmentPart.full: AttachmentStatus(
                file: FakeFile(fox, kind: AttachmentKind.picture),
                problem: AttachmentProblem.unreachable,
              ),
            },
          ),
          stickered(fox, time: at(4), cameUnencrypted: true),
          // Looked at without a press only if its size is known.
          stickered(fox, time: at(4), hasSize: false, states: damaged),
          stickered(fox, time: at(3), kind: AttachmentKind.file),
          stickered(fox, time: at(2), isGone: true),
          stickered(
            fox,
            name: t('A fox that sleeps', 'Ein Fuchs, der schläft'),
            time: at(1),
            hasSize: false,
          ),
        ];
      });
      await app.picture('stickers-3-problems-${look.name}');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 420));
      await app.settle();
      await _decode(app);
      await app.picture('stickers-3b-problems-${look.name}');
      expect(tester.takeException(), isNull);
    });

    testWidgets('forwarded', variant: platform, (tester) async {
      final app = await open(
        tester,
        () async => [
          stickered(
            await paintedSticker(Figure.fox),
            name: t('A waving fox', 'Ein winkender Fuchs'),
            time: at(1),
          ),
        ],
      );
      await openMenu(tester);
      await app.settle();
      await tester.ensureVisible(find.text(texts.forward));
      await app.settle();
      await app.tap(find.text(texts.forward));
      await app.picture('stickers-4-where-${look.name}');
      await app.tap(
        find.descendant(
          of: find.byType(ForwardDialog),
          matching: find.textContaining(t('Town square', 'Marktplatz')),
        ),
      );
      await _decode(app);
      await app.picture('stickers-5-look-${look.name}');
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _decode(AppTester app) async {
  for (var i = 0; i < 12; i++) {
    await app.tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await app.tester.pump(const Duration(milliseconds: 20));
  }
  await app.settle();
}
