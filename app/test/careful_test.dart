// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What must not happen in chats: a name that poses as somebody else, a text
// or a deletion that is lost, a key that does more than can be seen.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/message_dialogs.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/people/contact_dialog.dart';
import 'package:app/src/people/matrix_link_dialog.dart';
import 'package:app/src/people/requests.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

const mallory = '@mallory:evil.example';

void testApp(
  String description,
  WidgetTesterCallback body, {
  TargetPlatform platform = TargetPlatform.linux,
}) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(platform),
);

FakeAccount standard() => FakeAccount(
  chats: [
    chat('b', name: 'Ben', contactId: ben, last: message('hello')),
    chat('g', name: 'Harz', people: ['Ben', 'Mira'], isDirect: false),
  ],
  messages: {
    'b': [message('hello')],
    'g': [message('hi all', sender: mira)],
  },
);

void main() {
  Future<AppTester> open(
    WidgetTester tester, [
    FakeAccount? account,
    Size size = desktop,
  ]) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = account ?? standard();
    await app.start(size: size);
    await app.unlock();
    return app;
  }

  Future<void> alt(
    AppTester app,
    LogicalKeyboardKey key, {
    bool shift = false,
  }) async {
    final held = [
      LogicalKeyboardKey.altLeft,
      if (shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final k in held) {
      await app.tester.sendKeyDownEvent(k);
    }
    await app.tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await app.tester.sendKeyUpEvent(k);
    }
    await app.settle();
  }

  Finder bubble(String text) =>
      find.byWidgetPredicate((w) => w is AppBubble && w.text == text);
  Finder tile(String name) => find.widgetWithText(AppConversationTile, name);
  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  Finder field(String label) => find.descendant(
    of: find.widgetWithText(AppTextField, label).hitTestable(),
    matching: find.byType(EditableText),
  );
  final composer = find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  String typed(WidgetTester tester) =>
      tester.widget<EditableText>(composer).controller.text;
  String? openChat(WidgetTester tester) => tester
      .widgetList<ConversationView>(find.byType(ConversationView))
      .lastOrNull
      ?.chatId;
  ProviderContainer content(AppTester app) => (app.phase as Unlocked).content;

  Future<void> menu(AppTester app, String text) async {
    await app.tester.tap(
      find.descendant(of: bubble(text), matching: find.byType(AppBubbleLook)),
      buttons: kSecondaryButton,
    );
    await app.settle();
  }

  Future<void> openDetails(AppTester app, String name) async {
    await app.tap(tile(name));
    await app.tap(find.byType(AppTitlePill));
  }

  Future<void> goBack(AppTester app) =>
      app.tap(find.bySemanticsLabel('Back').hitTestable().last);

  group('names', () {
    testApp('nobody carries the ID of a friend', (tester) async {
      final app = await open(
        tester,
        FakeAccount(
          chats: [
            chat(
              '!evil:evil.example',
              name: 'Mira Sommer',
              people: [mira],
              isDirect: false,
              last: message('the code', sender: mallory, name: mira),
            ),
            chat('named', name: mira, people: [], isDirect: false),
            chat(
              'real',
              name: 'Mira Sommer',
              people: ['Mira Sommer'],
              contactId: mira,
              last: message('see you', sender: mira),
            ),
          ],
          messages: {
            '!evil:evil.example': [
              message('the code', sender: mallory, name: mira),
            ],
          },
        ),
      );
      final tiles = {
        for (final t in tester.widgetList<AppConversationTile>(
          find.byType(AppConversationTile),
        ))
          t.name: t,
      };
      final all = tester
          .widgetList<AppConversationTile>(find.byType(AppConversationTile))
          .toList();
      expect(tiles, contains('Chat without a name'));
      expect(all.first.address, contains('!evil:evil.example'));
      expect(all.last.address, contains(mira));
      for (final t in all.take(2)) {
        for (final text in [t.name, t.address ?? '', t.preview]) {
          expect(text, isNot(contains(mira)));
        }
      }
      await app.tap(find.byType(AppConversationTile).first);
      expect(find.textContaining(mira), findsOneWidget, reason: 'the real one');
      expect(find.textContaining(mallory), findsWidgets);
    });

    testApp('an invitation and a member neither', (tester) async {
      final account = standard()
        ..directory.entries = Entries(
          invitations: [
            const Invitation(
              chatId: 'i',
              inviter: Person(mallory, mira),
              name: mira,
              topic: null,
              isDirect: false,
              isEncrypted: true,
            ),
          ],
        );
      final app = await open(tester, account);
      expect(find.textContaining(mira), findsNothing);
      await app.tap(find.text('Chat without a name'));
      expect(find.byType(InvitationDialog), findsOneWidget);
      expect(find.textContaining(mira), findsNothing);
      expect(inDialog(find.textContaining(mallory)), findsWidgets);
    });
  });

  group('the key for undo', () {
    FakeAccount failed({bool withOwn = false}) =>
        standard()
          ..timelines['b'] = FakeTimeline([
            if (withOwn) message('own newer', sender: anna),
            message('nobody has it', sender: anna, delivery: Delivery.failed),
            message('hello'),
          ]);

    testApp('ends with what offers it', (tester) async {
      final app = await open(tester, failed(withOwn: true));
      await app.tap(tile('Ben'));
      await menu(app, 'own newer');
      await app.tap(find.text('Delete'));
      await alt(app, LogicalKeyboardKey.keyZ);
      expect(bubble('own newer'), findsOneWidget);
      await menu(app, 'own newer');
      await app.tap(find.text('Delete'));
      await tester.pump(AppDurations.undo);
      await app.settle();
      await alt(app, LogicalKeyboardKey.keyZ);
      expect(bubble('nobody has it'), findsOneWidget);
      expect(app.account.timelines['b']!.calls, [startsWith('delete')]);
    });

    testApp('does nothing after declining', (tester) async {
      final account = failed()
        ..directory.entries = Entries(
          invitations: const [
            Invitation(
              chatId: 'i',
              inviter: Person(mallory, 'M'),
              name: null,
              topic: null,
              isDirect: true,
              isEncrypted: true,
            ),
          ],
        );
      final app = await open(tester, account);
      await app.tap(tile('Ben'));
      await app.press('Decline');
      expect(find.byType(AppToast), findsOneWidget);
      await alt(app, LogicalKeyboardKey.keyZ);
      expect(bubble('nobody has it'), findsOneWidget);
      expect(account.ignoredPeople, isEmpty);
    });
  });

  group('while a question is open', () {
    Future<AppTester> ask(WidgetTester tester) async {
      final app = await open(tester);
      await app.tap(tile('Ben'));
      await menu(app, 'hello');
      await app.tap(find.text('Delete for everybody …'));
      expect(find.byType(ReasonDialog), findsOneWidget);
      return app;
    }

    testApp('a link from another app waits', (tester) async {
      final app = await ask(tester);
      app.links.value = 'https://matrix.to/#/%23garden:example.org';
      await app.settle();
      expect(find.byType(RoomDialog), findsNothing);
      expect(app.links.value, isNotNull);
      await app.press('Cancel');
      expect(find.byType(RoomDialog), findsOneWidget);
    });

    testApp('keys do nothing behind it', (tester) async {
      final app = await ask(tester);
      final calls = [...app.account.calls];
      await alt(app, LogicalKeyboardKey.arrowDown);
      await alt(app, LogicalKeyboardKey.keyN);
      await alt(app, LogicalKeyboardKey.keyU);
      await alt(app, LogicalKeyboardKey.keyK);
      await alt(app, LogicalKeyboardKey.keyX);
      expect(openChat(tester), 'b');
      expect(app.account.calls, calls);
      await alt(app, LogicalKeyboardKey.keyA);
      await app.press('Cancel');
      expect(find.byType(AppReplyBar), findsNothing);
      expect(app.account.timelines['b']!.calls, isEmpty);
    });

    testApp('it holds its chat, whatever happens behind it', (tester) async {
      final app = await ask(tester);
      content(app).read(openChatProvider.notifier).open('g');
      await app.settle();
      await app.press('Delete');
      expect(find.byType(ReasonDialog), findsNothing);
      expect(app.account.timelines['b']!.calls, [startsWith('delete')]);
      expect(tester.takeException(), isNull);
    });
  });

  group('deletions', () {
    testApp('left over reach a message far back', (tester) async {
      final account = standard();
      final mine = message('my secret', sender: anna);
      account.timelines['b'] = FakeTimeline([message('hello')])..older = [mine];
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account = account;
      await app.start();
      await app.unlock();
      final waiting = content(app).read(deletionsProvider)..add('b', mine.id);
      expect(await waiting.finishAll(account), isNull);
      expect(account.timelines['b']!.calls, [startsWith('delete ${mine.id}')]);
      expect(waiting.of('b'), isEmpty);
    });

    testApp('wait for an app that opens again, and end with a refusal', (
      tester,
    ) async {
      final app = await open(tester);
      final timeline = app.account.timelines['b']!;
      final id = timeline.state.messages.first.id;
      final waiting = content(app).read(deletionsProvider)..add('b', id);
      timeline.failure = AccountFailure.wrongState;
      await waiting.finishAll(app.account);
      expect(waiting.of('b'), [id]);
      timeline.failure = AccountFailure.refused;
      expect(await waiting.finishAll(app.account), AccountFailure.refused);
      expect(waiting.of('b'), isEmpty);
    });

    testApp('one refusal does not keep the others waiting', (tester) async {
      final app = await open(tester);
      final account = app.account;
      final ids = {
        for (final chat in ['b', 'g'])
          chat: account.timelines[chat]!.state.messages.first.id,
      };
      final waiting = content(app).read(deletionsProvider);
      ids.forEach(waiting.add);
      account.timelines['b']!.failure = AccountFailure.refused;
      expect(await waiting.finishAll(account), AccountFailure.refused);
      expect(account.timelines['g']!.calls, [startsWith('delete')]);
      expect(waiting.of('g'), isEmpty);
    });

    testApp('left over do not take one that can still be undone', (
      tester,
    ) async {
      final app = await open(tester);
      final account = app.account;
      final (first, second) = (
        account.timelines['b']!,
        account.timelines['g']!
          ..messages = [
            message('new', sender: anna),
            message('old', sender: anna),
          ],
      );
      final [fresh, left] = [for (final m in second.state.messages) m.id];
      final waiting = content(app).read(deletionsProvider)
        ..add('b', first.state.messages.first.id)
        ..add('g', left);
      final slow = Completer<void>();
      first.delay = slow.future;
      final all = waiting.finishAll(account);
      await tester.pump();
      // Chosen while the first chat is still at it.
      waiting.add('g', fresh);
      slow.complete();
      expect(await all, isNull);
      expect(second.calls, [startsWith('delete $left')]);
      expect(waiting.of('g'), [fresh]);
    });

    testApp('left over are said if they are refused', (tester) async {
      final app = await open(tester);
      final timeline = app.account.timelines['b']!;
      content(app)
          .read(deletionsProvider)
          .add('b', timeline.state.messages.first.id);
      await app.lock();
      timeline.failure = AccountFailure.refused;
      await app.unlock();
      await app.settle();
      expect(find.textContaining('could not be deleted'), findsOneWidget);
    });

    testApp('are said if they are refused after the chat is left', (
      tester,
    ) async {
      final app = await open(
        tester,
        standard()
          ..timelines['b'] = FakeTimeline([message('first', sender: anna)]),
      );
      await app.tap(tile('Ben'));
      await menu(app, 'first');
      await app.tap(find.text('Delete'));
      app.account.timelines['b']!.failure = AccountFailure.refused;
      await app.tap(tile('Harz'));
      expect(find.textContaining('could not be deleted'), findsOneWidget);
    });

    testApp('undo takes back only what it can', (tester) async {
      final account = standard()
        ..timelines['b'] = FakeTimeline([
          message('second', sender: anna),
          message('first', sender: anna),
        ]);
      final app = await open(tester, account);
      await app.tap(tile('Ben'));
      final timeline = account.timelines['b']!;
      final slow = Completer<void>();
      timeline.delay = slow.future;
      await menu(app, 'first');
      await app.tap(find.text('Delete'));
      await tester.pump(AppDurations.undo);
      await tester.pump();
      // The first one is on its way now.
      await menu(app, 'second');
      await app.tap(find.text('Delete'));
      expect(
        find.textContaining('Will be deleted for everybody'),
        findsOneWidget,
      );
      // Undone while the first is still on its way.
      await app.tap(find.text('Undo'));
      expect(bubble('first'), findsNothing);
      slow.complete();
      await app.settle();
      expect(timeline.calls, hasLength(1));
      expect(content(app).read(deletionsProvider).of('b'), isEmpty);
      expect(bubble('second'), findsOneWidget);
      expect(bubble('first'), findsNothing);
    });
  });

  group('changes', () {
    testApp('of a topic do not undo a new name', (tester) async {
      final app = await open(tester);
      await openDetails(app, 'Harz');
      await app.tap(find.text('Name, topic and picture'));
      final settings = app.account.settings['g']!;
      await tester.enterText(field('Topic'), 'Snow chains');
      final now = settings.state;
      settings.show(
        ChatSettingsState(
          name: 'Harz 2032',
          isEncrypted: now.isEncrypted,
          access: now.access,
          history: now.history,
          role: now.role,
          memberCount: now.memberCount,
          members: now.members,
          rights: now.rights,
        ),
      );
      await app.settle();
      await app.press('Save');
      expect(settings.calls.where((c) => c.startsWith('set')), [
        'setTopic Snow chains',
      ]);
    });

    testApp('of others are said, and what was typed stays', (tester) async {
      final app = await open(tester);
      await openDetails(app, 'Harz');
      await app.tap(find.text('Name, topic and picture'));
      await tester.enterText(field('Topic'), 'a long text');
      await goBack(app);
      await app.tap(find.text('Name, topic and picture'));
      expect(find.text('a long text'), findsOneWidget);
      while (find.byType(AppDialog).evaluate().isNotEmpty) {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }
      await app.tap(find.byType(AppTitlePill));
      await app.tap(find.text('Name, topic and picture'));
      await app.account.settings['g']!.setTopic('by somebody else');
      await app.settle();
      expect(find.text('a long text'), findsOneWidget);
      expect(find.textContaining('by somebody else'), findsOneWidget);
    });

    testApp('of a message are brought back after a reply', (tester) async {
      final account = standard()
        ..timelines['b'] = FakeTimeline([
          message('mine', sender: anna),
          message('hello'),
        ]);
      final app = await open(tester, account);
      await app.tap(tile('Ben'));
      await alt(app, LogicalKeyboardKey.keyB);
      await tester.enterText(composer, 'mine, with more');
      await alt(app, LogicalKeyboardKey.keyA);
      expect(typed(tester), isEmpty);
      await alt(app, LogicalKeyboardKey.keyZ);
      expect(typed(tester), 'mine, with more');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(account.timelines['b']!.calls.last, contains('mine, with more'));
      expect(account.timelines['b']!.calls.last, startsWith('edit'));
    });

    testApp('typing on gives the old one up', (tester) async {
      final account = standard()
        ..timelines['b'] = FakeTimeline([
          message('mine', sender: anna),
          message('hello'),
        ]);
      final app = await open(tester, account);
      await app.tap(tile('Ben'));
      await alt(app, LogicalKeyboardKey.keyB);
      await tester.enterText(composer, 'mine, with more');
      await alt(app, LogicalKeyboardKey.keyA);
      await tester.enterText(composer, 'new words');
      await app.settle();
      await alt(app, LogicalKeyboardKey.keyZ);
      expect(typed(tester), 'new words');
    });
  });

  group('leaving', () {
    testApp('says when it does not know who is left', (tester) async {
      final app = await open(tester);
      await app.tap(tile('Harz'));
      app.account.settings['g'] = FakeSettings(
        app.account,
        app.account.chats.last,
      )..failure = AccountFailure.unreachable;
      await app.tap(find.byType(AppTitlePill));
      await app.tap(find.text('Leave'));
      expect(find.textContaining('could not be checked who'), findsOneWidget);
      await app.press('Try again');
      expect(find.textContaining('could not be checked who'), findsNothing);
    });
  });

  group('the list', () {
    testApp('shows what was not sent, but not in the open chat', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(tile('Ben'));
      await tester.enterText(composer, 'half a\nthought');
      await app.settle();
      expect(find.textContaining('Draft:'), findsNothing);
      await app.tap(tile('Harz'));
      expect(find.textContaining('half a thought'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Ben.*Draft: half a thought')),
        findsOneWidget,
      );
      await app.tap(tile('Ben'));
      expect(find.textContaining('Draft:'), findsNothing);
    });

    testApp('goes back to mentions only after silence', (tester) async {
      final app = await open(
        tester,
        FakeAccount(
          chats: [chat('b', name: 'Ben', notices: ChatNotices.mentions)],
        ),
      );
      await app.tap(tile('Ben'));
      await alt(app, LogicalKeyboardKey.keyN);
      expect(app.account.chats.single.notices, ChatNotices.none);
      await tester.pump(const Duration(seconds: 6));
      await alt(app, LogicalKeyboardKey.keyN);
      expect(app.account.chats.single.notices, ChatNotices.mentions);
      expect(find.textContaining('mention'), findsOneWidget);
    });

    testApp('is not pushed away by cards of strangers', (tester) async {
      final app = await open(
        tester,
        standard()
          ..directory.entries = Entries(
            invitations: [
              for (var i = 0; i < 1000; i++)
                Invitation(
                  chatId: 'i$i',
                  inviter: Person('@${'m' * 200}$i:evil.example', 'M' * 90),
                  name: 'W ' * 45,
                  topic: null,
                  isDirect: false,
                  isEncrypted: true,
                ),
              const Invitation(
                chatId: 'friend',
                inviter: Person(ben, 'Ben'),
                name: 'Hut',
                topic: null,
                isDirect: false,
                isEncrypted: true,
              ),
            ],
            endings: [
              ChatEnding(
                chatId: 'e',
                kind: EndingKind.removed,
                name: 'x' * 90,
                by: Person('@${'m' * 200}:evil.example', 'M' * 90),
                reason: 'word ' * 99,
                time: DateTime(2030),
              ),
            ],
          ),
        phone,
      );
      // Whom the user knows comes before all strangers.
      expect(find.text('Hut'), findsOneWidget);
      for (final card in tester.renderObjectList<RenderBox>(
        find.byType(AppRequest),
      )) {
        expect(card.size.height, lessThan(230));
      }
      // Whatever a stranger has chosen, the server of the ID can be seen.
      expect(find.textContaining(':evil.example'), findsWidgets);
      expect(tile('Ben').hitTestable(), findsOneWidget);
      await app.tap(find.text('Show 1000 more'));
      await app.press('Decline 1000 from strangers …');
      expect(app.account.directory.calls, isEmpty);
      await app.tap(inDialog(find.text('Decline')).hitTestable().last);
      expect(app.account.directory.calls, hasLength(1000));
      expect(app.account.directory.calls, isNot(contains('decline friend')));
      expect(app.account.directory.entries.invitations.single.chatId, 'friend');
    }, platform: TargetPlatform.iOS);
  });

  group('finding people', () {
    Future<void> submit(AppTester app, String text) async {
      await app.press('New chat');
      await app.tester.enterText(field('Name, Matrix ID or link'), text);
      await app.settle();
      await app.tester.testTextInput.receiveAction(TextInputAction.search);
      await app.settle();
    }

    testApp('Enter opens somebody the user knows', (tester) async {
      final app = await open(tester);
      await submit(app, 'be');
      expect(find.byType(AppDialog), findsNothing);
      expect(openChat(tester), 'b');
    });

    testApp('Enter does not write to a stranger', (tester) async {
      final app = await open(
        tester,
        standard()..directory.people = const [Person(mallory, 'Zoe')],
      );
      await submit(app, 'zoe');
      expect(find.byType(AppDialog), findsOneWidget);
      expect(
        app.account.directory.calls.where((c) => c.startsWith('start')),
        isEmpty,
      );
    });

    testApp('a link shows whom it names first', (tester) async {
      final app = await open(tester);
      await app.press('New chat');
      await app.tap(
        find.byWidgetPredicate((w) => w is AppRow && w.icon == AppIcons.link),
      );
      await tester.enterText(
        find.byType(EditableText).hitTestable().last,
        'https://matrix.to/#/$mallory',
      );
      await app.press('Continue');
      expect(find.byType(ContactView), findsOneWidget);
      expect(find.textContaining(mallory).hitTestable(), findsWidgets);
      expect(
        app.account.directory.calls.where((c) => c.startsWith('start')),
        isEmpty,
      );
    });
  });

  testApp('who could not be invited is named and stays chosen', (tester) async {
    final app = await open(tester);
    await openDetails(app, 'Harz');
    await app.tap(find.text('Invite people'));
    await tester.enterText(field('Who should be in it?'), '@jonas:example.org');
    await app.settle();
    await app.tap(inDialog(find.textContaining('@jonas')).hitTestable().last);
    app.account.settings['g']!.failure = AccountFailure.refused;
    await app.press('Invite');
    expect(find.textContaining('@jonas:example.org'), findsWidgets);
    expect(find.byType(AppPersonChip), findsOneWidget);
    app.account.settings['g']!.failure = null;
    await app.press('Invite');
    expect(find.textContaining('is invited'), findsOneWidget);
  });

  testApp('waiting is said about what waits', (tester) async {
    final app = await open(
      tester,
      standard()
        ..timelines['b'] = FakeTimeline([
          message('mine', sender: anna),
          message('hello'),
        ]),
    );
    await app.tap(tile('Ben'));
    final timeline = app.account.timelines['b']!..answer = FakeAnswer.waits;
    final id = timeline.state.messages.last.id;
    await timeline.react(id, '👍');
    await app.settle();
    expect(find.textContaining('Waiting to be sent'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('👍.*waiting to be sent')),
      findsWidgets,
    );
    await timeline.delete(timeline.state.messages.first.id);
    await app.settle();
    expect(find.textContaining('Will be deleted for everybody'), findsNothing);
    expect(find.textContaining('Being deleted'), findsOneWidget);
  });

  for (final (name, page) in [
    ('new messages', () => [message('old')]),
    ('empty pages', () => <Message>[]),
  ]) {
    testApp('the message of a draft is not searched without end: $name', (
      tester,
    ) async {
      final timeline = FakeTimeline([message('hello')])..endless = page;
      final app = await open(tester, standard()..timelines['b'] = timeline);
      (app.phase as Unlocked).content.read(draftsProvider)
        ..reply('b', r'$gone', threadId: null)
        ..keep('b', 'half a thought');
      await app.tap(tile('Ben'));
      Future<int> loads() async {
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        return timeline.calls.where((c) => c == 'loadOlder').length;
      }

      // The list itself loads a few, until the screen is full.
      final first = await loads();
      expect(first, inInclusiveRange(20, 30));
      expect(await loads(), first);
      // Further only if somebody asks for it.
      expect(find.textContaining('could not be loaded'), findsOneWidget);
      await app.tap(find.text('Try again'));
      expect(await loads(), first + 20);
      // What was typed stays and can be sent.
      expect(find.text('half a thought'), findsOneWidget);
      await app.tap(find.text('Send without reference'));
      expect(timeline.calls, contains('send half a thought'));
      expect(find.byType(AppReplyBar), findsNothing);
      expect(typed(tester), isEmpty);
    });
  }

  group('the message of a draft', () {
    late FakeTimeline timeline;
    final away = message('the question', sender: anna);

    /// Enough of them, so that the list itself loads nothing.
    Future<AppTester> openDraft(
      WidgetTester tester, {
      bool isEdit = false,
      required void Function() prepare,
    }) async {
      timeline = FakeTimeline(
        [for (var i = 0; i < 60; i++) message('line $i')],
        older: [away],
      );
      prepare();
      final app = await open(tester, standard()..timelines['b'] = timeline);
      final drafts = content(app).read(draftsProvider)..keep('b', 'before');
      isEdit
          ? drafts.edit('b', away.id, 'half a thought')
          : drafts.reply('b', away.id, threadId: null);
      if (!isEdit) drafts.keep('b', 'half a thought');
      await app.tap(tile('Ben'));
      return app;
    }

    testApp('that could not be loaded can be tried again', (tester) async {
      final app = await openDraft(
        tester,
        prepare: () => timeline.failure = AccountFailure.unreachable,
      );
      // First what is on the device, then the server, once.
      expect(timeline.calls, ['loadUntil ${away.id}', 'loadOlder']);
      expect(find.textContaining('could not be loaded'), findsWidgets);
      expect(find.text('Is being fetched …'), findsNothing);
      await app.tap(
        find.descendant(
          of: find.byType(AppReplyBar),
          matching: find.text('Try again'),
        ),
      );
      expect(find.textContaining('could not be loaded'), findsNothing);
      expect(
        tester.widget<AppReplyBar>(find.byType(AppReplyBar)).text,
        'the question',
      );
      await app.tap(composer);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(timeline.calls.last, 'send half a thought > ${away.id}');
    });

    testApp('says so when another search has ended its own', (tester) async {
      final slow = Completer<void>();
      final app = await openDraft(
        tester,
        prepare: () => timeline.delay = slow.future,
      );
      expect(find.text('Is being fetched …'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      timeline.older = [];
      content(app).read(timelineProvider('b').notifier).stopSearch();
      slow.complete();
      await app.settle();
      expect(find.text('Is being fetched …'), findsNothing);
      await app.tap(find.text('Send without reference'));
      expect(timeline.calls.last, 'send half a thought');
      expect(find.byType(AppReplyBar), findsNothing);
    });

    testApp('that is edited becomes a new one only when asked', (tester) async {
      final app = await openDraft(
        tester,
        isEdit: true,
        prepare: () => timeline.failure = AccountFailure.unreachable,
      );
      await app.tap(find.text('Make it a new message'));
      expect(find.byType(AppReplyBar), findsNothing);
      // Nothing is sent: what was typed before is in it as well.
      expect(typed(tester), 'before\nhalf a thought');
      expect(timeline.calls.where((c) => c.startsWith('send')), isEmpty);
    });

    testApp('that is nowhere is said to be missing', (tester) async {
      await openDraft(tester, prepare: () => timeline.older = [message('x')]);
      expect(find.textContaining('This message is not here'), findsOneWidget);
      expect(find.byType(AppReplyBar), findsNothing);
      expect(typed(tester), 'half a thought');
    });
  });

  testApp('nothing waits in a chat that has ended', (tester) async {
    final app = await open(
      tester,
      standard()
        ..timelines['b'] = FakeTimeline([
          message('late', sender: anna, delivery: Delivery.sending),
        ]),
    );
    await app.tap(tile('Ben'));
    expect(find.textContaining('Waiting to be sent'), findsOneWidget);
    await app.account.endChat('b');
    await app.settle();
    expect(find.text('late'), findsOneWidget);
    expect(find.textContaining('Waiting to be sent'), findsNothing);
  });

  testApp('a typed reason stays when the dialog is closed', (tester) async {
    final app = await open(tester);
    Future<void> toRemoval() async {
      await app.tap(find.byType(AppTitlePill));
      await app.tap(find.text('People'));
      await app.tap(inDialog(find.text('Ben')).first);
      await app.tap(find.text('Remove'));
    }

    await app.tap(tile('Harz'));
    await toRemoval();
    await tester.enterText(
      inDialog(find.byType(EditableText)),
      'We start again',
    );
    await app.settle();
    for (
      var i = 0;
      i < 4 && find.byType(AppDialog).evaluate().isNotEmpty;
      i++
    ) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
    }
    expect(find.byType(AppDialog), findsNothing);
    await toRemoval();
    expect(inDialog(find.text('We start again')), findsOneWidget);
  });

  testApp('Option writes letters on a Mac', (tester) async {
    final app = await open(tester);
    await app.tap(tile('Ben'));
    await app.tap(composer);
    for (final key in [
      LogicalKeyboardKey.keyN,
      LogicalKeyboardKey.keyU,
      LogicalKeyboardKey.keyG,
      LogicalKeyboardKey.keyL,
    ]) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      // Not taken by the app, so the system writes the character.
      expect(await tester.sendKeyDownEvent(key), isFalse);
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    }
    await app.settle();
    expect(app.account.chats.first.notices, ChatNotices.all);
    expect(app.account.calls, isNot(contains('markUnread b')));
  }, platform: TargetPlatform.macOS);

  testApp('a picture survives a system that covers the app', (tester) async {
    final account = standard();
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..account = account
      ..newAccount = (() => account..isClosed = false)
      ..suspendsInBackground = true;
    final chosen = Completer<Uint8List?>();
    app.picking = chosen.future;
    await app.start(size: phone);
    await app.unlock();
    await openDetails(app, 'Harz');
    await app.tap(find.text('Name, topic and picture'));
    await app.press('Choose picture');
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await app.settle();
    chosen.complete(Uint8List.fromList([1, 2, 3]));
    await app.settle();
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await app.until(() => app.phase is Unlocked);
    await app.settle();
    expect(find.byType(ChatDialog), findsOneWidget);
    expect(account.calls, isNot(contains(startsWith('setPicture'))));
    await app.press('Use picture');
    expect(account.settings['g']!.calls, contains(startsWith('setPicture')));
  }, platform: TargetPlatform.android);

  testApp('nobody is told what was read', (tester) async {
    final app = await open(tester);
    app.account
      ..changeChat('b', unread: 1)
      ..changeChat('g', unread: 1);
    await app.settle();
    await app.tester.tap(tile('Ben'), buttons: kSecondaryButton);
    await app.settle();
    await app.tap(find.text('Mark as read'));
    await app.tap(tile('Harz'));
    final read = app.account.calls.where((c) => c.startsWith('markRead'));
    expect(read, hasLength(2));
    expect(read, everyElement(endsWith('false')));
  });

  testApp('a link asks nobody before a press, whatever arrives', (
    tester,
  ) async {
    final app = await open(tester);
    app.links.value = 'https://matrix.to/#/%23garden:example.org';
    await app.settle();
    expect(find.byType(RoomDialog), findsOneWidget);
    app.account.directory.entries = Entries(
      requests: const [JoinRequest('r', name: 'Choir')],
    );
    await app.settle();
    expect(app.account.directory.calls, isEmpty);
  });
}
