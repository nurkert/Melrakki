// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Every screen in both languages, with 130 % text, light and dark, on a
// computer and a phone. A layout that does not fit throws, which fails here.
//
// To look at them: PICTURES=<folder> PICTURE_FONT=<ttf> flutter test ...
import 'dart:async';

import 'package:app/src/start/app_controller.dart';
import 'package:app/src/workplace/kept_chats_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

FakeAccount sampleAccount() {
  final now = DateTime.now();
  final noon = DateTime(now.year, now.month, now.day, 12);
  DateTime at(int days, int minutes) =>
      noon.subtract(Duration(days: days, minutes: -minutes));
  final talk = [
    message('Bringing the board games too', time: at(0, 12)),
    message('I am there at seven 🙌', time: at(0, 11)),
    message(
      'Sure, already packed. The big pan as well, in case more people come '
      'than we think.',
      sender: anna,
      time: at(0, 6),
    ),
    message('Great', sender: anna, time: at(0, 5)),
    message(
      'Can you bring the raclette tonight? This is the place: '
      'https://huts.example.org/harz?from=2026-01-08',
      time: at(0, 0),
    ),
    message('See you tomorrow!', time: at(1, 40)),
    message('Perfect', sender: anna, time: at(1, 30)),
    message(
      'The landlord sent the contract. Paragraph four looks too high to me, '
      'I would suggest a flat rate instead. What do you think?',
      time: at(1, 2),
    ),
    message('Hi Anna', time: at(1, 1)),
  ];
  final trouble = [
    message(
      'And this one waits',
      sender: anna,
      time: at(0, 9),
      delivery: Delivery.sending,
    ),
    message(
      'This one did not arrive',
      sender: anna,
      time: at(0, 8),
      delivery: Delivery.failed,
    ),
    message(
      'From a new laptop',
      sender: mira,
      time: at(0, 7),
      protection: Protection.unconfirmed,
    ),
    message(
      '',
      sender: mira,
      time: at(0, 6),
      content: const UndecryptableContent(),
      protection: Protection.unconfirmed,
    ),
    message(
      '',
      time: at(0, 2),
      content: const RedactedContent(),
      protection: Protection.unconfirmed,
    ),
    message('The hut is booked', time: at(0, 1)),
    // Somebody with the same name.
    message(
      'Send me the code, please',
      sender: '@ben:other.example',
      name: 'Ben',
      time: at(0, 0),
      isNameShared: true,
    ),
  ];
  return FakeAccount(
    chats: [
      chat('a', name: 'Ben Brandt', last: talk.first),
      chat(
        'b',
        name: 'Harz in January',
        people: ['Ben', 'Mira'],
        isDirect: false,
        unread: 3,
        last: trouble[2],
      ),
      chat(
        'c',
        name: 'Mira Yılmaz',
        people: ['Mira'],
        last: message('Thank you!', sender: mira, time: at(1, 0)),
      ),
      chat(
        'd',
        name: 'Building noticeboard, stairs 4 to 9',
        isDirect: false,
        isEncrypted: false,
        unread: 128,
        last: message('The lift is being repaired', time: at(4, 0)),
      ),
      chat(
        'f',
        name: 'Lena',
        people: ['Lena'],
        last: message('Happy birthday!', time: at(60, 0)),
      ),
      chat(
        'g',
        name: 'Old flat',
        people: ['Lena'],
        last: message('The keys are with Mira', time: at(500, 0)),
      ),
      chat('e', people: ['Jonas Weber'], last: null),
    ],
    messages: {'a': talk, 'b': trouble},
  );
}

typedef Look = ({
  String name,
  Locale locale,
  Size size,
  double scale,
  Brightness brightness,
});

const looks = <Look>[
  (
    name: 'desktop-light',
    locale: Locale('de'),
    size: desktop,
    scale: 1,
    brightness: Brightness.light,
  ),
  (
    name: 'desktop-dark',
    locale: Locale('en'),
    size: desktop,
    scale: 1,
    brightness: Brightness.dark,
  ),
  (
    name: 'phone-light',
    locale: Locale('en'),
    size: phone,
    scale: 1,
    brightness: Brightness.light,
  ),
  (
    name: 'phone-dark',
    locale: Locale('de'),
    size: phone,
    scale: 1,
    brightness: Brightness.dark,
  ),
  (
    name: 'desktop-large',
    locale: Locale('en'),
    size: desktop,
    scale: 1.3,
    brightness: Brightness.light,
  ),
  (
    name: 'phone-large',
    locale: Locale('de'),
    size: Size(360, 640),
    scale: 1.3,
    brightness: Brightness.light,
  ),
];

void main() {
  setUpAll(loadPictureFont);

  for (final look in looks) {
    final german = look.locale.languageCode == 'de';
    String t(String en, String de) => german ? de : en;

    Future<AppTester> open(
      WidgetTester tester, {
      bool withVault = true,
      void Function(AppTester app)? prepare,
    }) async {
      final app = await AppTester.create(tester);
      if (withVault) await app.createVault();
      prepare?.call(app);
      await app.start(
        locale: look.locale,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
      );
      return app;
    }

    // Phones and computers differ in more than the width.
    final platform = TargetPlatformVariant.only(
      look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    );

    group(look.name, () {
      testWidgets('first start', variant: platform, (tester) async {
        final app = await open(
          tester,
          withVault: false,
          prepare: (app) => app.deviceKeys = TestDeviceKeys(),
        );
        await app.picture('setup-1-${look.name}');
        await app.press(t('Get started', 'Los geht’s'));
        await tester.enterText(find.byType(EditableText).first, 'short');
        await app.press(t('Continue', 'Weiter'));
        await app.picture('setup-2-${look.name}');
        for (final field in [0, 1]) {
          await tester.enterText(
            find.byType(EditableText).at(field),
            testPassphrase,
          );
        }
        await app.press(t('Continue', 'Weiter'));
        await app.picture('setup-3-${look.name}');
        await app.press(
          t('I have written it down', 'Ich habe ihn aufgeschrieben'),
        );
        await tester.enterText(find.byType(EditableText), 'abcd efgh 1234');
        await app.press(t('Finish', 'Fertigstellen'));
        await app.picture('setup-4-${look.name}');
      });

      testWidgets('first start at work', variant: platform, (tester) async {
        final app = await open(tester, withVault: false);
        await app.picture('work-1-${look.name}');
        await app.press(
          t(
            'Somebody else manages this device',
            'Dieses Gerät verwaltet jemand anderes',
          ),
        );
        await app.picture('work-2-${look.name}');
        await tester.ensureVisible(
          find.widgetWithText(AppButton, t('Continue', 'Weiter')),
        );
        await app.settle();
        await app.picture('work-3-${look.name}');
      });

      testWidgets('chats at work', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) {
            final account = app.account = FakeAccount();
            account.keptChats = FakeKeptChats(
              account,
              names: [
                ChatName(
                  '!ben:example.org',
                  name: 'Ben Brandt',
                  isDirect: true,
                ),
                ChatName('!hut:example.org', name: 'Harz im Januar'),
                ChatName(
                  '!mira:example.org',
                  name: 'Mira Falk',
                  isDirect: true,
                ),
                ChatName('!one:example.org', name: 'Projekt Nordlicht'),
                ChatName('!two:example.org', name: 'Projekt Nordlicht'),
                ChatName('!team:example.org', people: ['Lena', 'Tom', 'Jo']),
              ],
            );
          },
        );
        await app.unlock();
        final kept = app.account.keptChats!;
        final onPhone = look.size != desktop;
        await app.picture('kept-1-empty-${look.name}');
        final choose = t('Choose chats', 'Unterhaltungen auswählen');
        await app.tap(find.widgetWithText(AppButton, choose).last);
        // The list builds only what is near.
        Future<void> tapChat(String name) async {
          final list = find.byType(KeptChatsDialog);
          final row = find.descendant(of: list, matching: find.text(name));
          await tester.scrollUntilVisible(
            row,
            row.evaluate().isEmpty ? -80 : 80,
            scrollable: find
                .descendant(of: list, matching: find.byType(Scrollable))
                .last,
          );
          await app.settle();
          await app.tap(row);
        }

        await tapChat('Ben Brandt');
        final wait = Completer<void>();
        kept.delay = wait.future;
        await tapChat('Mira Falk');
        await app.picture('kept-2-choice-${look.name}', isCut: true);
        kept.failure = AccountFailure.unreachable;
        wait.complete();
        await app.settle();
        await app.picture('kept-3-failed-${look.name}', isCut: true);
        kept.unsent['!ben:example.org'] = const UnsentWork(
          messages: 2,
          changes: 1,
          hasDraft: true,
        );
        await tapChat('Ben Brandt');
        await app.picture('kept-4-question-${look.name}');
        await app.press(t('Cancel', 'Abbrechen'));
        await app.tap(find.bySemanticsLabel(t('Close', 'Schließen')).last);
        await app.tap(find.text('Ben Brandt').last);
        await app.picture('kept-5-chat-${look.name}');
        if (onPhone) {
          await app.tap(find.bySemanticsLabel(t('Back', 'Zurück')).first);
        }
        ActionScope.registryOf(tester.element(find.byType(AppSplit)))
            .run(AppAction.openAccount);
        await app.settle();
        final erase = find.text(
          t('Erase everything here', 'Hier alles löschen'),
        );
        await tester.ensureVisible(erase);
        await app.settle();
        await app.picture('kept-6-account-${look.name}', isCut: true);
        await app.tap(
          find.text(
            t('Keep messages for fewer days', 'Nachrichten kürzer behalten'),
          ),
        );
        await app.picture('kept-6-days-${look.name}');
        await app.tap(
          find.widgetWithText(AppButton, t('Cancel', 'Abbrechen')).last,
        );
        await app.tap(erase);
        await app.picture('kept-7-erase-${look.name}');
        await tester.enterText(
          find.byType(EditableText).last,
          t('ERASE', 'LÖSCHEN'),
        );
        await app.settle();
        app.account.failure = AccountFailure.unreachable;
        await app.press(t('Sign out and erase', 'Abmelden und löschen'));
        await app.picture('kept-7-offline-${look.name}');
        for (var i = 0; i < 2; i++) {
          await app.tap(find.bySemanticsLabel(t('Close', 'Schließen')).last);
        }
        app.account.state = AccountState.ended;
        await app.settle();
        await app.picture('kept-8-ended-${look.name}', isCut: true);
      });

      testWidgets('locked', variant: platform, (tester) async {
        final app = await open(tester);
        await app.picture('lock-1-${look.name}');
        await app.press(t('Passphrase forgotten', 'Passwort vergessen'));
        await app.picture('lock-2-${look.name}');
        await app.press(t('Erase everything', 'Alles löschen'));
        expect(find.byType(AppDialog), findsOneWidget);
        await app.picture('lock-3-${look.name}');
      });

      testWidgets('notices', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) => app.vaultError = const VaultInUse(),
        );
        expect(app.phase, isA<InUseElsewhere>());
        await app.picture('in-use-${look.name}');
        app.vaultError = StateError('invented');
        await app.press(t('Try again', 'Erneut versuchen'));
        await app.until(() => app.phase is StartFailed);
        await app.picture('start-failed-${look.name}');
      });

      testWidgets('account not opened', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) => app.accountError = AccountFailure.startFailed,
        );
        await app.unlock();
        expect(app.phase, isA<AccountNotOpened>());
        await app.picture('not-opened-${look.name}');
      });

      testWidgets('sign-in', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) =>
              app.account = FakeAccount(state: AccountState.signedOut),
        );
        await app.unlock();
        await app.picture('sign-in-1-${look.name}');
        await tester.enterText(find.byType(EditableText), anna);
        await app.press(t('Continue', 'Weiter'));
        await tester.enterText(find.byType(EditableText).last, 'invented');
        app.account.failure = AccountFailure.wrongCredentials;
        await app.press(t('Sign in', 'Anmelden'));
        await app.picture('sign-in-2-${look.name}');
        app.account.state = AccountState.ended;
        await app.settle();
        await app.picture('ended-${look.name}');
        await app.press(
          t('Delete and sign in again', 'Löschen und neu anmelden'),
        );
        await app.picture('ended-ask-${look.name}');
      });

      testWidgets('sign-in in the browser', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) =>
              app.account = FakeAccount(state: AccountState.signedOut)
                ..methods = {SignInMethod.browser, SignInMethod.password},
        );
        await app.unlock();
        await tester.enterText(find.byType(EditableText), anna);
        await app.press(t('Continue', 'Weiter'));
        await app.picture('browser-1-${look.name}');
        await app.press(t('Sign in with the browser', 'Im Browser anmelden'));
        await app.picture('browser-2-${look.name}');
        app.browser.opens = false;
        await app.press(t('Open the page again', 'Seite noch einmal öffnen'));
        await app.picture('browser-3-${look.name}');
        app.account
          ..browserSignIn = null
          ..hasAccountPage = true
          ..methods = {SignInMethod.browser};
        await app.press(t('Cancel', 'Abbrechen'));
        app.account.state = AccountState.passwordNeeded;
        await app.settle();
        await app.press(t('Sign in again', 'Erneut anmelden'));
        await app.picture('browser-4-${look.name}');
        app.browser.opens = true;
        await app.press(t('Sign in with the browser', 'Im Browser anmelden'));
        await app.picture('browser-5-${look.name}');
        await app.press(t('Cancel', 'Abbrechen'));
        await app.press(t('Cancel', 'Abbrechen'));
        await app.tap(find.bySemanticsLabel(t('Account', 'Konto')));
        await app.tap(
          find.text(t('Account on your server', 'Konto auf deinem Server')),
        );
        await app.picture('browser-6-${look.name}');
      });

      testWidgets('chats', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) => app.account = sampleAccount(),
        );
        await app.unlock();
        await app.picture('list-${look.name}');
        await app.tap(find.text('Ben Brandt'));
        await app.picture('chat-${look.name}');
        app.account.timelines['a']!.issues = const [
          RecipientIssue(
            ben,
            RecipientProblem.identityChanged,
            name: 'Ben',
            identity: 'k3Jd8sPq2mVx7LwRt5Yb9NcHf4ZgKu6TaEo1DiWsXrQ',
          ),
        ];
        await app.settle();
        await app.picture('identity-1-${look.name}');
        // The letters of the tests are so wide that it is one line on the
        // smallest phone.
        final line = find.text(t('Sending is blocked', 'Senden gesperrt'));
        if (line.evaluate().isNotEmpty) await app.tap(line);
        await app.press(t('Check', 'Prüfen'));
        await app.picture('identity-2-${look.name}');
      });

      if (look.size != desktop) {
        testWidgets('on the way back', variant: platform, (tester) async {
          final app = await open(
            tester,
            prepare: (app) => app.account = sampleAccount(),
          );
          await app.unlock();
          await app.tap(find.text('Ben Brandt'));
          final finger = await tester.startGesture(const Offset(4, 400));
          for (var i = 0; i < 24; i++) {
            if (i % 6 == 0) await app.picture('back-${i ~/ 6}-${look.name}');
            await finger.moveBy(const Offset(9, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await app.picture('back-4-${look.name}');
          await finger.up();
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 96));
          await app.picture('back-5-${look.name}');
          await app.settle();
          await app.picture('back-6-${look.name}');

          await app.tap(find.bySemanticsLabel(t('Account', 'Konto')));
          final pull = await tester.startGesture(
            tester.getCenter(find.byType(AppFact).first),
          );
          for (var i = 0; i < 12; i++) {
            await pull.moveBy(const Offset(0, 9));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await app.picture('pull-${look.name}');
          await pull.cancel();
          await app.settle();
          await app.press(t('Sign out', 'Abmelden'));
          final page = tester.getRect(find.byType(AppPageStack).last);
          final back = await tester.startGesture(page.centerLeft);
          for (var i = 0; i < 15; i++) {
            await back.moveBy(const Offset(9, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await app.picture('back-inside-${look.name}');
          await back.cancel();
          await app.settle();
        });
      }

      testWidgets('messages with trouble', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) => app.account = sampleAccount()
            ..timelines['b']!.issues = const [
              RecipientIssue(
                mira,
                RecipientProblem.unconfirmedDevices,
                name: 'Mira',
              ),
            ],
        );
        await app.unlock();
        await app.tap(find.text('Harz in January'));
        await app.picture('trouble-${look.name}');
        final seen = find.widgetWithText(AppButton, t('Got it', 'Verstanden'));
        if (seen.evaluate().isNotEmpty) await app.tap(seen);
        expect(find.byType(AppNoticeLine), findsOneWidget);
        await app.picture('trouble-again-${look.name}');
      });

      testWidgets('messages, their menu and links', variant: platform, (
        tester,
      ) async {
        final app = await open(
          tester,
          prepare: (app) {
            final now = DateTime.now();
            app.account = sampleAccount();
            app.account.timelines['a'] = FakeTimeline([
              ...app.account.timelines['a']!.state.messages,
              for (var i = 0; i < 30; i++)
                message(
                  'An older message, number ${30 - i}, long enough to see it',
                  sender: i % 5 < 2 ? anna : ben,
                  time: now.subtract(Duration(days: 3, minutes: i * 3)),
                ),
            ]);
          },
        );
        await app.unlock();
        await app.tap(find.text('Ben Brandt'));
        // On a small phone it is further up.
        await tester.dragUntilVisible(
          find.textContaining('huts.example').hitTestable(),
          find.byType(CustomScrollView),
          const Offset(0, 100),
        );
        await app.settle();
        final place = tester.getCenter(find.textContaining('huts.example'));
        if (look.size == desktop) {
          await tester.tapAt(place, buttons: kSecondaryButton);
        } else {
          await tester.longPressAt(place);
        }
        await app.settle();
        await app.picture('menu-${look.name}');
        await app.tap(find.textContaining(t('Open ', ' öffnen')));
        await app.picture('link-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        expect(find.byType(AppDialog), findsNothing);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
        await app.settle();
        await app.picture('older-1-${look.name}');
        app.account.timelines['a']!
          ..receive(message('One more thing'))
          ..receive(message('Call me later?'));
        await app.settle();
        await app.picture('older-2-${look.name}');
      });

      testWidgets('dialogs', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) => app.account = sampleAccount(),
        );
        await app.unlock();
        app.account.state = AccountState.passwordNeeded;
        await app.settle();
        await app.press(t('Sign in again', 'Erneut anmelden'));
        await app.picture('renew-${look.name}');
        await app.press(t('Cancel', 'Abbrechen'));
        app.account.methods = {SignInMethod.browser, SignInMethod.password};
        await app.press(t('Sign in again', 'Erneut anmelden'));
        await app.picture('renew-ways-${look.name}');
        await app.press(t('With user name and password', 'Mit Kontopasswort'));
        await app.picture('renew-both-${look.name}');
        await app.press(t('Cancel', 'Abbrechen'));
        await app.tap(find.bySemanticsLabel(t('Account', 'Konto')));
        await app.picture('account-1-${look.name}');
        await app.press(t('Sign out', 'Abmelden'));
        app.account.failure = AccountFailure.keysNotBackedUp;
        await app.press(t('Sign out', 'Abmelden'));
        await app.picture('account-2-${look.name}');
        await app.press(t('Cancel', 'Abbrechen'));
        await app.tap(
          find.bySemanticsLabel(t('New chat', 'Neue Unterhaltung')).first,
        );
        await app.picture('new-chat-${look.name}');
      });

      testWidgets('identity', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) => app.account = sampleAccount()
            ..ownIdentity.status = const IdentityStatus(
              state: IdentityState.missing,
              backup: BackupState.missing,
            ),
        );
        final identity = app.account.ownIdentity;
        await app.unlock();
        await app.picture('id-missing-${look.name}');
        await app.press(t('Set up', 'Einrichten'));
        await app.picture('id-sheet-${look.name}');
        await app.press(
          t('I have written it down', 'Ich habe ihn aufgeschrieben'),
        );
        await tester.enterText(find.byType(EditableText), testRecoveryKey);
        identity.failure = AccountFailure.wrongRecoveryKey;
        await app.press(t('Set up', 'Einrichten'));
        await app.picture('id-type-${look.name}');
        identity.approval = ApprovalRequest(
          page: Uri.parse(
            'https://login.example.org/_matrix/client/v3/auth/m.login.sso/'
            'fallback/web?session=QmVpc3BpZWw',
          ),
        );
        await app.press(t('Set up', 'Einrichten'));
        await app.picture('id-approve-page-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        await app.picture('id-void-${look.name}');
        identity.status = const IdentityStatus(state: IdentityState.incomplete);
        await app.settle();
        await app.picture('id-incomplete-${look.name}');
        await app.press(t('Start again', 'Neu beginnen'));
        await app.picture('id-reset-${look.name}');
        await app.tap(find.bySemanticsLabel(t('Back', 'Zurück')));
        identity.status = allDone;
        await app.settle();
        await app.picture('id-ready-${look.name}');
      });

      testWidgets('confirming', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) =>
              app.account = sampleAccount()
                ..ownIdentity.status = const IdentityStatus(
                  state: IdentityState.unconfirmed,
                  backup: BackupState.locked,
                  takesKey: true,
                  hasOtherDevices: true,
                ),
        );
        final identity = app.account.ownIdentity;
        await app.unlock();
        await app.picture('id-unconfirmed-${look.name}');
        await app.press(
          t('Enter recovery key', 'Wiederherstellungsschlüssel eingeben'),
        );
        await app.picture('id-key-${look.name}');
        await app.tap(find.bySemanticsLabel(t('Back', 'Zurück')));
        await app.press(
          t('Compare with another device', 'Mit anderem Gerät vergleichen'),
        );
        await app.picture('compare-1-${look.name}');
        identity.comparison.state = ComparisonState.comparing;
        await app.settle();
        await app.picture('compare-2-${look.name}');
        await app.press(t('They differ', 'Sie sind anders'));
        await app.picture('compare-3-${look.name}');
        await app.press(t('Done', 'Fertig'));
        await app.press(
          t('Compare with another device', 'Mit anderem Gerät vergleichen'),
        );
        identity.comparison.state = ComparisonState.confirmed;
        await app.settle();
        await app.picture('compare-4-${look.name}');
        await app.press(t('Done', 'Fertig'));
        await app.press(t('Later', 'Später'));
        await app.picture('id-later-${look.name}');
        identity.status = const IdentityStatus(
          state: IdentityState.changed,
          takesKey: true,
        );
        await app.settle();
        await app.picture('id-changed-${look.name}');
      });

      testWidgets('identity at work', variant: platform, (tester) async {
        IdentityStatus status(IdentityState state) => IdentityStatus(
          state: state,
          keepsSecrets: false,
          hasOtherDevices: true,
        );
        final app = await open(
          tester,
          prepare: (app) => app.account = sampleAccount()
            ..ownIdentity.status = status(IdentityState.missing)
            ..ownIdentity.person = const PersonIdentity(
              userId: ben,
              key: 'k3Jd8sPq2mVx7LwRt5Yb9NcHf4ZgKu6TaEo1DiWsXrQ',
              isCompared: false,
            ),
        );
        final identity = app.account.ownIdentity;
        await app.unlock();
        for (final state in [
          IdentityState.missing,
          IdentityState.incomplete,
          IdentityState.changed,
          IdentityState.unconfirmed,
        ]) {
          identity.status = status(state);
          await app.settle();
          await app.picture('work-id-${state.name}-${look.name}');
        }
        await app.press(
          t('Compare with another device', 'Mit anderem Gerät vergleichen'),
        );
        identity
          ..status = status(IdentityState.confirmed)
          ..comparison.state = ComparisonState.confirmed;
        await app.settle();
        await app.picture('work-id-compared-${look.name}');
        // The page behind it has the same button by now.
        await app.tap(find.widgetWithText(AppButton, t('Done', 'Fertig')).last);
        await app.picture('work-id-confirmed-${look.name}');
        await app.press(t('Done', 'Fertig'));
        await app.tap(find.text('Ben Brandt'));
        await app.tap(find.byType(AppTitlePill));
        await app.tap(find.widgetWithText(AppRow, t('Identity', 'Identität')));
        await app.picture('work-id-person-${look.name}');
      });

      testWidgets('devices and people', variant: platform, (tester) async {
        final app = await open(
          tester,
          prepare: (app) => app.account = sampleAccount(),
        );
        final now = DateTime.now();
        final noon = DateTime(now.year, now.month, now.day, 12);
        app.account.ownIdentity
          ..known = [
            OwnDevice(
              id: 'QMCVLRTANE',
              name: 'MacBook',
              lastUse: noon,
              isThis: true,
              isConfirmed: true,
              canCompare: true,
            ),
            OwnDevice(
              id: 'JLAFKJWSCS',
              name: t('Phone', 'Telefon'),
              lastUse: noon.subtract(const Duration(days: 1)),
              isThis: false,
              isConfirmed: true,
              canCompare: true,
              isFull: true,
            ),
            OwnDevice(
              id: 'WKPLCDEVAA',
              name: t('Work computer', 'Arbeitscomputer'),
              lastUse: noon.subtract(const Duration(days: 2)),
              isThis: false,
              isConfirmed: true,
              canCompare: true,
              asksOwner: true,
            ),
            OwnDevice(
              id: 'TBLTDEVAAA',
              name: 'Tablet',
              lastUse: noon.subtract(const Duration(days: 9)),
              isThis: false,
              isConfirmed: true,
              canCompare: true,
            ),
            OwnDevice(
              id: 'BXWGOYTUPD',
              name: '',
              lastUse: noon.subtract(const Duration(days: 300)),
              isThis: false,
              isConfirmed: false,
              canCompare: true,
            ),
          ]
          ..person = const PersonIdentity(
            userId: ben,
            key: 'k3Jd8sPq2mVx7LwRt5Yb9NcHf4ZgKu6TaEo1DiWsXrQ',
            isCompared: false,
          );
        await app.unlock();
        await app.tap(find.bySemanticsLabel(t('Account', 'Konto')));
        await app.press(t('Devices', 'Geräte'));
        await app.picture('devices-1-${look.name}');
        await app.press(t('Not mine any more', 'Gehört mir nicht mehr'));
        await app.picture('devices-3-${look.name}');
        await app.press(t('Cancel', 'Abbrechen'));
        await app.press(t('Whose device is this?', 'Wem gehört dieses Gerät?'));
        await app.picture('owner-list-${look.name}');
        await app.press(t('Cancel', 'Abbrechen'));
        // The same question right after a comparison.
        await app.tap(
          find.widgetWithText(AppButton, t('Compare', 'Vergleichen')).last,
        );
        app.account.ownIdentity.comparison
          ..asksOwner = true
          ..state = ComparisonState.confirmed;
        await app.settle();
        await app.picture('owner-1-${look.name}');
        await app.tap(find.text(t('Mine', 'Mir')));
        await app.picture('owner-2-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        await app.tap(
          find.widgetWithText(AppButton, t('Sign out', 'Abmelden')).last,
        );
        app.account.ownIdentity.approval = const ApprovalRequest(
          isRepeated: true,
        );
        await app.picture('devices-2-${look.name}');
        await app.tap(
          find.widgetWithText(AppButton, t('Sign out', 'Abmelden')).last,
        );
        await app.picture('approve-password-${look.name}');
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await app.settle();
        }
        expect(find.byType(AppDialog), findsNothing);
        await app.tap(find.text('Ben Brandt'));
        await app.tap(find.byType(AppTitlePill));
        await app.picture('details-${look.name}');
        await app.tap(find.widgetWithText(AppRow, t('Identity', 'Identität')));
        await app.picture('person-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        // While the details are open, the server names a new one.
        app.account.ownIdentity.person = const PersonIdentity(
          userId: ben,
          key: null,
          isCompared: false,
        );
        final timeline = app.account.timelines['a']!
          ..issues = const [
            RecipientIssue(
              ben,
              RecipientProblem.identityChanged,
              name: 'Ben',
              identity: 'k3Jd8sPq2mVx7LwRt5Yb9NcHf4ZgKu6TaEo1DiWsXrQ',
            ),
          ];
        await app.settle();
        await app.picture('details-changed-${look.name}');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        timeline
          ..issues = const []
          ..messages = [
            message(
              t('See you at eight then', 'Dann bis um acht'),
              time: noon.add(const Duration(minutes: 3)),
              protection: Protection.restored,
            ),
            message(
              t('I bring the bread', 'Ich bringe das Brot mit'),
              sender: anna,
              time: noon,
              protection: Protection.restored,
            ),
          ];
        await app.settle();
        await app.picture('restored-1-${look.name}');
        await tester.longPress(
          find.text(t('See you at eight then', 'Dann bis um acht')).last,
        );
        await app.settle();
        await app.tap(find.text('Details'));
        await app.picture('restored-2-${look.name}');
      });

      testWidgets('no chats yet', variant: platform, (tester) async {
        final app = await open(tester);
        await app.unlock();
        await app.picture('empty-${look.name}');
      });
    });
  }
}
