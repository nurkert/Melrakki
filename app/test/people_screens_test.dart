// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Everything around people and rooms, in the looks of screens_test.dart, which
// also says how to see the pictures.
import 'package:app/src/people/requests.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _garden = '#garden:example.org';
final _link = RoomLink(_garden);
const _lena = Person('@lena.fischer:example.org', 'Lena Fischer');
const _otherBen = Person('@ben:elsewhere.example', 'Ben');

FakeAccount _account() {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int days) => noon.subtract(Duration(days: days));
  final account = FakeAccount(
    chats: [
      chat(
        'b',
        name: 'Ben',
        contactId: ben,
        unread: 2,
        last: message('See you at the station', time: at(0)),
      ),
      chat(
        'g',
        name: 'Harz in January',
        people: ['Ben', 'Mira', 'Jonas'],
        isDirect: false,
        notices: ChatNotices.none,
        unread: 5,
        last: message('I bring the big pan', sender: mira, time: at(1)),
      ),
      chat(
        'b2',
        name: 'Ben',
        contactId: _otherBen.id,
        last: message('Hello', sender: _otherBen.id, time: at(3)),
      ),
      chat(
        'm',
        name: 'Mira',
        people: ['Mira'],
        contactId: mira,
        isMarkedUnread: true,
        last: message('Thank you!', sender: mira, time: at(4)),
      ),
    ],
    messages: {
      'b': [message('See you at the station', time: at(0))],
      'g': [message('I bring the big pan', sender: mira, time: at(1))],
    },
  );
  account.directory
    ..people = [
      _lena,
      const Person('@lena:other.example', 'Lena'),
      const Person('@helena.k:example.org', 'Helena Krüger'),
      person(ben),
      person(mira),
    ]
    ..previews[_garden] = ChatPreview(
      link: _link,
      entry: ChatEntry.ask,
      chatId: '!garden:example.org',
      name: 'Community garden',
      topic: 'Who waters when, seedlings to give away, and the summer party.',
      address: _garden,
      memberCount: 38,
      isEncrypted: false,
    );
  final group = account.chats[1];
  final settings = account.settings['g'] = FakeSettings(account, group);
  settings
    ..state = ChatSettingsState(
      name: group.name,
      topic: 'Hut from the 9th to the 12th. Snow chains!',
      isEncrypted: true,
      access: ChatAccess.askOrInvited,
      history: ChatHistory.sinceInvited,
      role: ChatRole.admin,
      memberCount: 4,
      members: [
        FakeSettings.member(anna, role: ChatRole.admin, isMe: true),
        FakeSettings.member(ben, role: ChatRole.moderator),
        FakeSettings.member(mira),
      ],
      rights: settings.state.rights,
    )
    ..others = [
      FakeSettings.member(
        '@jonas:example.org',
        state: MemberState.asking,
        reason: 'Mira told me about it',
      ),
      FakeSettings.member('@ben:elsewhere.example'),
      FakeSettings.member('@tom:example.org', state: MemberState.invited),
    ];
  return account;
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
    return app;
  }

  Future<void> type(AppTester app, String label, String text) async {
    await app.tester.enterText(
      find.descendant(
        of: find.widgetWithText(AppTextField, label),
        matching: find.byType(EditableText),
      ),
      text,
    );
    await app.settle();
  }

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AppDialog), matching: finder);

  testWidgets('list ${look.name}', (tester) async {
    final app = await open(
      tester,
      prepare: (a) => a.directory.entries = Entries(
        invitations: [
          const Invitation(
            chatId: 'i1',
            inviter: _lena,
            name: null,
            topic: null,
            isDirect: true,
            isEncrypted: true,
          ),
          const Invitation(
            chatId: 'i2',
            inviter: Person('@choir.lead:other.example', 'Oskar'),
            name: 'Choir on Tuesdays',
            topic: 'Notes and dates',
            isDirect: false,
            isEncrypted: true,
          ),
        ],
        requests: const [JoinRequest('r', name: 'Community garden')],
        endings: [
          ChatEnding(
            chatId: 'x',
            kind: EndingKind.removed,
            name: 'Old football team',
            by: person(mira),
            reason: 'We start again with a new group',
            time: DateTime(2030),
          ),
        ],
      ),
    );
    await app.picture('list ${look.name}');
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await app.settle();
    await app.tap(find.text(t('Show 2 more', '2 weitere zeigen')));
    await app.picture('list all ${look.name}');
    final all = find.byType(RequestsDialog);
    final choir = find.descendant(
      of: all,
      matching: find.text('Choir on Tuesdays'),
    );
    await tester.ensureVisible(choir);
    await app.settle();
    await app.tap(choir);
    expect(find.byType(InvitationDialog), findsOneWidget);
    await app.picture('invitation ${look.name}');
  }, variant: platform);

  testWidgets('quick actions ${look.name}', (tester) async {
    final app = await open(tester);
    final tile = find.widgetWithText(AppConversationTile, 'Mira');
    await app.picture('chats ${look.name}');
    if (isDesktop) {
      await tester.tap(tile, buttons: kSecondaryButton);
    } else {
      final finger = await tester.startGesture(tester.getCenter(tile));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(-9.6, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await app.picture('swipe ${look.name}');
      await finger.up();
      await app.settle();
      await app.picture('muted ${look.name}');
      await tester.longPress(tile);
    }
    await app.settle();
    await app.picture('chat menu ${look.name}');
  }, variant: platform);

  testWidgets('new chat ${look.name}', (tester) async {
    final app = await open(tester);
    await app.tap(
      find
          .bySemanticsLabel(t('New chat', 'Neue Unterhaltung'))
          .hitTestable()
          .first,
    );
    await app.picture('new chat ${look.name}');
    final label = t('Name, Matrix ID or link', 'Name, Matrix-ID oder Link');
    await type(app, label, 'lena');
    await app.picture('found ${look.name}');
    await type(app, label, '@lena.fisher:example.org');
    await app.picture('unconfirmed ${look.name}');
    await type(app, label, 'xenia');
    await app.picture('nobody ${look.name}');
    await type(app, label, '');
    await app.tap(find.text(t('New group', 'Neue Gruppe')));
    await type(
      app,
      t('Who should be in it?', 'Wer soll dabei sein?'),
      'example',
    );
    for (final name in ['Lena Fischer', 'Mira']) {
      await app.tap(inDialog(find.text(name)).last);
    }
    await app.picture('group people ${look.name}');
    await app.press(t('Continue', 'Weiter'));
    await type(app, 'Name', t('Garden friends', 'Gartenfreunde'));
    await app.picture('group ${look.name}');
    await app.tap(inDialog(find.text(t('Everybody', 'Alle'))));
    // A row that is cut off by the edge is smaller than a finger there, which
    // says nothing about it. One that is too small never passes.
    for (var i = 0; !isDesktop && i < 12; i++) {
      if ((await iOSTapTargetGuideline.evaluate(tester)).passed) break;
      await tester.drag(
        inDialog(find.byType(SingleChildScrollView)).last,
        const Offset(0, 30),
        touchSlopY: 0,
      );
      await app.settle();
    }
    await app.picture('group for all ${look.name}');
  }, variant: platform);

  testWidgets('room ${look.name}', (tester) async {
    final app = await open(tester);
    app.links.value = 'https://matrix.to/#/%23garden:example.org';
    await app.settle();
    await app.picture('room before ${look.name}');
    await app.press(t('Look', 'Ansehen'));
    await app.picture('room ${look.name}');
    await app.press(t('Ask to join', 'Beitritt anfragen'));
    await app.picture('room asked ${look.name}');
  }, variant: platform);

  testWidgets('details ${look.name}', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('Harz in January'));
    await app.tap(find.byType(AppTitlePill));
    await app.picture('details ${look.name}');
    Future<void> back() =>
        app.tap(find.bySemanticsLabel(t('Back', 'Zurück')).hitTestable().last);
    await app.tap(inDialog(find.text(t('People', 'Leute'))));
    await app.picture('members ${look.name}');
    await app.tap(inDialog(find.text('Mira')));
    await app.picture('member ${look.name}');
    await app.tap(inDialog(find.text(t('Remove', 'Entfernen'))));
    await app.picture('remove ${look.name}');
    await back();
    await back();
    await back();
    await app.tap(
      find.text(t('Name, topic and picture', 'Name, Thema und Bild')),
    );
    await app.picture('edit ${look.name}');
    await back();
    await app.tap(find.text(t('Who can join', 'Wer beitreten kann')));
    await app.picture('access ${look.name}');
    await back();
    await app.tap(find.text(t('Link to this group', 'Link zu dieser Gruppe')));
    await app.picture('link ${look.name}');
    await back();
    await app.tap(inDialog(find.text(t('Leave', 'Verlassen'))));
    await app.picture('leave ${look.name}');
  }, variant: platform);

  testWidgets('what waits ${look.name}', (tester) async {
    final app = await open(tester);
    await app.tap(find.text('Harz in January'));
    await tester.enterText(
      find.descendant(
        of: find.byType(AppComposer),
        matching: find.byType(EditableText),
      ),
      'Who has the key to the hut?',
    );
    await app.settle();
    await app.tap(find.byType(AppTitlePill));
    final settings = app.account.settings.values.last;
    Future<void> back() =>
        app.tap(find.bySemanticsLabel(t('Back', 'Zurück')).hitTestable().last);

    // Somebody else changes the same while it is being typed.
    await app.tap(
      find.text(t('Name, topic and picture', 'Name, Thema und Bild')),
    );
    await type(app, t('Topic', 'Thema'), 'Skis are in the cellar');
    await settings.setTopic('Snow chains are in the car');
    await app.settle();
    await app.picture('edit changed ${look.name}');
    await back();

    await app.tap(find.text(t('Invite people', 'Leute einladen')));
    await type(
      app,
      t('Who should be in it?', 'Wer soll dabei sein?'),
      '@jonas:example.org',
    );
    await app.tap(inDialog(find.textContaining('@jonas')).hitTestable().last);
    await app.picture('invite ${look.name}');
    settings.failure = AccountFailure.refused;
    await app.press(t('Invite', 'Einladen'));
    await app.picture('invite failed ${look.name}');
    await back();

    settings.failure = AccountFailure.unreachable;
    await app.tap(inDialog(find.text(t('Leave', 'Verlassen'))));
    await app.picture('leave unchecked ${look.name}');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    if (find.byType(AppDialog).evaluate().isNotEmpty) {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
    }
    if (isDesktop) {
      await app.tap(find.text('Mira').first);
    } else {
      await back();
    }
    expect(find.textContaining('Who has the key'), findsOneWidget);
    await app.picture('draft ${look.name}');
  }, variant: platform);

  testWidgets('ignored ${look.name}', (tester) async {
    final app = await open(tester, prepare: (a) => a.ignoredPeople = {ben});
    await app.tap(find.text('Ben').first);
    await app.picture('ignored ${look.name}');
  }, variant: platform);
}
