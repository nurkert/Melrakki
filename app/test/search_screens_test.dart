// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Palette, search and shortcuts in every look of screens_test.dart, which
// also says how to get pictures of them.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/commands/shortcuts.dart';
import 'package:app/src/search/chat_finder.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show looks, sampleAccount;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  setUpAll(loadPictureFont);

  for (final look in looks) {
    final german = look.locale.languageCode == 'de';
    String t(String en, String de) => german ? de : en;
    final platform = TargetPlatformVariant.only(
      look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    );

    Future<AppTester> open(WidgetTester tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      final account = sampleAccount();
      final day = DateTime(2026, 3, 3, 12);
      account.search.hits = [
        for (final (chatId, sender, text, days) in [
          ('a', ben, 'Can you bring the raclette tonight?', 0),
          ('b', mira, 'I found my old raclette pans in the cellar', 3),
          (
            'b',
            ben,
            'We talked about the hut for a long time, and in the end somebody '
                'has to say it: without raclette nobody comes to the Harz in '
                'January.',
            9,
          ),
          ('c', anna, 'Raclette on Friday?', 120),
          ('d', ben, 'Lost: one raclette grill, stairs 6', 400),
        ])
          hit(
            text,
            chatId: chatId,
            sender: sender,
            isNameShared: chatId == 'd',
            time: day.subtract(Duration(days: days)),
          ),
      ];
      app.account = account
        ..chats = [
          ...account.chats,
          chat(
            'h',
            name: 'Caretakers of all stairs',
            people: [
              'Mira',
              'Maximiliane Alexandra von Hohenlohe-Langenburg (Hausverwaltung)',
            ],
            isDirect: false,
            last: message('Thank you!', time: day),
          ),
        ];
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      await app.unlock();
      return app;
    }

    ProviderContainer container(WidgetTester tester) =>
        ProviderScope.containerOf(
          tester.element(find.byType(AppSplit)),
          listen: false,
        );
    void run(WidgetTester tester, AppAction action) =>
        ActionScope.registryOf(tester.element(find.byType(AppSplit)))
            .run(action);

    group(look.name, () {
      testWidgets('palette', variant: platform, (tester) async {
        final app = await open(tester);
        await app.tap(find.text('Ben Brandt'));
        run(tester, AppAction.openPalette);
        await app.settle();
        await app.picture('palette-1-${look.name}');
        final field = find.descendant(
          of: find.byWidgetPredicate((w) => w is AppPalette),
          matching: find.byType(EditableText),
        );
        await tester.enterText(field, t('mi', 'mi'));
        await app.settle();
        await app.picture('palette-2-${look.name}');
        await tester.enterText(field, 'raclette in the Harz');
        await app.settle();
        await app.picture('palette-3-${look.name}');
        await tester.enterText(field, 'hohenlohe');
        await app.settle();
        await app.picture('palette-4-${look.name}');
      });

      testWidgets('list search', variant: platform, (tester) async {
        final app = await open(tester);
        final field = find.descendant(
          of: find.byType(AppSearchField),
          matching: find.byType(EditableText),
        );
        await tester.enterText(field, 'raclette');
        await app.settle();
        await app.picture('search-1-${look.name}');
        await tester.enterText(field, 'mi');
        app.account.search.status = const SearchStatus(
          SearchReadiness.preparing,
          waiting: 4200,
        );
        await app.settle();
        await app.picture('search-2-${look.name}');
        app.account.search.status = const SearchStatus(SearchReadiness.ready);
        await tester.enterText(field, 'zebra');
        await app.settle();
        await app.picture('search-3-${look.name}');
        await tester.enterText(field, 'q');
        await app.settle();
        await app.picture('search-4-${look.name}');
      });

      testWidgets('search in a chat', variant: platform, (tester) async {
        final app = await open(tester);
        final messages = app.account.timelines['a']!.state.messages;
        app.account.search
          ..hits = [
            for (final m in messages)
              if (m.content case TextContent(:final text))
                hit(text, chatId: 'a', messageId: m.id, time: m.time),
          ]
          ..reach['a'] = ChatReach(
            since: DateTime(2026, 3, 3, 12),
            isComplete: false,
            hasGap: true,
          );
        app.account.timelines['a']!.endless = () => [];
        await app.tap(find.text('Ben Brandt'));
        run(tester, AppAction.searchChat);
        await app.settle();
        final field = find.descendant(
          of: find.byType(AppFindBar),
          matching: find.byType(EditableText),
        );
        await tester.enterText(field, 'the');
        await app.settle();
        await app.picture('find-1-${look.name}');
        final finder = container(tester).read(chatFinderProvider.notifier);
        while (container(tester).read(chatFinderProvider)!.hasOlder) {
          finder.older();
          await app.settle();
        }
        await app.picture('find-2-${look.name}');
        await tester.enterText(field, 'zebra');
        await app.settle();
        await app.picture('find-3-${look.name}');
        app.account.search.status = const SearchStatus(
          SearchReadiness.preparing,
          waiting: 4200,
        );
        await app.settle();
        await app.picture('find-4-${look.name}');
        expect(container(tester).read(openChatProvider), 'a');
      });

      testWidgets('shortcuts', variant: platform, (tester) async {
        final app = await open(tester);
        run(tester, AppAction.openAccount);
        await app.settle();
        await app.picture('account-${look.name}');
        Navigator.of(tester.element(find.byType(AppDialog))).pop();
        await app.settle();
        // On a phone with a keyboard beside it.
        run(tester, AppAction.openShortcuts);
        await app.settle();
        await app.picture('shortcuts-1-${look.name}');
        final recorder = find.descendant(
          of: find.byKey(const ValueKey(AppAction.goBack)),
          matching: find.byType(AppKeyRecorder),
        );
        // In sight already: scrolling would cut the row above it.
        await tester.tap(recorder);
        await app.settle();
        await app.picture('shortcuts-2-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX);
        await app.settle();
        await app.picture('shortcuts-3-${look.name}');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await app.settle();
        await app.picture('shortcuts-4-${look.name}');
        expect(
          app.container!
              .read(shortcutsProvider)
              .keymap
              .isChanged(AppAction.openPalette),
          isTrue,
        );
        expect(app.phase, isA<Unlocked>());
      });
    });
  }
}
