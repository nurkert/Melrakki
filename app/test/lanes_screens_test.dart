// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The tabs above the field with one, three and many threads, in the looks of
// screens_test.dart, which also says how to see the pictures.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  setUpAll(loadPictureFont);
  for (final look in [
    ...looks,
    // The largest text that a system commonly offers.
    (
      name: 'phone-huge',
      locale: const Locale('de'),
      size: const Size(360, 640),
      scale: 2.0,
      brightness: Brightness.light,
    ),
    (
      name: 'desktop-huge',
      locale: const Locale('en'),
      size: desktop,
      scale: 2.0,
      brightness: Brightness.dark,
    ),
  ]) {
    _screens(look);
  }
}

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canStartThread: true,
  sendsThreads: true,
);

/// A long weekend in invented words. With [count] threads, the last ones first.
List<Message> _talk(String Function(String en, String de) t, int count) {
  var minutes = 60 * 20;
  Message say(String en, String de, String who, {String? thread}) => message(
    t(en, de),
    sender: who,
    threadId: thread,
    time: DateTime.now().subtract(Duration(minutes: minutes -= 4)),
  );
  final all = <Message>[say('The hut is ours', 'Die Hütte gehört uns', mira)];
  const topics = [
    ('Who takes the train on Friday?', 'Wer nimmt am Freitag den Zug?'),
    ('Deposit for the hut', 'Kaution für die Hütte'),
    ('Shopping: who writes the list?', 'Einkauf: Wer schreibt die Liste?'),
    ('Sledges', 'Schlitten'),
    ('Music for the evening', 'Musik für den Abend'),
    ('Is there wood?', 'Gibt es Holz?'),
    ('Games', 'Spiele'),
  ];
  for (final (en, de) in topics.take(count)) {
    final root = say(en, de, ben);
    all
      ..add(root)
      ..add(say('I can do that', 'Das kann ich machen', mira, thread: root.id))
      ..add(
        say(
          'Then I bring the rest, as last year',
          'Dann bringe ich den Rest mit, wie letztes Jahr',
          anna,
          thread: root.id,
        ),
      )
      ..add(say('See you all there', 'Bis dann alle zusammen', mira));
  }
  return all.reversed.toList();
}

void _screens(Look look) {
  final german = look.locale.languageCode == 'de';
  String t(String en, String de) => german ? de : en;
  final isDesktop = look.size == desktop;

  testWidgets(
    'lanes ${look.name}',
    variant: TargetPlatformVariant.only(
      isDesktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    ),
    (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      final timelines = {
        for (final count in [0, 1, 3, 7])
          '$count': FakeTimeline(_talk(t, count))..rights = _rights,
      };
      final names = {
        '0': t('Family', 'Familie'),
        '1': t('Choir', 'Chor'),
        '3': t('Hut in January', 'Hütte im Januar'),
        '7': t('Big weekend', 'Großes Wochenende'),
      };
      app.account = FakeAccount(
        chats: [
          for (final MapEntry(:key, :value) in names.entries)
            chat(
              key,
              name: value,
              isDirect: false,
              people: ['Ben', 'Mira'],
              last: timelines[key]!.state.messages.first,
            ),
        ],
      )..timelines.addAll(timelines);
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      Future<void> picture(String what) async {
        await app.settle();
        // A bubble at the edge can be cut.
        await app.picture('lanes-$what-${look.name}', isCut: true);
      }

      ProviderContainer content() => (app.phase as Unlocked).content;
      Future<void> open(String id) async {
        content().read(openChatProvider.notifier).open(id);
        await app.settle();
      }

      await open('0');
      await picture('0-none');
      await open('1');
      await picture('1-one');
      final drafts = content().read(draftsProvider);
      final messages = timelines['1']!.state.messages;
      drafts.setThread(
        '1',
        messages.firstWhere((m) => m.threadId != null).threadId,
      );
      await picture('2-chosen');

      final four = timelines['3']!;
      four.unreadOf = {
        four.state.messages.firstWhere((m) => m.threadId != null).threadId!: 3,
      };
      await open('3');
      await picture('3-three');
      final second = four.state.messages
          .where((m) => m.threadId != null)
          .map((m) => m.threadId!)
          .toSet()
          .elementAt(1);
      drafts.setThread('3', second);
      await tester.enterText(
        find.descendant(
          of: find.byType(AppComposer),
          matching: find.byType(EditableText),
        ),
        t('I pay it on Monday', 'Ich überweise am Montag'),
      );
      await picture('4-writing');

      await open('7');
      await picture('5-many');
      final row = find.byType(AppLaneTabs);
      final rest = tester.widget<AppLaneTabs>(row).rest!;
      await app.tap(
        find.byWidgetPredicate(
          (w) => w is AppPressable && w.label == rest.label,
        ),
      );
      await picture('6-others');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      final tab = find
          .descendant(of: row, matching: find.byType(AppPressable))
          .at(1);
      isDesktop
          ? await tester.tap(tab, buttons: kSecondaryButton)
          : await tester.longPress(tab);
      await picture('7-menu');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();

      final container = content();
      await app.showMirrored(
        UncontrolledProviderScope(
          container: container,
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: const ConversationView(chatId: '3'),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await picture('8-mirrored');
    },
  );
}
