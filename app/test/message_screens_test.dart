// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Everything around one message, in the looks of screens_test.dart, which also
// says how to see the pictures. PICTURE_EMOJI_FONT adds a font for the emoji.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// Two chats: with a group, where everything happens, and with one person.
FakeAccount _account() {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int days, int minutes) =>
      noon.subtract(Duration(days: days, minutes: -minutes));
  final (a, b, m) = (person(anna), person(ben), person(mira));
  final question = message(
    'Who brings the raclette on Friday? I would take the potatoes and the '
    'cheese.',
    sender: mira,
    time: at(1, 10),
    reactions: [
      Reaction('👍', [b, a], isMine: true),
      Reaction('🧀', [b], isMine: false),
    ],
  );
  final changed = message(
    'The train leaves at 16:42 from platform nine',
    time: at(0, 1),
  );
  final own = message(
    'I do. The big pan as well, in case more people come than we think.',
    sender: anna,
    time: at(0, 6),
    reactions: [
      Reaction('❤️', [m], isMine: false),
    ],
    replyTo: MessageReference(question.id, ReferenceState.found, question),
  );
  final timeline =
      FakeTimeline(
          [
            message(
              'Then see you at the station!',
              sender: mira,
              time: at(0, 24),
              readBy: [ReadReceipt(b, at(0, 25))],
            ),
            message(
              'Perfect, thank you',
              sender: anna,
              time: at(0, 20),
              replyTo: const MessageReference('gone', ReferenceState.missing),
              readBy: [
                ReadReceipt(m, at(0, 21)),
                ReadReceipt(person('@jonas:example.org'), at(0, 22)),
              ],
            ),
            message(
              '',
              time: at(0, 9),
              content: const RedactedContent(
                byId: mira,
                byName: 'Mira',
                reason: 'posted twice',
              ),
              protection: Protection.unconfirmed,
            ),
            own,
            changed,
            question,
            for (var i = 0; i < 40; i++)
              message(
                i % 4 == 0 ? 'All right' : 'An older message, number ${40 - i}',
                sender: i % 5 < 2 ? anna : ben,
                time: at(3, 200 - i * 4),
              ),
          ],
          older: [message('The very first one', time: at(9, 0))],
        )
        ..changeText(
          changed.id,
          'The train leaves at 16:48 from platform nine',
          time: at(0, 3),
        )
        ..elsewhere['p1'] = message(
          'House rules: no shoes inside',
          time: at(20, 0),
        )
        ..pins = ['p1', question.id];
  return FakeAccount(
    chats: [
      chat(
        'g',
        name: 'Harz in January',
        people: ['Ben', 'Mira', 'Jonas'],
        isDirect: false,
        last: timeline.state.messages.first,
      ),
      chat(
        'b',
        name: 'Ben Brandt',
        last: message('Good night', time: at(1, 0)),
      ),
    ],
  )..timelines['g'] = timeline;
}

void main() {
  setUpAll(loadPictureFont);

  for (final look in looks) {
    _pictures(look);
  }
}

void _pictures(Look look) {
  final german = look.locale.languageCode == 'de';
  String t(String en, String de) => german ? de : en;
  final isDesktop = look.size == desktop;
  final platform = TargetPlatformVariant.only(
    isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
  );

  Future<AppTester> open(
    WidgetTester tester, {
    void Function(FakeAccount account)? prepare,
    String chat = 'Harz in January',
    String? answered,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = _account();
    prepare?.call(app.account);
    await app.start(
      locale: look.locale,
      size: look.size,
      textScale: look.scale,
      brightness: look.brightness,
    );
    await app.unlock();
    if (answered != null) {
      (app.phase as Unlocked).content.read(draftsProvider)
        ..reply('g', answered, threadId: null)
        ..keep('g', t('I can do that', 'Das kann ich machen'));
    }
    await app.tap(find.text(chat));
    return app;
  }

  Future<void> menu(AppTester app, String text) async {
    final tester = app.tester;
    tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .controller!
        .toNewest();
    await app.settle();
    // Not the same words above the field.
    final shown = find
        .descendant(
          of: find.byType(AppBubble),
          matching: find.textContaining(text),
        )
        .hitTestable();
    for (var i = 0; shown.evaluate().isEmpty; i++) {
      expect(i, lessThan(40), reason: '$text is not to be seen');
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 80));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await app.settle();
    final place = tester.getCenter(shown.first);
    isDesktop
        ? await tester.tapAt(place, buttons: kSecondaryButton)
        : await tester.longPressAt(place);
    await app.settle();
  }

  group(look.name, () {
    testWidgets('a conversation', variant: platform, (tester) async {
      final app = await open(tester);
      final timeline = app.account.timelines['g']!;
      await app.picture('1-conversation-${look.name}');
      timeline.typing = [person(mira), person(ben)];
      await app.settle();
      if (isDesktop) {
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(
          tester.getCenter(find.textContaining('16:48').first),
        );
        await app.settle();
      }
      await app.picture('2-typing-${look.name}');
    });

    testWidgets('its menu and the reactions', variant: platform, (
      tester,
    ) async {
      final app = await open(tester);
      await menu(app, 'The big pan');
      await app.picture('3-menu-own-${look.name}');
      await tester.tap(find.bySemanticsLabel('😂'));
      // The symbol on its way.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 190));
      await app.picture('4-flying-${look.name}');
      await app.settle();
      await menu(app, '16:48');
      await app.picture('5-menu-other-${look.name}');
      await app.tap(find.bySemanticsLabel(t('More emoji', 'Mehr Emoji')));
      await app.until(() => find.text('😀').evaluate().isNotEmpty);
      await app.picture('6-emoji-${look.name}');
      await tester.enterText(find.byType(EditableText).last, t('train', 'zug'));
      await app.settle();
      await app.picture('7-emoji-search-${look.name}');
      await app.tap(find.text('🚆').last);
      expect(app.account.timelines['g']!.calls.last, endsWith('🚆'));
      await app.picture('8-reacted-${look.name}');
    });

    testWidgets('reply, edit and delete', variant: platform, (tester) async {
      final app = await open(tester);
      await menu(app, '16:48');
      await app.tap(find.text(t('Reply', 'Antworten')));
      await app.picture('9-reply-${look.name}');
      await menu(app, 'Perfect, thank');
      await app.tap(find.text(t('Edit', 'Bearbeiten')));
      await app.picture('10-edit-${look.name}');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await menu(app, 'Perfect, thank');
      final delete = find.text(t('Delete', 'Löschen'));
      await tester.ensureVisible(delete);
      await app.settle();
      await tester.tap(delete);
      await app.settle();
      await app.picture('11-undo-${look.name}');
      await app.tap(find.text(t('Undo', 'Rückgängig')));
      await menu(app, '16:48');
      await app.tap(
        find.text(t('Delete for everybody …', 'Für alle löschen …')),
      );
      await app.picture('12-delete-other-${look.name}');
    });

    testWidgets('a reply whose message is away', variant: platform, (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (account) => account.timelines['g']!
          ..older = [message('long ago')]
          ..failure = AccountFailure.unreachable,
        answered: r'$away',
      );
      await app.picture('19-away-${look.name}');
    });

    testWidgets('details and pins', variant: platform, (tester) async {
      final app = await open(tester);
      await menu(app, '16:48');
      await app.tap(find.text('Details'));
      await app.picture('13-versions-${look.name}');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      await app.tap(find.byType(AppCountButton));
      await app.picture('14-pins-${look.name}');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      await menu(app, 'raclette');
      await app.tap(find.text('Details'));
      await app.picture('15-reactions-${look.name}');
    });

    testWidgets('new messages and trouble', variant: platform, (tester) async {
      final app = await open(
        tester,
        prepare: (account) {
          final timeline = account.timelines['g']!;
          timeline.readUpTo = timeline.state.messages[4].id;
          account.changeChat('g', unread: 3);
        },
      );
      final timeline = app.account.timelines['g']!;
      await app.picture('16-unread-${look.name}');
      timeline.answer = FakeAnswer.refuses;
      final own = timeline.state.messages.where((m) => m.isMine).first;
      await timeline.edit(own.id, 'Perfect, thank you all');
      await timeline.react(own.id, '👍');
      timeline.answer = FakeAnswer.waits;
      await timeline.edit(own.id, 'Perfect, thanks to all of you');
      await timeline.react(timeline.state.messages.first.id, '🙏');
      await app.settle();
      await app.picture('17-failed-${look.name}');
      final button = find.byType(AppTimelineView);
      expect(button, findsOneWidget);
      await app.account.endChat('g', reason: 'The trip is over');
      await app.settle();
      await app.picture('18-ended-${look.name}');
    });
  });
}
