// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Finding people, invitations, groups and what belongs to a chat.
import 'dart:async';
import 'dart:io';

import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/people/contact_dialog.dart';
import 'package:app/src/people/matrix_link_dialog.dart';
import 'package:app/src/people/requests.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

const jonas = '@jonas:example.org';
const fake = '@ben:elsewhere.example';
final garden = RoomLink('#garden:example.org');

void testApp(
  String description,
  WidgetTesterCallback body, {
  TargetPlatform platform = TargetPlatform.linux,
}) => testWidgets(
  description,
  body,
  variant: TargetPlatformVariant.only(platform),
);

Invitation invitation(
  String chatId, {
  Person inviter = const Person(fake, 'Ben'),
  String? name,
  bool isDirect = true,
}) => Invitation(
  chatId: chatId,
  inviter: inviter,
  name: name,
  topic: null,
  isDirect: isDirect,
  isEncrypted: true,
);

ChatPreview preview(ChatEntry entry, {bool isEncrypted = false}) => ChatPreview(
  link: garden,
  entry: entry,
  chatId: '!garden:example.org',
  name: 'Garden',
  topic: 'Tomatoes and more',
  address: '#garden:example.org',
  memberCount: 12,
  isEncrypted: isEncrypted,
);

void main() {
  Future<AppTester> open(
    WidgetTester tester, {
    List<Chat>? chats,
    Map<String, List<Message>> messages = const {},
    void Function(FakeAccount account)? prepare,
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats:
          chats ??
          [
            chat('b', name: 'Ben', contactId: ben, last: message('hello')),
            chat('g', name: 'Harz', people: ['Ben', 'Mira'], isDirect: false),
          ],
      messages: {
        'b': [message('hello')],
        'g': [message('hi all', sender: mira)],
        ...messages,
      },
    );
    prepare?.call(app.account);
    await app.start(size: size);
    await app.unlock();
    return app;
  }

  Future<void> keys(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool alt = false,
    bool control = false,
    bool shift = false,
  }) async {
    final held = [
      if (alt) LogicalKeyboardKey.altLeft,
      if (control) LogicalKeyboardKey.controlLeft,
      if (shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final k in held) {
      await tester.sendKeyDownEvent(k);
    }
    await tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await tester.sendKeyUpEvent(k);
    }
    await tester.pump();
  }

  Finder inDialog(Finder finder) => find
      .descendant(of: find.byType(AppDialog), matching: finder)
      .hitTestable();
  Finder inDialogAll(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);
  Finder field(String label) => find.descendant(
    of: find.widgetWithText(AppTextField, label).hitTestable(),
    matching: find.byType(EditableText),
  );
  Finder tile(String name) => find.widgetWithText(AppConversationTile, name);

  /// The ID of the chat that is shown.
  String? openChat(WidgetTester tester) => tester
      .widgetList<ConversationView>(find.byType(ConversationView))
      .lastOrNull
      ?.chatId;
  Iterable<String> callsOf(AppTester app, String name) =>
      app.account.calls.where((c) => c.startsWith(name));

  Future<AppTester> openNewChat(
    WidgetTester tester, {
    void Function(FakeAccount account)? prepare,
  }) async {
    final app = await open(tester, prepare: prepare);
    await app.tap(find.bySemanticsLabel('New chat').first);
    return app;
  }

  Future<void> search(AppTester app, String words) async {
    await app.tester.enterText(field('Name, Matrix ID or link'), words);
    await app.settle();
  }

  group('finding people', () {
    testApp('by name, always with the full ID', (tester) async {
      final app = await openNewChat(
        tester,
        prepare: (a) =>
            a.directory.people = [person(ben), const Person(fake, 'Ben')],
      );
      await search(app, 'ben');
      // Two with one name: the ID says which is which.
      expect(inDialog(find.textContaining(ben)), findsOneWidget);
      expect(inDialog(find.textContaining(fake)), findsOneWidget);
      expect(inDialog(find.text('You have a chat')), findsOneWidget);
    });

    testApp('opens the chat there is instead of a second one', (tester) async {
      final app = await openNewChat(tester);
      await search(app, ben);
      await app.tap(inDialog(find.text('Ben')));
      expect(find.byType(AppDialog), findsNothing);
      expect(app.account.chats, hasLength(2));
      expect(find.byType(AppComposer), findsOneWidget);
    });

    testApp('waits for a pause before it asks', (tester) async {
      final app = await openNewChat(tester);
      await tester.enterText(field('Name, Matrix ID or link'), 'm');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.enterText(field('Name, Matrix ID or link'), 'mi');
      await app.settle();
      expect(app.account.directory.calls, ['findPeople mi']);
    });

    testApp('says when an ID is not confirmed, and who one is', (tester) async {
      final app = await openNewChat(tester);
      await search(app, '@nobody:example.org');
      expect(find.textContaining('No server confirms'), findsOneWidget);
      await search(app, anna);
      expect(inDialog(find.text('You')), findsOneWidget);
      await search(app, 'nobody');
      expect(find.textContaining('Nobody was found'), findsOneWidget);
      // The own server was asked for exactly that name too.
      expect(
        app.account.directory.calls,
        contains('findPeople @nobody:example.org'),
      );
      app.account.directory.failure = AccountFailure.unreachable;
      await search(app, 'jonas');
      expect(find.textContaining('does not answer'), findsOneWidget);
    });

    testApp('a link to a group asks nobody before a press', (tester) async {
      final app = await openNewChat(
        tester,
        prepare: (a) =>
            a.directory.previews[garden.address] = preview(ChatEntry.open),
      );
      await search(app, garden.address);
      expect(app.account.directory.calls, isEmpty);
      await app.tap(find.text('Look at this group'));
      expect(app.account.directory.calls, isEmpty);
      expect(find.textContaining('Your server will ask'), findsOneWidget);
      await app.press('Look');
      expect(app.account.directory.calls, ['preview ${garden.address}']);
      expect(find.text('Tomatoes and more'), findsOneWidget);
      expect(find.text('Not encrypted'), findsOneWidget);
      await app.press('Join');
      expect(find.byType(AppDialog), findsNothing);
      expect(openChat(tester), '!garden:example.org');
    });
  });

  group('a new group', () {
    Future<AppTester> toForm(WidgetTester tester) async {
      final app = await openNewChat(tester);
      await app.tap(find.text('New group'));
      await tester.enterText(field('Who should be in it?'), 'mira');
      await app.settle();
      await app.tap(inDialog(find.text('Mira')));
      await app.press('Continue');
      return app;
    }

    testApp('is encrypted and only for invited people', (tester) async {
      final app = await toForm(tester);
      await app.press('Create group');
      expect(find.text('Give the group a name.'), findsOneWidget);
      await tester.enterText(field('Name'), 'Skiing');
      await app.press('Create group');
      expect(
        app.account.directory.calls.last,
        'createGroup Skiing invited encrypted $mira',
      );
      expect(find.byType(AppDialog), findsNothing);
      // What was typed is not there next time.
      await app.tap(find.bySemanticsLabel('New chat').first);
      await app.tap(find.text('New group'));
      expect(find.byType(AppPersonChip), findsNothing);
    });

    testApp('for everybody asks about encryption', (tester) async {
      final app = await toForm(tester);
      app.account.directory.takenAddresses.add('garden');
      await tester.enterText(field('Name'), 'Garden');
      await app.tap(find.text('Everybody'));
      expect(find.text('Encrypt the messages?'), findsOneWidget);
      await app.press('Create group');
      expect(
        app.account.directory.calls.where((c) => c.startsWith('createGroup')),
        isEmpty,
      );
      expect(find.text('Choose one of the two.'), findsOneWidget);
      await app.tap(find.text('Do not encrypt'));
      await tester.enterText(field('Address (optional)'), 'garden');
      await app.press('Create group');
      expect(find.textContaining('This address is taken'), findsOneWidget);
      await tester.enterText(field('Address (optional)'), 'plants');
      await tester.pump();
      expect(find.textContaining('#plants:example.org'), findsOneWidget);
      await app.press('Create group');
      expect(
        app.account.directory.calls.last,
        'createGroup Garden everybody open $mira',
      );
    });

    testApp('says who could not be invited', (tester) async {
      final app = await toForm(tester);
      app.account.directory.notInvited[mira] = const AccountException.refused(
        RefusalReason.notFound,
      );
      await tester.enterText(field('Name'), 'Skiing');
      await app.press('Create group');
      expect(find.text('Your group is ready'), findsOneWidget);
      expect(inDialog(find.textContaining(mira)), findsOneWidget);
      await app.press('To the group');
      expect(find.byType(AppDialog), findsNothing);
      expect(app.account.chats.first.name, 'Skiing');
    });
  });

  group('requests', () {
    void two(FakeAccount account) => account.directory.entries = Entries(
      invitations: [
        invitation('i1'),
        invitation('i2', name: 'Choir', isDirect: false),
      ],
    );

    testApp('an invitation shows the full ID and is accepted', (tester) async {
      final app = await open(tester, prepare: two);
      expect(find.textContaining(fake), findsNWidgets(2));
      expect(app.account.directory.calls, isEmpty);
      await app.tap(find.widgetWithText(AppButton, 'Accept').first);
      expect(app.account.directory.calls, ['accept i1']);
      expect(openChat(tester), 'i1');
      expect(find.byType(AppRequest), findsOneWidget);
    });

    testApp('declining offers to ignore the person', (tester) async {
      final app = await open(tester, prepare: two);
      await app.tap(find.widgetWithText(AppButton, 'Decline').first);
      expect(find.text('Invitation declined'), findsOneWidget);
      // The key that undoes other things does not ignore anybody.
      await keys(tester, LogicalKeyboardKey.keyZ, alt: true);
      expect(app.account.ignoredPeople, isEmpty);
      await app.tap(find.text('Ignore person'));
      expect(app.account.ignoredPeople, {fake});
      expect(find.textContaining('You ignore'), findsOneWidget);
      await app.tap(find.text('Undo'));
      expect(app.account.ignoredPeople, isEmpty);
    });

    testApp('decline and ignore from the details', (tester) async {
      final app = await open(tester, prepare: two);
      await app.tap(find.text('Choir'));
      expect(find.byType(InvitationDialog), findsOneWidget);
      await app.tap(inDialog(find.text('Decline and ignore')));
      expect(app.account.directory.calls, ['decline i2 true']);
      expect(app.account.ignoredPeople, {fake});
      expect(find.byType(AppRequest), findsNothing);
    });

    testApp('a failure stays at its request', (tester) async {
      final app = await open(tester, prepare: two);
      app.account.directory.failure = AccountFailure.unreachable;
      await app.tap(find.widgetWithText(AppButton, 'Accept').first);
      expect(
        find.descendant(
          of: find.byType(AppRequest).first,
          matching: find.textContaining('does not answer'),
        ),
        findsOneWidget,
      );
    });

    testApp('many do not push the chats away', (tester) async {
      final app = await open(
        tester,
        prepare: (a) => a.directory.entries = Entries(
          invitations: [for (var i = 0; i < 40; i++) invitation('i$i')],
        ),
      );
      expect(find.byType(AppRequest), findsNWidgets(2));
      expect(tile('Harz').hitTestable(), findsOneWidget);
      await app.tap(find.text('Show 38 more'));
      // The others stand by themselves, and step by step.
      expect(find.byType(RequestsDialog), findsOneWidget);
      expect(inDialogAll(find.byType(AppRequest)), findsNWidgets(20));
      await app.press('Show 20 more');
      expect(inDialogAll(find.byType(AppRequest)), findsNWidgets(40));
    });

    testApp('a removal and a refusal can be put away', (tester) async {
      final app = await open(
        tester,
        prepare: (a) => a.directory.entries = Entries(
          requests: const [JoinRequest('r', name: 'Choir')],
          endings: [
            ChatEnding(
              chatId: 'x',
              kind: EndingKind.removed,
              name: 'Old club',
              by: person(mira),
              reason: 'moved away',
              time: DateTime(2030),
            ),
          ],
        ),
      );
      expect(find.textContaining('removed you'), findsOneWidget);
      expect(find.textContaining('moved away'), findsOneWidget);
      await app.press('Got it');
      expect(app.account.directory.calls, ['dismissEnding x']);
      await app.press('Withdraw request');
      expect(find.byType(AppRequest), findsNothing);
    });
  });

  group('joining', () {
    Future<AppTester> openLink(WidgetTester tester, ChatEntry entry) async {
      final app = await open(
        tester,
        messages: {
          'b': [message('see https://matrix.to/#/%23garden:example.org')],
        },
        prepare: (a) => a.directory.previews[garden.address] = preview(entry),
      );
      await app.tap(tile('Ben'));
      final bubble = find.byWidgetPredicate(
        (w) => w is AppBubble && w.links.isNotEmpty,
      );
      tester.widget<AppBubble>(bubble).links.single.onPressed();
      await app.settle();
      expect(find.byType(RoomDialog), findsOneWidget);
      expect(app.opened, isEmpty);
      return app;
    }

    testApp('asks with a reason and can take that back', (tester) async {
      final app = await openLink(tester, ChatEntry.ask);
      await app.press('Look');
      await tester.enterText(field('Say something (optional)'), 'I am Anna');
      await app.press('Ask to join');
      expect(
        app.account.directory.calls,
        contains('askToJoin ${garden.address} I am Anna'),
      );
      expect(find.text('You have asked'), findsOneWidget);
      await app.tap(inDialog(find.text('Withdraw request')));
      expect(app.account.directory.entries.requests, isEmpty);
      expect(find.text('Ask to join'), findsOneWidget);
    });

    testApp('says why there is no way in', (tester) async {
      final app = await openLink(tester, ChatEntry.invitationNeeded);
      await app.press('Look');
      expect(find.text('Only for invited people'), findsOneWidget);
      expect(inDialog(find.byType(AppButton)), findsNothing);
    });

    testApp('a link to a message of a known chat goes there', (tester) async {
      final app = await open(
        tester,
        chats: [
          chat('b', name: 'Ben', contactId: ben),
          chat('!g:example.org', name: 'Harz', isDirect: false),
        ],
        messages: {
          '!g:example.org': [message('here it is')],
        },
      );
      final id =
          app.account.timelines['!g:example.org']!.state.messages.first.id;
      app.links.value = 'https://matrix.to/#/!g:example.org/$id';
      await app.settle();
      expect(find.byType(AppDialog), findsNothing);
      expect(find.text('here it is'), findsOneWidget);
    });

    testApp('a link from another app waits for the lock', (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.account = FakeAccount();
      app.links.value = 'https://matrix.to/#/%23garden:example.org';
      await app.start();
      expect(find.byType(RoomDialog), findsNothing);
      await app.unlock();
      expect(find.byType(RoomDialog), findsOneWidget);
      expect(app.account.directory.calls, isEmpty);
      expect(app.links.value, isNull);
    });
  });

  group('quick actions', () {
    Finder inTile(String name, Finder finder) =>
        find.descendant(of: tile(name), matching: finder);

    Future<void> drag(WidgetTester tester, Finder finder, double by) async {
      final finger = await tester.startGesture(tester.getCenter(finder));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(Offset(by / 10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Held still, so that it is no flick.
      await tester.pump(const Duration(milliseconds: 200));
      await finger.up();
    }

    testApp('swipe one way to read, the other to mute, and undo', (
      tester,
    ) async {
      final app = await open(tester, size: phone);
      await drag(tester, tile('Harz'), 60);
      await app.settle();
      expect(callsOf(app, 'mark'), isEmpty);

      await drag(tester, tile('Harz'), 140);
      await app.settle();
      expect(app.account.chats.last.isMarkedUnread, isTrue);
      expect(find.text('Marked as unread'), findsOneWidget);
      await app.tap(find.text('Undo'));
      expect(app.account.chats.last.isMarkedUnread, isFalse);

      await drag(tester, tile('Harz'), -140);
      await app.settle();
      expect(app.account.chats.last.notices, ChatNotices.none);
      await app.tap(find.text('Undo'));
      expect(app.account.chats.last.notices, ChatNotices.all);
      // None of it opened the chat.
      expect(openChat(tester), isNull);
    }, platform: TargetPlatform.iOS);

    testApp('undo brings back what was set before', (tester) async {
      final app = await open(
        tester,
        chats: [chat('b', name: 'Ben', notices: ChatNotices.mentions)],
      );
      await app.tap(tile('Ben'));
      await keys(tester, LogicalKeyboardKey.keyN, alt: true);
      await app.settle();
      expect(app.account.chats.single.notices, ChatNotices.none);
      await keys(tester, LogicalKeyboardKey.keyZ, alt: true);
      await app.settle();
      expect(app.account.chats.single.notices, ChatNotices.mentions);
    });

    testApp('right click opens a menu', (tester) async {
      final app = await open(tester);
      await tester.tap(tile('Harz'), buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('Mute'));
      expect(app.account.chats.last.notices, ChatNotices.none);
      await tester.tap(tile('Harz'), buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('About this chat'));
      expect(find.byType(ChatDialog), findsOneWidget);
    });

    testApp('keys act on the chat with the keyboard, then on the open one', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(tile('Ben'));
      Focus.of(tester.element(inTile('Harz', find.byType(AnimatedContainer))))
          .requestFocus();
      await app.settle();
      await keys(tester, LogicalKeyboardKey.keyU, alt: true);
      await app.settle();
      expect(app.account.chats.last.isMarkedUnread, isTrue);
      expect(openChat(tester), 'b');
      await keys(tester, LogicalKeyboardKey.keyI, alt: true);
      await tester.pump();
      await keys(tester, LogicalKeyboardKey.keyU, alt: true);
      await app.settle();
      expect(app.account.chats.first.isMarkedUnread, isTrue);
      // It stays open, and is not read again before somebody comes back.
      expect(openChat(tester), 'b');
      app.account.timelines['b']!.receive(message('more'));
      await app.settle();
      expect(app.account.chats.first.isMarkedUnread, isTrue);
      await app.tap(tile('Harz'));
      expect(app.account.chats.first.isMarkedUnread, isTrue);
      await app.tap(tile('Ben'));
      expect(app.account.chats.first.isMarkedUnread, isFalse);
    });

    testApp('a failure is said and leaves the chat open', (tester) async {
      final app = await open(tester);
      await app.tap(tile('Ben'));
      app.account.failure = AccountFailure.unreachable;
      await keys(tester, LogicalKeyboardKey.keyU, alt: true);
      await app.settle();
      expect(find.textContaining('does not answer'), findsOneWidget);
      expect(openChat(tester), 'b');
    });
  });

  group('details of a chat', () {
    Future<AppTester> openDetails(
      WidgetTester tester, {
      String name = 'Harz',
      void Function(FakeSettings settings)? prepare,
    }) async {
      final app = await open(
        tester,
        prepare: (a) {
          for (final chat in a.chats) {
            final settings = a.settings[chat.id] = FakeSettings(a, chat);
            prepare?.call(settings);
          }
        },
      );
      await app.tap(tile(name));
      await app.tap(find.byType(AppTitlePill));
      expect(find.byType(ChatDialog), findsOneWidget);
      return app;
    }

    FakeSettings settingsOf(AppTester app, String id) =>
        app.account.settings[id]!;

    testApp('shows only what one may do', (tester) async {
      final app = await openDetails(
        tester,
        prepare: (s) => s.state = ChatSettingsState(
          name: 'Harz',
          isEncrypted: true,
          access: ChatAccess.invited,
          members: s.state.members,
          memberCount: 2,
        ),
      );
      expect(inDialog(find.text('Encrypted')), findsOneWidget);
      expect(find.text('Invite people'), findsNothing);
      expect(find.text('Name, topic and picture'), findsNothing);
      // Shown, but no way to change it.
      expect(find.text('Who can join'), findsOneWidget);
      expect(
        tester
            .widget<AppRow>(find.widgetWithText(AppRow, 'Who can join'))
            .onPressed,
        isNull,
      );
      expect(find.text('Leave'), findsOneWidget);
      // A role does not say that somebody is who they claim to be.
      final others = [FakeSettings.member(mira, role: ChatRole.admin)];
      settingsOf(app, 'g').others = others;
      await app.settle();
      await app.tap(find.text('People'));
      await app.tap(inDialog(find.text('Mira')));
      expect(
        tester.widget<AppRow>(find.widgetWithText(AppRow, 'Role')).icon,
        AppIcons.shieldOpen,
      );
    });

    testApp('people: a role, a removal, a ban and a request', (tester) async {
      final app = await openDetails(
        tester,
        prepare: (s) => s.others = [
          FakeSettings.member(mira),
          FakeSettings.member(jonas, state: MemberState.asking, reason: 'hi'),
          FakeSettings.member(fake, state: MemberState.banned),
        ],
      );
      final settings = settingsOf(app, 'g');
      await app.tap(find.text('People'));
      expect(settings.calls, contains('loadMembers'));
      expect(find.text('Ask to join'), findsOneWidget);
      // The two called Ben are told apart.
      expect(inDialog(find.textContaining(fake)), findsOneWidget);
      expect(inDialog(find.textContaining(ben)), findsOneWidget);
      await app.tap(find.text('Let in'));
      expect(settings.calls, contains('invite $jonas'));

      await app.tap(inDialog(find.text('Mira')));
      await app.tap(find.text('Administration'));
      expect(
        find.textContaining('may not be able to take this'),
        findsOneWidget,
      );
      expect(settings.calls, isNot(contains('setRole $mira admin')));
      await app.tap(find.text('Moderation'));
      await app.press('Change role');
      expect(settings.calls, contains('setRole $mira moderator'));

      await app.tap(inDialog(find.text('Ban')));
      await tester.enterText(field('Reason (optional)'), 'spam');
      await app.press('Ban');
      expect(settings.calls, contains('ban $mira spam'));
      // Back in the list.
      expect(inDialog(find.text('Mira')), findsOneWidget);
    });

    testApp('name and topic, and a failure keeps what was typed', (
      tester,
    ) async {
      final app = await openDetails(tester);
      final settings = settingsOf(app, 'g');
      await app.tap(find.text('Name, topic and picture'));
      await tester.enterText(field('Name'), 'Harz 2031');
      settings.failure = AccountFailure.unreachable;
      await app.press('Save');
      expect(find.textContaining('does not answer'), findsOneWidget);
      expect(find.text('Harz 2031'), findsOneWidget);
      await app.press('Save');
      expect(settings.calls.last, 'setName Harz 2031');
      expect(app.account.chats.last.name, 'Harz 2031');
      expect(find.text('Leave'), findsOneWidget);
    });

    testApp('a picture is chosen, shown and removed', (tester) async {
      final app = await openDetails(tester);
      final settings = settingsOf(app, 'g');
      await app.tap(find.text('Name, topic and picture'));
      // Nobody chose one.
      await app.press('Choose picture');
      expect(settings.calls, isNot(contains(startsWith('setPicture'))));
      final file = app.picked = File('linux/icons/app-256.png')
          .readAsBytesSync();
      await app.press('Choose picture');
      expect(settings.calls, contains('setPicture ${file.length}'));
      Iterable<AppAvatar> pictures() => tester
          .widgetList<AppAvatar>(inDialog(find.byType(AppAvatar)))
          .where((avatar) => avatar.image != null);
      await app.until(() => pictures().isNotEmpty);
      // What came from the server is never decoded as it is.
      expect((pictures().first.image! as MemoryImage).bytes, isNot(file));
      await app.press('Remove');
      expect(settings.calls.last, 'setPicture null');
      expect(pictures(), isEmpty);
    });

    testApp('who may join, and encryption only after a question', (
      tester,
    ) async {
      final app = await open(
        tester,
        chats: [chat('g', name: 'Harz', isDirect: false, isEncrypted: false)],
      );
      await app.tap(tile('Harz'));
      await app.tap(find.byType(AppTitlePill));
      final settings = settingsOf(app, 'g');
      await app.tap(find.text('Who can join'));
      await app.tap(find.text('Invited people and those who ask'));
      expect(settings.calls, isNot(contains(startsWith('setAccess'))));
      await app.press('Save');
      expect(settings.calls, contains('setAccess askOrInvited'));
      await app.tap(inDialog(find.text('Not encrypted')));
      expect(settings.calls, isNot(contains('turnOnEncryption')));
      await app.press('Turn on encryption');
      expect(settings.calls, contains('turnOnEncryption'));
      expect(app.account.chats.single.isEncrypted, isTrue);
    });

    testApp('leaving warns the only one who can manage it', (tester) async {
      final app = await openDetails(tester);
      await app.tap(find.text('Leave'));
      expect(find.textContaining('Nobody else can manage'), findsOneWidget);
      expect(callsOf(app, 'leave'), isEmpty);
      await app.press('Leave');
      expect(callsOf(app, 'leave'), ['leave g']);
      expect(find.byType(AppDialog), findsNothing);
      expect(openChat(tester), isNull);
    });

    testApp('says so when the user is out meanwhile', (tester) async {
      final app = await openDetails(tester);
      await settingsOf(app, 'g').end();
      await app.settle();
      expect(find.text('You are no longer in this chat.'), findsOneWidget);
    });

    testApp('a link to share, with what it is good for', (tester) async {
      final app = await openDetails(tester);
      await app.tap(find.text('Link to this group'));
      expect(find.textContaining('https://matrix.to/#/g?via='), findsOneWidget);
      expect(find.textContaining('people you have invited'), findsOneWidget);
      expect(app.account.directory.calls, ['linkTo g null']);
    });

    testApp('inviting leaves out who is there already', (tester) async {
      final app = await openDetails(tester);
      await app.tap(find.text('Invite people'));
      await tester.enterText(field('Who should be in it?'), 'example.org');
      await app.settle();
      await app.tap(inDialog(find.text('Ben')));
      expect(settingsOf(app, 'g').calls, isEmpty);
      await app.tap(inDialog(find.text('Mira')));
      expect(settingsOf(app, 'g').calls, isEmpty, reason: 'only chosen');
      await app.press('Invite');
      expect(settingsOf(app, 'g').calls, ['invite $mira']);
      expect(find.textContaining('is invited'), findsOneWidget);
    });

    testApp('settings are closed again', (tester) async {
      final app = await openDetails(tester);
      expect(settingsOf(app, 'g').closes, 0);
      await keys(tester, LogicalKeyboardKey.escape);
      await app.settle();
      expect(settingsOf(app, 'g').closes, 1);
    });
  });

  group('ignored people', () {
    testApp('are listed, and it can be ended', (tester) async {
      final app = await open(
        tester,
        prepare: (a) => a.ignoredPeople = {ben, fake},
      );
      await keys(tester, LogicalKeyboardKey.keyI, alt: true, shift: true);
      await app.settle();
      expect(find.byType(IgnoredDialog), findsOneWidget);
      await app.tap(find.text('Stop ignoring').first);
      expect(app.account.ignoredPeople, {ben});
    });

    testApp('a chat with one says why it is silent', (tester) async {
      final app = await open(tester, prepare: (a) => a.ignoredPeople = {ben});
      await app.tap(tile('Ben'));
      expect(find.textContaining('You ignore this person'), findsOneWidget);
      await app.press('Stop ignoring');
      expect(app.account.ignoredPeople, isEmpty);
    });
  });

  testApp('two people with one name are told apart', (tester) async {
    final app = await open(
      tester,
      chats: [
        chat('b', name: 'Ben', contactId: ben),
        // Differs by something nobody sees.
        chat('f', name: 'Ben\u200B', contactId: fake),
        chat('m', name: 'Mira', contactId: mira),
      ],
    );
    expect(find.textContaining(ben), findsOneWidget);
    expect(find.textContaining(fake), findsOneWidget);
    expect(find.textContaining(mira), findsNothing);
    await app.tap(find.textContaining(fake));
    expect(
      find.descendant(
        of: find.byType(AppTitlePill),
        matching: find.textContaining(fake),
      ),
      findsOneWidget,
    );
  });

  testApp('an answer that comes too late is not shown', (tester) async {
    final app = await openNewChat(tester);
    final wait = Completer<void>();
    app.account.directory.delay = wait.future;
    await search(app, 'mira');
    app.account.directory.delay = Future.value();
    await search(app, 'nobody');
    wait.complete();
    await app.settle();
    expect(find.textContaining('Nobody was found'), findsOneWidget);
    expect(inDialog(find.text('Mira')), findsNothing);
  });
}
