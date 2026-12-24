// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Notices of the whole app: what the system is given, where a click leads, and
// what is left when the app locks.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/identity/identity_providers.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/notices/notices_dialog.dart';
import 'package:app/src/notices/system_notices.dart';
import 'package:app/src/people/requests.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_identity.dart';

const _words = (title: 'New message', text: '', plain: '', kind: '');
const _channel = MethodChannel('app/notices');

void main() {
  FakeAccount account() => FakeAccount(
    chats: [
      chat('a', name: 'Ben', contactId: ben, last: message('Hi')),
      chat('b', name: 'Harz', people: ['Ben', 'Mira'], isDirect: false),
    ],
  );

  Future<AppTester> open(
    WidgetTester tester, {
    NoticePermission permission = NoticePermission.granted,
    Size size = desktop,
    void Function(AppTester app)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app
      ..account = account()
      ..notices.allows = permission;
    prepare?.call(app);
    await app.start(size: size);
    await app.unlock();
    return app;
  }

  T Function<T>(ProviderListenable<T>) reader(AppTester app) =>
      (app.phase as Unlocked).content.read;

  Future<void> wait(AppTester app) async {
    await app.tester.pump(NoticeKeeper.pause);
    await app.settle();
  }

  Future<void> tell(AppTester app, String chat, List<Message> messages) async {
    app.account.tell(chat, messages);
    await wait(app);
  }

  FakeAccount manyChats() => FakeAccount(
    chats: [for (var i = 0; i < 50; i++) chat('$i', name: 'Chat $i')],
  );

  /// Each of these chats gets a notice, and is read on another device.
  Future<void> inTurn(AppTester app, int from, int to) async {
    for (var i = from; i < to; i++) {
      final before = app.notices.shown.length;
      app.account.tell('$i', [message('$i')]);
      await app.tester.pump(NoticeKeeper.pause);
      expect(app.notices.shown, hasLength(before + 1));
      app.account.tell('$i', const []);
      await app.tester.pump();
    }
  }

  Future<void> choose(AppTester app, String title) async {
    await app.tap(find.bySemanticsLabel('Account'));
    await app.tap(find.widgetWithText(AppRow, 'Notifications'));
    await app.tap(
      find.descendant(
        of: find.byType(AppChoices<NoticeLevel>),
        matching: find.text(title),
      ),
    );
  }

  Future<void> closeDialogs(AppTester app) async {
    for (var i = 0; i < 2; i++) {
      await app.tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
    }
    expect(find.byType(AppDialog), findsNothing);
  }

  group('a new message', () {
    testWidgets('says nothing about itself by default', (tester) async {
      final app = await open(tester);
      final first = message('secret');
      await tell(app, 'a', [first]);
      expect(app.notices.lines, ['New message']);
      expect(app.notices.calls, ['loud']);
      final id = app.notices.shown.keys.single;
      expect(id, matches(RegExp(r'^[0-9a-z]{8,14}$')));
      await tell(app, 'a', [message('two'), first]);
      expect(app.notices.lines, ['2 new messages']);
      expect(app.notices.shown.keys.single, id, reason: 'the same place');
    });

    testWidgets('shows name and text only if somebody wants that', (
      tester,
    ) async {
      final app = await open(tester);
      await choose(app, 'With name and text');
      expect(
        find.textContaining('may keep these notifications'),
        findsOneWidget,
      );
      await closeDialogs(app);
      await tell(app, 'a', [message('See you')]);
      await tell(app, 'b', [
        message('Hut <b>booked</b>\n\u202E!', sender: mira),
      ]);
      expect(app.notices.lines, [
        'Ben | See you',
        'Harz | \u2068Mira\u2069: Hut <b>booked</b> !',
      ]);
      // The choice belongs to the device, not to one opening.
      await app.lock();
      app.account = account();
      await app.unlock();
      await tell(app, 'a', [message('Again')]);
      expect(app.notices.lines, ['Ben | Again']);
      await choose(app, 'Off');
      expect(app.notices.shown, isEmpty);
      await closeDialogs(app);
      await tell(app, 'b', [message('Hello')]);
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('is no news in the chat on the screen', (tester) async {
      final app = await open(tester);
      await app.tap(find.text('Ben'));
      await tell(app, 'a', [message('one')]);
      expect(app.notices.shown, isEmpty);
      // The window lies behind others now.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tell(app, 'a', [message('two'), message('one')]);
      expect(app.notices.lines, ['New message']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await app.settle();
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('is news in the open chat behind another page', (tester) async {
      final app = await open(tester);
      await app.tap(find.text('Ben'));
      app.account.ownIdentity.status = const IdentityStatus(
        state: IdentityState.missing,
      );
      reader(app)(identityPageProvider.notifier).open();
      await app.settle();
      expect(reader(app)(openChatProvider), 'a');
      await tell(app, 'a', [message('one')]);
      expect(app.notices.lines, ['New message']);
    });

    testWidgets('that is read elsewhere takes its notice along', (
      tester,
    ) async {
      final app = await open(tester);
      await tell(app, 'a', [message('one')]);
      app.account.tell('a', const []);
      await app.settle();
      expect(app.notices.shown, isEmpty);
    });
  });

  group('a click', () {
    testWidgets('opens the chat', (tester) async {
      final app = await open(tester);
      await tell(app, 'b', [message('one')]);
      app.notices.click('New message');
      await app.settle();
      expect(reader(app)(openChatProvider), 'b');
      expect(app.notices.opened.value, isNull);
    });

    testWidgets('withdraws the notice where the system does not', (
      tester,
    ) async {
      final app = await open(tester);
      await tell(app, 'b', [message('one')]);
      app.notices.click('New message', stays: true);
      await app.settle();
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('leads to its chat, however many others had one since', (
      tester,
    ) async {
      final app = await open(
        tester,
        prepare: (app) => app.account = manyChats(),
      );
      await tell(app, '0', [message('one')]);
      final id = app.notices.shown.keys.single;
      await inTurn(app, 1, 50);
      expect(app.notices.shown.keys, [id]);
      app.account.tell('0', const []);
      await app.settle();
      expect(app.notices.shown, isEmpty, reason: 'read elsewhere');

      await tell(app, '0', [message('two')]);
      await inTurn(app, 1, 50);
      app.notices.click('New message');
      await app.settle();
      expect(reader(app)(openChatProvider), '0');
    });

    testWidgets('leads to a busy chat also after the lock', (tester) async {
      final app = await open(
        tester,
        prepare: (app) => app.account = manyChats(),
      );
      await inTurn(app, 0, 31);
      await tell(app, '0', [message('again')]);
      final id = app.notices.shown.keys.single;
      app.account.tell('0', const []);
      await app.settle();
      await inTurn(app, 31, 50);
      await app.lock();
      app.notices.opened.value = id;
      app.account = manyChats();
      await app.unlock();
      expect(reader(app)(openChatProvider), '0');
    });

    testWidgets('waits for the lock, and then for a dialog', (tester) async {
      final app = await open(tester);
      await tell(app, 'b', [message('one')]);
      final id = app.notices.shown.keys.single;
      await app.lock();
      expect(app.notices.shown, isEmpty);
      app.notices.opened.value = id;
      await app.settle();
      expect(app.phase, isA<Locked>());
      app.account = account();
      await app.unlock();
      expect(reader(app)(openChatProvider), 'b');

      await tell(app, 'a', [message('two')]);
      await app.tap(find.bySemanticsLabel('Account'));
      app.notices.click('New message');
      await app.settle();
      expect(reader(app)(openChatProvider), 'b');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(reader(app)(openChatProvider), 'a');
    });

    testWidgets('on something unknown or gone only shows the app', (
      tester,
    ) async {
      final app = await open(tester);
      app.notices.opened.value = 'b';
      await app.settle();
      expect(reader(app)(openChatProvider), isNull);
      await tell(app, 'b', [message('one')]);
      final id = app.notices.shown.keys.single;
      await app.account.removeChat('b');
      app.notices.opened.value = id;
      await app.settle();
      expect(reader(app)(openChatProvider), isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on an invitation opens the requests', (tester) async {
      final app = await open(tester, size: phone);
      await app.tap(find.text('Harz'));
      app.account.directory.entries = Entries(
        invitations: const [
          Invitation(
            chatId: 'x',
            inviter: Person('@bank:example.org', 'Your bank'),
            name: 'Win money',
            topic: null,
            isDirect: false,
            isEncrypted: true,
          ),
        ],
      );
      app.account.tellInvitations({'x'});
      await wait(app);
      expect(app.notices.lines, ['New invitation']);
      app.notices.click('New invitation');
      await app.settle();
      expect(find.byType(RequestsDialog), findsOneWidget);
      expect(reader(app)(openChatProvider), isNull);
      // It is told already, so the next one stands alone.
      app.account.directory.entries = Entries(
        invitations: [
          ...app.account.directory.entries.invitations,
          const Invitation(
            chatId: 'y',
            inviter: Person('@shop:example.org', 'A shop'),
            name: 'Win more',
            topic: null,
            isDirect: false,
            isEncrypted: true,
          ),
        ],
      );
      app.account.tellInvitations({'y'});
      await wait(app);
      expect(app.notices.lines, ['New invitation']);
    });

    testWidgets('on the one for many chats shows the list', (tester) async {
      final app = await open(
        tester,
        size: phone,
        prepare: (app) => app.account = FakeAccount(
          chats: [for (var i = 0; i < 7; i++) chat('$i', name: 'Chat $i')],
        ),
      );
      for (var i = 0; i < 6; i++) {
        app.account.tell('$i', [message('$i')]);
      }
      await wait(app);
      expect(app.notices.lines, ['6 new messages | In 6 chats']);
      await app.tap(find.text('Chat 6'));
      app.notices.click('6 new messages');
      await app.settle();
      expect(reader(app)(openChatProvider), isNull);
      // They are told already, so the next one stands alone.
      await tell(app, '6', [message('6')]);
      expect(app.notices.lines, ['New message']);
    });
  });

  group('nothing is left', () {
    testWidgets('after signing out, and nothing comes', (tester) async {
      final app = await open(tester);
      await tell(app, 'a', [message('one')]);
      app.account.tell('b', [message('two')]);
      app.account.state = AccountState.signedOut;
      await wait(app);
      expect(app.notices.shown, isEmpty);
      expect(reader(app)(noticeCenterProvider), isNull);
    });

    testWidgets('when the session ends', (tester) async {
      final app = await open(tester);
      await tell(app, 'a', [message('one')]);
      app.account.state = AccountState.ended;
      await app.settle();
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('when the computer locks while one is on its way', (
      tester,
    ) async {
      final app = await open(tester);
      await tell(app, 'a', [message('one')]);
      app.account.tell('b', [message('two')]);
      await tester.pump(const Duration(milliseconds: 500));
      app.computerLocks.add(null);
      await tester.pump();
      expect(app.notices.shown, isEmpty);
      await wait(app);
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('when the program ends after the lock', (tester) async {
      final app = await open(tester);
      await tell(app, 'a', [message('one')]);
      final system = Completer<void>();
      app.notices.withdrawing = system.future;
      var isDone = false;
      unawaited(app.controller!.lock().then((_) => isDone = true));
      var isClosed = false;
      unawaited(app.controller!.closed.whenComplete(() => isClosed = true));
      for (var i = 0; !isClosed && i < 500; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(isClosed, isTrue);
      expect(isDone, isFalse, reason: 'the system is not done');
      system.complete();
      await tester.pump();
      expect(isDone, isTrue);
      expect(app.notices.shown, isEmpty);
    });

    testWidgets(
      'but the notices of another running copy',
      (tester) async {
        final app = await AppTester.create(tester);
        await app.createVault();
        app.notices.shown['other'] = _words;
        final other = (await tester.runAsync(() async {
          final process = await Process.start('python3', [
            '-c',
            'import fcntl, sys\n'
                'file = open(sys.argv[1], "a")\n'
                'fcntl.lockf(file, fcntl.LOCK_EX | fcntl.LOCK_NB)\n'
                'print("holding", flush=True)\n'
                'sys.stdin.read()',
            '${app.vaultFolder.path}.lock',
          ]);
          final said = await process.stdout.transform(utf8.decoder).first;
          expect(said, startsWith('holding'));
          return process;
        }))!;
        addTearDown(other.kill);
        await app.start();
        expect(app.phase, isA<InUseElsewhere>());
        await app.lock();
        expect(app.notices.shown, hasLength(1), reason: 'also at its end');
        await tester.runAsync(() async {
          other.kill();
          await other.exitCode;
        });
        await app.press('Try again');
        await app.until(() => app.phase is Locked);
        expect(app.notices.shown, isEmpty);
      },
      // The lock of a file is another one there.
      skip: Platform.isWindows,
    );

    testWidgets('if the app cannot start', (tester) async {
      final app = await AppTester.create(tester);
      app
        ..vaultError = StateError('invented')
        ..notices.shown['old'] = _words;
      await app.start();
      expect(app.phase, isA<StartFailed>());
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('of an earlier run', (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault();
      app.notices.shown['old'] = _words;
      await app.start();
      expect(app.notices.shown, isEmpty);
    });
  });

  group('the permission', () {
    Finder note() => find.text('Get notified about new messages?');

    testWidgets('is explained before the system asks', (tester) async {
      final app = await open(tester, permission: NoticePermission.open);
      expect(note(), findsOneWidget);
      expect(app.notices.calls, isEmpty);
      await tell(app, 'a', [message('one')]);
      expect(app.notices.shown, isEmpty);
      await app.press('Allow');
      expect(app.notices.calls, ['ask']);
      expect(note(), findsNothing);
      await tell(app, 'a', [message('two'), message('one')]);
      expect(app.notices.lines, ['New message']);
    });

    testWidgets('is not asked for twice', (tester) async {
      final app = await open(tester, permission: NoticePermission.open);
      await app.press('Later');
      expect(note(), findsNothing);
      await app.lock();
      app.account = account();
      await app.unlock();
      expect(note(), findsNothing);
      // The settings still offer it.
      await app.tap(find.bySemanticsLabel('Account'));
      await app.tap(find.widgetWithText(AppRow, 'Notifications'));
      app.notices.answer = NoticePermission.refused;
      await app.press('Allow');
      expect(app.notices.calls, ['ask']);
      expect(find.text('Your system blocks them'), findsNWidgets(2));
      await app.press('Open settings');
      expect(app.notices.calls, ['ask', 'settings']);
      // Somebody allows it there and comes back.
      app.notices.allows = NoticePermission.granted;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await app.settle();
      expect(find.text('Your system blocks them'), findsNothing);
    });

    testWidgets('is explained without a promise that is not kept', (
      tester,
    ) async {
      final app = await open(tester, permission: NoticePermission.open);
      final promise = find.textContaining('without name and text');
      expect(promise, findsOneWidget);
      await choose(app, 'With name and text');
      expect(promise, findsNothing, reason: 'neither here nor above the chats');
      expect(find.textContaining('does not allow'), findsNWidgets(2));
    });

    testWidgets('counts as refused if the system cannot tell', (tester) async {
      final app = await open(tester, permission: NoticePermission.open);
      app.notices.answer = NoticePermission.open;
      await app.press('Allow');
      expect(reader(app)(noticePermissionProvider), NoticePermission.refused);
    });

    testWidgets('is no question before there is a chat', (tester) async {
      final app = await open(
        tester,
        permission: NoticePermission.open,
        prepare: (app) => app.account = FakeAccount(),
      );
      expect(note(), findsNothing);
      app.account.addChat(chat('a'));
      await app.settle();
      expect(note(), findsOneWidget);
    });

    testWidgets('waits until the identity is done', (tester) async {
      final app = await open(
        tester,
        permission: NoticePermission.open,
        prepare: (app) => app.account.ownIdentity.status = const IdentityStatus(
          state: IdentityState.changed,
        ),
      );
      expect(find.byType(NoticesNote), findsOneWidget);
      expect(note(), findsNothing);
      app.account.ownIdentity.status = allDone;
      await app.settle();
      expect(note(), findsOneWidget);
    });

    testWidgets('is no matter where nothing shows notices', (tester) async {
      final app = await open(tester, permission: NoticePermission.missing);
      expect(note(), findsNothing);
      await app.tap(find.bySemanticsLabel('Account'));
      await app.tap(find.widgetWithText(AppRow, 'Notifications'));
      expect(find.textContaining('has no service'), findsOneWidget);
    });
  });

  group('words', () {
    late AppLocalizations texts;
    setUp(() async {
      texts = await AppLocalizations.delegate.load(const Locale('en'));
    });
    NoticeWords full(Message last, {Chat? inChat, int count = 1}) =>
        texts.notice(
          ChatNotice(
            'a',
            count,
            chat: inChat ?? chat('a', name: 'Ben', contactId: ben),
            message: last,
          ),
          const {},
        );

    test('are one line without hidden signs, and short', () {
      final words = full(
        message('a\u0000b\nc\u2066 \u200Bd${'long ' * 5000}'),
        count: 3,
      );
      expect(words.title, 'Ben (3)');
      expect(words.text, startsWith('a b c d'));
      expect(words.text.runes.length, lessThanOrEqualTo(201));
      expect(full(message('\u200B\u2060')).text, 'New message');
    });

    test('name somebody else in a chat of two', () {
      expect(full(message('Hi', sender: mira)).text, '\u2068Mira\u2069: Hi');
    });

    test('tell chats of the same name apart', () {
      final words = texts.notice(
        ChatNotice('a', 1, chat: chat('a', name: 'Ben')),
        const {'a': '@ben:elsewhere.example'},
      );
      expect(words.title, 'Ben (@ben:elsewhere.example)');
      expect(words.text, 'New message');
    });

    test('of an invitation are its count or the ID', () {
      final one = texts.notice(
        const InvitationNotice(1, inviterId: '@bank:example.org'),
        const {},
      );
      expect(one.title, 'New invitation');
      expect(one.text, '\u2068@bank:example.org\u2069');
      final many = texts.notice(const InvitationNotice(4), const {});
      expect(many.title, '4 new invitations');
      expect(many.text, '');
    });

    test('for a locked screen say nothing', () {
      final words = full(message('secret'), count: 2);
      expect(words.plain, '2 new messages');
      expect(words.kind, 'Messages');
    });
  });

  group('the runner', () {
    late List<MethodCall> calls;
    Object? Function(MethodCall call)? answer;
    void mock(Future<Object?>? Function(MethodCall call)? handler) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(_channel, handler);
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      calls = [];
      answer = null;
      mock((call) async {
        calls.add(call);
        return answer?.call(call);
      });
    });
    tearDown(() => mock(null));

    test('gets plain values', () async {
      final notices = ChannelNotices();
      await notices.show('x', (
        title: 'T',
        text: 'U',
        plain: 'P',
        kind: 'K',
      ), NoticeAlert.quiet);
      await notices.withdraw('x');
      await notices.withdrawAll();
      await notices.openSettings();
      expect(
        [for (final call in calls) (call.method, '${call.arguments}')],
        [
          ('take', 'null'),
          (
            'show',
            '{id: x, title: T, text: U, plain: P, kind: K, alert: quiet}',
          ),
          ('withdraw', 'x'),
          ('withdrawAll', 'null'),
          ('settings', 'null'),
        ],
      );
    });

    test('gets one call after the other', () async {
      final notices = ChannelNotices();
      final shown = <String>{};
      final log = <String>[];
      mock((call) async {
        log.add(call.method);
        // Looks what is there before it shows something, as Apple's do.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        switch (call.method) {
          case 'show':
            shown.add((call.arguments as Map)['id'] as String);
          case 'withdraw':
            shown.remove(call.arguments);
          case 'withdrawAll':
            shown.clear();
        }
        log.add('done');
        return null;
      });
      unawaited(notices.show('x', _words, NoticeAlert.update));
      await notices.withdrawAll();
      expect(shown, isEmpty);
      expect(log, ['show', 'done', 'withdrawAll', 'done']);
      await notices.show('x', _words, NoticeAlert.loud);
      unawaited(notices.withdraw('x'));
      await notices.show('x', _words, NoticeAlert.loud);
      expect(shown, {'x'});
    });

    test('says what it may, and may not know this at all', () async {
      final notices = ChannelNotices();
      for (final permission in NoticePermission.values) {
        answer = (_) => permission.name;
        expect(await notices.permission(), permission);
        expect(await notices.ask(), permission);
      }
      answer = (_) => throw PlatformException(code: 'x');
      expect(await notices.permission(), NoticePermission.missing);
      mock(null);
      expect(await notices.ask(), NoticePermission.missing);
    });

    test('hands over the notice that has started the app, once', () async {
      answer = (call) => call.method == 'take' ? 'abc' : null;
      final notices = ChannelNotices();
      await pumpEventQueue();
      expect(notices.take(), 'abc');
      expect(notices.take(), isNull);
      Future<void> send(String method, Object? value) =>
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                _channel.name,
                _channel.codec.encodeMethodCall(MethodCall(method, value)),
                (_) {},
              );
      await send('open', 'def');
      expect(notices.take(), 'def');
      for (final wrong in [null, 7, 'x' * 41]) {
        await send('open', wrong);
        expect(notices.take(), isNull);
      }
      await send('other', 'ghi');
      expect(notices.take(), isNull);
    });
  });
}
