// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A workplace device from the user's side: choosing chats, taking them out, and
// what the app itself forgets with them.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/polls/poll_drafts.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app/src/start/profile_store.dart';
import 'package:app/src/workplace/kept_chats.dart';
import 'package:app/src/workplace/kept_chats_dialog.dart';
import 'package:app/src/workplace/kept_notes.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../packages/app_matrix/test/support/kept_tables.dart';
import 'support/app_tester.dart';
import 'support/fake_account.dart';

const _ben = '!ben:example.org';
const _hut = '!hut:example.org';
final _names = [
  ChatName(_hut, name: 'Hut trip', isDirect: false),
  ChatName(_ben, name: 'Ben Brandt'),
  ChatName('!mira:example.org', name: 'Mira Falk'),
];

final _dialog = find.byType(KeptChatsDialog);
Finder _row(String name) => find.descendant(
  of: _dialog,
  matching: find.widgetWithText(AppPersonRow, name),
);
bool _isChosen(WidgetTester tester, String name) =>
    tester.widget<AppPersonRow>(_row(name)).isChosen ?? false;

Future<AppTester> _open(
  WidgetTester tester, {
  Set<String> chosen = const {},
  Future<void> Function(LocalStore store)? fill,
  void Function(AppTester app)? prepare,
}) async {
  final app = await AppTester.create(tester);
  await app.createVault(
    fill: (main) async {
      await ProfileStore.write(main, const WorkplaceProfile(KeptDays.seven));
      final store = await LocalStore.open(main);
      store.belongTo(anna);
      await fill?.call(store);
      await store.settle();
    },
  );
  final account = app.account = FakeAccount(
    chats: [
      for (final name in _names)
        if (chosen.contains(name.id)) chat(name.id, name: name.name),
    ],
  );
  account.keptChats = FakeKeptChats(
    account,
    names: [..._names],
    chosen: chosen,
  );
  prepare?.call(app);
  await app.start();
  await app.unlock();
  return app;
}

Future<void> _choose(AppTester app) async {
  final context = app.tester.element(find.byType(AppSplit).first);
  ActionScope.registryOf(context).run(AppAction.openWorkplaceChats);
  await app.settle();
}

/// What [read] finds in the main database after the lock.
Future<T> _inMain<T>(
  AppTester app,
  Future<T> Function(Database main) read,
) async => (await app.tester.runAsync(() async {
  final vault = await testVault(app.vaultFolder);
  final session = await vault.unlockWithPassphrase(testPassphrase);
  final result = await read(
    await session.openDatabase(VaultSession.mainDatabase),
  );
  await session.lock();
  await vault.release();
  return result;
})) as T;

/// The bytes of the main database without encryption, after the lock.
Future<String> _written(AppTester app) => _inMain(app, (main) async {
  // Deleted rows are overwritten, so a copy of the rows says it all.
  expect((await main.rawQuery('PRAGMA secure_delete')).single.values.single, 1);
  final copy = File('${app.root.path}/plain');
  await main.execute("ATTACH DATABASE '${copy.path}' AS plain KEY ''");
  await main.rawQuery("SELECT sqlcipher_export('plain')");
  await main.execute('DETACH DATABASE plain');
  final bytes = String.fromCharCodes(copy.readAsBytesSync());
  copy.deleteSync();
  return bytes;
});

void main() {
  setUpAll(loadPictureFont);
  final onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('starts with nothing and leads to the choice', (tester) async {
    final app = await _open(tester);
    expect(find.text('Nothing is stored here yet'), findsWidgets);
    // One way on, not two.
    await app.tap(find.widgetWithText(AppButton, 'Choose chats'));
    expect(_dialog, findsOneWidget);
    // Nothing is chosen for the user.
    for (final name in _names) {
      expect(_isChosen(tester, name.name!), isFalse);
    }
    expect(app.account.keptChats!.calls, ['names']);

    await app.tap(_row('Ben Brandt'));
    expect(app.account.keptChats!.chosen, {_ben});
    expect(_isChosen(tester, 'Ben Brandt'), isTrue);
    expect(_isChosen(tester, 'Mira Falk'), isFalse);
  });

  testWidgets('says while a chat is added, and why it was not', (tester) async {
    final app = await _open(tester);
    await _choose(app);
    final wait = Completer<void>();
    final kept = app.account.keptChats!..delay = wait.future;
    await app.tap(_row('Hut trip'));
    expect(find.text('Adding …'), findsOneWidget);
    // A second press asks for nothing twice.
    await app.tap(_row('Hut trip'));
    expect(kept.calls.where((call) => call.startsWith('add')), hasLength(1));
    kept.failure = AccountFailure.unreachable;
    wait.complete();
    await app.settle();
    expect(find.text('Adding …'), findsNothing);
    expect(_isChosen(tester, 'Hut trip'), isFalse);
    expect(find.textContaining('does not answer'), findsOneWidget);
    await app.tap(_row('Hut trip'));
    expect(_isChosen(tester, 'Hut trip'), isTrue);
    expect(find.textContaining('does not answer'), findsNothing);
  });

  testWidgets('takes out only after the question', (tester) async {
    final app = await _open(tester, chosen: {_ben, _hut});
    final kept = app.account.keptChats!;
    await _choose(app);
    await app.tap(_row('Ben Brandt'));
    expect(find.textContaining('You stay in the chat'), findsOneWidget);
    expect(find.text('This is lost as well'), findsNothing);
    await app.press('Cancel');
    expect(kept.chosen, {_ben, _hut});
    await app.tap(_row('Ben Brandt'));
    await app.press('Remove');
    expect(kept.chosen, {_hut});
    expect(_isChosen(tester, 'Ben Brandt'), isFalse);
    expect(_isChosen(tester, 'Hut trip'), isTrue);
  });

  testWidgets('names what is lost with a chat', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    final kept = app.account.keptChats!
      ..unsent[_ben] = const UnsentWork(
        messages: 2,
        changes: 1,
        hasDraft: true,
      );
    await _choose(app);
    await app.tap(_row('Ben Brandt'));
    for (final part in [
      '2 messages that were not sent',
      '1 change your server',
      'The text in the field',
    ]) {
      expect(find.textContaining(part), findsOneWidget, reason: part);
    }
    // The harmless button is not the one that a hurried Enter reaches.
    kept.failure = AccountFailure.unreachable;
    await app.press('Remove anyway');
    expect(kept.chosen, {_ben});
    expect(find.text('Remove from this device?'), findsOneWidget);
    await app.press('Remove anyway');
    expect(kept.chosen, isEmpty);
  });

  testWidgets('takes out without a server', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    app.account.keptChats!.failure = AccountFailure.unreachable;
    await _choose(app);
    expect(find.widgetWithText(AppButton, 'Try again'), findsOneWidget);
    expect(_row('Mira Falk'), findsNothing);
    await app.tap(_row('Ben Brandt'));
    await app.press('Remove');
    expect(app.account.keptChats!.chosen, isEmpty);
    await app.press('Try again');
    expect(_row('Mira Falk'), findsOneWidget);
  });

  testWidgets('finds a chat by a part of its name', (tester) async {
    final app = await _open(tester);
    await _choose(app);
    final field = find.descendant(
      of: _dialog,
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'FALK');
    await app.settle();
    expect(_row('Mira Falk'), findsOneWidget);
    expect(_row('Ben Brandt'), findsNothing);
    await tester.enterText(field, 'nobody');
    await app.settle();
    expect(find.text('No chat has this name.'), findsOneWidget);
  });

  testWidgets('tells two of the same name apart', (tester) async {
    final app = await _open(
      tester,
      prepare: (app) => app.account.keptChats!.names = [
        ChatName('!one:example.org', name: 'Hut trip'),
        ChatName('!two:example.org', name: 'Hut trip'),
      ],
    );
    await _choose(app);
    expect(_row('Hut trip'), findsNWidgets(2));
    expect({
      for (final row in tester.widgetList<AppPersonRow>(_row('Hut trip')))
        row.text,
    }, hasLength(2));
  });

  testWidgets('works with the keyboard alone', variant: onMac, (tester) async {
    final app = await _open(tester, chosen: {_ben});
    await _choose(app);
    Future<void> key(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await app.settle();
    }

    final field = find.descendant(
      of: _dialog,
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'mira');
    await app.settle();
    bool isOn(String name) =>
        tester.getRect(_row(name)).contains(primaryFocus!.rect.center);
    for (var i = 0; !isOn('Mira Falk'); i++) {
      expect(i, lessThan(5), reason: 'the row is never reached');
      await key(LogicalKeyboardKey.tab);
    }
    await key(LogicalKeyboardKey.enter);
    expect(app.account.keptChats!.chosen, contains('!mira:example.org'));
    await key(LogicalKeyboardKey.enter);
    // Enter on the question is the harmless answer.
    expect(find.text('Remove from this device?'), findsOneWidget);
    await key(LogicalKeyboardKey.enter);
    expect(app.account.keptChats!.chosen, contains('!mira:example.org'));
    await key(LogicalKeyboardKey.escape);
    expect(_dialog, findsNothing);
  });

  testWidgets('is read aloud with its state', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    await _choose(app);
    final states = {
      for (final name in ['Ben Brandt', 'Mira Falk'])
        name: tester
            .getSemantics(
              find.descendant(of: _row(name), matching: find.text(name)),
            )
            .flagsCollection
            .isSelected
            .toBoolOrNull(),
    };
    expect(states, {'Ben Brandt': true, 'Mira Falk': false});
  });

  testWidgets('a chat that is taken out closes and leaves nothing in the app', (
    tester,
  ) async {
    final app = await _open(tester, chosen: {_ben, _hut});
    await app.tap(find.text('Ben Brandt').first);
    final content = (app.phase as Unlocked).content;
    expect(content.read(openChatProvider), _ben);
    await _choose(app);
    await app.tap(_row('Ben Brandt'));
    await app.press('Remove');
    expect(content.read(openChatProvider), isNull);
    expect(content.read(chosenChatsProvider), {_hut});
  });

  group('the list of what a workplace device may keep', () {
    testWidgets('has every table and column of the app', (tester) async {
      final app = await _open(tester, chosen: {_ben});
      await app.lock();
      final found = await _inMain(
        app,
        (main) async => {
          for (final table in await main.query(
            'sqlite_master',
            columns: ['name'],
            where: "type IN ('table', 'view')",
          ))
            '${table['name']}': [
              for (final column in await main.rawQuery(
                'PRAGMA table_info("${table['name']}")',
              ))
                '${column['name']}',
            ],
        },
      );
      expect(unlistedIn('app', found), isNull);
      final profile = await _inMain(app, ProfileStore.read);
      expect(profile, isA<WorkplaceProfile>());
    });

    test('has every name that the app remembers something under', () {
      expect(unlistedKinds('app.local', LocalStore.names), isNull);
    });

    testWidgets('has every file beside the databases', (tester) async {
      final app = await _open(tester, chosen: {_ben});
      Set<String> files() => {
        for (final entry in app.root.listSync(recursive: true))
          if (entry is File) entry.path.substring(app.root.path.length + 1),
      };
      final open = files();
      await app.lock();
      final locked = files();
      expect(open, contains('vault/${VaultSession.mainDatabase}'));
      for (final file in {...open, ...locked}) {
        expect(
          keptFiles.keys.any((name) => fitsKept(name, file)),
          isTrue,
          reason: '$howToList $file',
        );
      }
      expect(locked.where(RegExp(r'-(wal|shm)$').hasMatch), isEmpty);
    });
  });

  group('what the app remembers', () {
    final old = DateTime.now().subtract(const Duration(days: 9));
    final fresh = DateTime.now().subtract(const Duration(days: 2));
    Future<void> fill(LocalStore store) async {
      // Unfinished polls, a new one and one that is changed.
      for (final (chat, words, time) in [
        (_ben, 'about ben', fresh),
        (_hut, 'about the hut', fresh),
        ('!old:x', 'about the past', old),
      ]) {
        for (final (name, changes) in [('poll', null), ('pollChange', 'key')]) {
          final json = {
            'question': words,
            'answers': ['one', ''],
            'most': 1,
            'hidden': false,
            'time': time.millisecondsSinceEpoch,
          };
          store['$name:$chat'] = jsonEncode(
            changes == null ? json : {changes: json},
          );
        }
      }
      store
        ..['open_chat'] = _ben
        ..['notices_before:$_ben'] = 'about ben'
        ..['notices_before:$_hut'] = 'about the hut'
        ..['recent_chats'] = '$_ben\n$_hut'
        ..[noticeIdsName] = '{"7":"$_ben","8":"$_hut"}'
        ..['voices_heard'] =
            '${old.millisecondsSinceEpoch} \$old\n'
            '${fresh.millisecondsSinceEpoch} \$fresh'
        ..['voices_since'] = '1'
        ..['thread:$_ben'] = '\$of-ben ${fresh.millisecondsSinceEpoch}'
        ..['thread:$_hut'] = '\$chosen ${fresh.millisecondsSinceEpoch}'
        ..['thread:!old:x'] = '\$long-ago ${old.millisecondsSinceEpoch}';
    }

    testWidgets('is gone at the start, on the disk too', (tester) async {
      // The control: with both chats chosen the same search finds it.
      final before = await _open(tester, chosen: {_ben, _hut}, fill: fill);
      await before.lock();
      final all = await _written(before);
      expect(all, allOf(contains(_ben), contains('about ben'), contains(_hut)));
      expect(all, isNot(contains(r'$old')), reason: 'over the limit');
      expect(all, allOf(contains(r'$fresh'), contains(r'$of-ben')));
      await before.tester.pumpWidget(const SizedBox());
      await tester.runAsync(before.controller!.vault.release);
      before.container!.dispose();
      before.container = null;

      final app = await _open(tester, chosen: {_hut}, fill: fill);
      await app.lock();
      final left = await _written(app);
      expect(left, isNot(contains(_ben)));
      expect(left, isNot(contains('about ben')));
      expect(left, isNot(contains(r'$of-ben')));
      expect(left, allOf(contains(_hut), contains('about the hut')));
      expect(left, contains(r'$chosen'));
    });

    testWidgets('goes with a chat that is taken out', (tester) async {
      final app = await _open(tester, chosen: {_ben, _hut}, fill: fill);
      await _choose(app);
      await app.tap(_row('Ben Brandt'));
      await app.press('Remove');
      await app.lock();
      final left = await _written(app);
      expect(left, isNot(contains(_ben)));
      expect(left, isNot(contains('about ben')));
      expect(left, contains('about the hut'));
    });

    testWidgets('takes its notice back from the system', (tester) async {
      final app = await _open(tester, chosen: {_ben, _hut});
      (app.phase as Unlocked).content
          .read(noticeLevelProvider.notifier)
          .set(NoticeLevel.full);
      app.account.tell(_ben, [message('invented words')]);
      await tester.pump(NoticeKeeper.pause);
      await app.settle();
      expect(app.notices.lines, [contains('invented words')]);
      await _choose(app);
      await app.tap(_row('Ben Brandt'));
      await app.press('Remove');
      expect(app.notices.shown, isEmpty);
    });

    testWidgets('is not written again by what ends too late', (tester) async {
      final app = await _open(tester, chosen: {_ben, _hut});
      final store = (app.phase as Unlocked).content.read(localStoreProvider);
      await _choose(app);
      await app.tap(_row('Ben Brandt'));
      await app.press('Remove');
      // Such as a recording whose sending has failed with the chat.
      store
        ..['voice:$_ben'] = 'said too late'
        ..['open_chat'] = _ben
        ..['recent_chats'] = '$_ben\n$_hut'
        ..['notices_before:$_hut'] = 'all';
      expect(store.namesWith('voice:'), isEmpty);
      expect(store['open_chat'], isNull);
      expect(store['recent_chats'], _hut);
      expect(store['notices_before:$_hut'], 'all');
    });

    testWidgets('has a recording that is late at the lock', (tester) async {
      final app = await _open(tester, chosen: {_ben});
      final store = (app.phase as Unlocked).content.read(localStoreProvider);
      final closing = Completer<void>();
      app.account.closing = closing.future;
      unawaited(app.controller!.lock());
      await app.until(() => store.limit == null);
      // The account forgets the choice when it closes, which is no reason to
      // lose what somebody has said.
      app.account.keptChats!.chosen = const {};
      store['voice:$_ben'] = 'said at last';
      closing.complete();
      await app.lock();
      expect(await _written(app), contains('said at last'));
    });

    testWidgets('has no copies left that other programs got', (tester) async {
      final app = await _open(tester, chosen: {_ben, _hut});
      app.files.calls.clear();
      await _choose(app);
      await app.tap(_row('Ben Brandt'));
      await app.press('Remove');
      expect(app.files.calls, ['forget'], reason: 'a chat is taken out');
      app.files.calls.clear();
      app.account.state = AccountState.ended;
      await app.settle();
      expect(app.files.calls, ['forget'], reason: 'ended elsewhere');
    });

    testWidgets('goes with a session that was ended elsewhere', (tester) async {
      final app = await _open(tester, chosen: {_ben, _hut}, fill: fill);
      app.account.state = AccountState.ended;
      await app.settle();
      final store = (app.controller!.state as Unlocked).content.read(
        localStoreProvider,
      );
      // At once, because the app may stay open for long.
      expect(store.namesWith(''), isEmpty);
      // What only ends with the lock, such as a recording.
      store['voice:$_ben'] = 'said at last';
      await app.lock();
      final left = await _written(app);
      for (final one in [_ben, _hut, anna, 'about ben', 'said at last']) {
        expect(left, isNot(contains(one)));
      }
    });

    test('goes with its chat, under whatever name', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final store = await LocalStore.open(db);
      for (final name in LocalStore.names) {
        switch (name) {
          case 'account' || 'voices_heard' || 'voices_since':
            break;
          case noticeIdsName:
            store[name] = '{"7":"$_ben","8":"$_hut"}';
          case _ when name.endsWith(':'):
            store['$name$_ben'] = 'about ben';
            store['$name$_hut'] = 'about the hut';
          case _:
            store[name] = '$_ben\n$_hut';
        }
      }
      String all() =>
          [for (final name in store.namesWith('')) '$name ${store[name]}']
              .join('\n');
      expect(all(), contains(_ben));
      final before = all().split('\n').length;
      await forgetOthers(store, {_hut}, old);
      expect(all(), isNot(contains(_ben)));
      expect(all(), isNot(contains('about ben')));
      expect(all().split('\n').where((l) => l.contains(_hut)), isNotEmpty);
      expect(all().split('\n').length, lessThan(before));
      await store.close();
      await db.close();
    });

    test('a chosen thread and an unfinished poll go with the days', () async {
      final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      final store = await LocalStore.open(db);
      await fill(store);
      await forgetOthers(store, {_ben, _hut, '!old:x'}, old);
      expect(store.namesWith('thread:'), hasLength(3));
      await forgetOthers(store, {
        _ben,
        _hut,
        '!old:x',
      }, old.add(const Duration(days: 2)));
      expect(store.namesWith('thread:'), {'thread:$_ben', 'thread:$_hut'});
      expect(store.namesWith('poll'), {
        for (final chat in [_ben, _hut]) ...{'poll:$chat', 'pollChange:$chat'},
      });
      final drafts = PollDrafts(store);
      expect(drafts.of(_ben)!.question, 'about ben');
      expect(drafts.of(_ben, changes: 'key')!.answers, ['one', '']);
      expect(drafts.of(_ben, changes: 'another'), isNull);
      // Each poll that is changed has its own, and its own time.
      const other = PollDraft(question: 'and this one');
      drafts.keep(_ben, other, changes: 'another');
      expect(drafts.of(_ben, changes: 'key')!.question, 'about ben');
      PollDrafts.forgetBefore(
        store,
        DateTime.now().subtract(const Duration(days: 1)),
      );
      expect(drafts.of(_ben), isNull);
      expect(drafts.of(_ben, changes: 'key'), isNull);
      expect(drafts.of(_ben, changes: 'another'), other);
      expect(store.namesWith('poll'), {'pollChange:$_ben'});
      drafts.keep(_ben, null, changes: 'another');
      expect(store.namesWith('poll'), isEmpty);
      await fill(store);
      PollDrafts.forgetBefore(store, old.add(const Duration(days: 1)));
      drafts.leaveChat(_ben);
      expect(store.namesWith('poll'), {'poll:$_hut', 'pollChange:$_hut'});
      // Whatever cannot be read is none.
      for (final odd in ['', '{', '[]', '{"question":1}', 'null']) {
        store['poll:$_hut'] = odd;
        expect(drafts.of(_hut), isNull, reason: odd);
      }
      await db.close();
    });

    test('leaves no copies in the bytes of the file', () async {
      final folder = Directory.systemTemp.createTempSync('bytes-');
      final file = File('${folder.path}/plain.db');
      final db = await databaseFactoryFfi.openDatabase(file.path);
      await db.execute('PRAGMA secure_delete = ON');
      final store = await LocalStore.open(db);
      final random = Random(1);
      final chosen = <String>{};
      for (var i = 0; i < 3000; i++) {
        final isLeft = random.nextInt(3) == 0;
        final chat =
            '!${random.nextInt(1 << 32)}${isLeft ? 'badger' : 'marmot'}:x';
        if (isLeft) chosen.add(chat);
        store['voice:$chat'] = 'x' * (1 + random.nextInt(400));
      }
      await store.settle();
      bool has(String word) =>
          latin1.decode(file.readAsBytesSync()).contains(word);
      expect(has('marmot'), isTrue);
      await forgetOthers(store, chosen, old);
      expect(has('marmot'), isFalse);
      expect(has('badger'), isTrue);
      await db.close();
      folder.deleteSync(recursive: true);
    });

    testWidgets('opens nothing if it cannot be deleted', (tester) async {
      final app = await AppTester.create(tester);
      await app.createVault(
        fill: (main) async {
          await ProfileStore.write(
            main,
            const WorkplaceProfile(KeptDays.seven),
          );
          final store = await LocalStore.open(main);
          store.belongTo(anna);
          await fill(store);
          await store.settle();
          await main.execute(
            'CREATE TRIGGER jam BEFORE DELETE ON local '
            "BEGIN SELECT RAISE(ABORT, 'invented'); END",
          );
        },
      );
      app.newAccount = () {
        final account = FakeAccount();
        return account..keptChats = FakeKeptChats(account);
      };
      await app.start();
      await app.unlock();
      expect(app.phase, isA<AccountNotOpened>());
    });
  });

  Future<void> openAccount(AppTester app) async {
    final context = app.tester.element(find.byType(AppSplit).first);
    ActionScope.registryOf(context).run(AppAction.openAccount);
    await app.settle();
    expect(find.byType(AccountDialog), findsOneWidget);
  }

  group('leaving the device', () {
    Future<void> typeWord(AppTester app) async {
      expect(
        app.tester
            .widget<AppButton>(
              find.widgetWithText(AppButton, 'Sign out and erase'),
            )
            .onPressed,
        isNull,
      );
      await app.tester.enterText(find.byType(EditableText).last, 'ERASE');
      await app.settle();
    }

    Future<AppTester> ask(
      WidgetTester tester, {
      AccountFailure? failure,
    }) async {
      final app = await _open(tester, chosen: {_ben, _hut});
      app.account.failure = failure;
      app.account.calls.clear();
      await openAccount(app);
      expect(find.text('Stored here: 2 chats, 7 days'), findsOneWidget);
      await app.tap(find.text('Erase everything here'));
      // Not the text for whoever has lost the passphrase.
      expect(find.textContaining('neither the passphrase'), findsNothing);
      expect(
        find.textContaining('everything you have not sent'),
        findsOneWidget,
      );
      await typeWord(app);
      return app;
    }

    Future<void> isErased(AppTester app) async {
      await app.until(() => app.phase is FirstStart);
      expect(app.vaultFolder.existsSync(), isFalse);
    }

    testWidgets('signs out and erases in one step', (tester) async {
      final app = await ask(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Sign out and erase'));
      await isErased(app);
      expect(app.account.calls, contains('signOut false'));
    });

    testWidgets('asks again before keys are lost', (tester) async {
      final app = await ask(tester, failure: AccountFailure.keysNotBackedUp);
      await app.press('Sign out and erase');
      expect(app.phase, isA<Unlocked>());
      expect(find.textContaining('only on this device'), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, 'Sign out and erase'));
      await isErased(app);
      expect(
        app.account.calls,
        containsAllInOrder(['signOut false', 'signOut true']),
      );
    });

    testWidgets('works without a server, and says what stays', (tester) async {
      final app = await ask(tester, failure: AccountFailure.unreachable);
      await app.press('Sign out and erase');
      expect(app.phase, isA<Unlocked>());
      expect(
        find.textContaining('goes on listing this device'),
        findsOneWidget,
      );
      expect(find.textContaining('This signs you out'), findsNothing);
      await tester.tap(find.widgetWithText(AppButton, 'Erase everything'));
      await isErased(app);
      expect(
        app.account.calls.where((c) => c.startsWith('signOut')),
        hasLength(1),
      );
    });
  });

  testWidgets('the days can only become fewer', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    await openAccount(app);
    await app.tap(find.text('Keep messages for fewer days'));
    expect(find.text('1 day'), findsOneWidget);
    expect(find.text('7 days'), findsNothing);
    expect(find.text('30 days'), findsNothing);
    final shorten = find.widgetWithText(AppButton, 'Shorten and lock');
    expect(tester.widget<AppButton>(shorten).onPressed, isNull);
    await app.tap(find.text('1 day'));
    await tester.tap(shorten);
    await app.until(() => app.phase is Locked);
    await tester.runAsync(() async {
      final vault = app.controller!.vault;
      final session = await vault.unlockWithPassphrase(testPassphrase);
      final Database main = await session.openDatabase(
        VaultSession.mainDatabase,
      );
      Future<KeptDays> days() async =>
          (await ProfileStore.read(main) as WorkplaceProfile).days;
      expect(await days(), KeptDays.one);
      // Whoever calls it: never more.
      await ProfileStore.shorten(main, KeptDays.thirty);
      expect(await days(), KeptDays.one);
      await session.lock();
    });
  });

  testWidgets('chosen files are named before they are lost', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    (app.phase as Unlocked).content
        .read(waitingFilesProvider)
        .put(
          anna,
          _ben,
          PickedFiles([
            for (final name in ['one.txt', 'two.txt'])
              ChosenFile.ofBytes(name, Uint8List(9)),
          ]),
        );
    await _choose(app);
    await app.tap(_row('Ben Brandt'));
    expect(find.textContaining('2 files you have chosen'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Remove anyway'), findsOneWidget);
  });

  testWidgets('a chat that was never fetched can be taken out', (tester) async {
    final app = await _open(
      tester,
      prepare: (app) {
        app.account.keptChats!
          ..chosen = {'!never:example.org'}
          ..failure = AccountFailure.unreachable;
      },
    );
    await _choose(app);
    final row = find.descendant(
      of: _dialog,
      matching: find.byType(AppPersonRow),
    );
    expect(row, findsOneWidget);
    await app.tap(row);
    await app.press('Remove');
    expect(app.account.keptChats!.chosen, isEmpty);
  });

  testWidgets('of a thousand chats only those in sight are built', (
    tester,
  ) async {
    final app = await _open(
      tester,
      prepare: (app) => app.account.keptChats!.names = [
        for (var i = 1000; i < 2000; i++)
          ChatName('!n$i:example.org', name: 'Chat $i'),
      ],
    );
    await _choose(app);
    final rows = find.descendant(
      of: _dialog,
      matching: find.byType(AppPersonRow, skipOffstage: false),
    );
    expect(rows.evaluate().length, inInclusiveRange(4, 60));
    await tester.scrollUntilVisible(
      _row('Chat 1999'),
      4000,
      scrollable: find
          .descendant(of: _dialog, matching: find.byType(Scrollable))
          .last,
    );
    await app.settle();
    await app.tap(_row('Chat 1999'));
    expect(app.account.keptChats!.chosen, {'!n1999:example.org'});
    // The keyboard finds one of them too.
    await tester.enterText(
      find.descendant(of: _dialog, matching: find.byType(EditableText)),
      '1500',
    );
    await app.settle();
    expect(rows, findsOneWidget);
  });

  testWidgets('older messages are said to be elsewhere', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    await app.tap(find.text('Ben Brandt').first);
    expect(
      find.text('Older messages are on your other devices.'),
      findsOneWidget,
    );
  });

  group('the end of a session closes', () {
    void expectClosed(WidgetTester tester, String what) {
      expect(find.textContaining('You were signed out'), findsOneWidget);
      expect(find.byType(AppDialog), findsNothing, reason: what);
      expect(
        tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
        isFalse,
        reason: what,
      );
      for (final name in _names) {
        expect(find.textContaining(name.name!), findsNothing, reason: what);
      }
    }

    testWidgets('whatever a command has opened', variant: onMac, (
      tester,
    ) async {
      final app = await _open(tester, chosen: {_ben, _hut});
      final opened = <AppAction>{};
      for (final action in AppAction.values) {
        if (action == AppAction.lock) continue;
        await app.tap(find.text('Ben Brandt').first);
        final registry = ActionScope.registryOf(
          tester.element(find.byType(AppSplit).first),
        );
        if (!registry.canRun(action)) continue;
        registry.run(action);
        await app.settle();
        if (tester
            .state<NavigatorState>(find.byType(Navigator).first)
            .canPop()) {
          opened.add(action);
        }
        app.account.state = AccountState.ended;
        await app.settle();
        expectClosed(tester, action.name);
        app.account.state = AccountState.online;
        await app.settle();
      }
      expect(
        opened,
        containsAll([
          AppAction.openAccount,
          AppAction.openPalette,
          AppAction.openWorkplaceChats,
          AppAction.eraseDevice,
        ]),
      );
      expect(opened.length, greaterThan(8), reason: '$opened');
      // Waits until the last cleaning is done.
      await app.lock();
    });

    testWidgets('one above the other, and one that is held', (tester) async {
      final app = await _open(tester, chosen: {_ben, _hut});
      await openAccount(app);
      await app.tap(find.textContaining('Stored here'));
      await app.tap(_row('Ben Brandt'));
      final wait = Completer<void>();
      app.account.keptChats!.delay = wait.future;
      await tester.tap(find.widgetWithText(AppButton, 'Remove'));
      await tester.pump();
      app.account.state = AccountState.ended;
      await app.settle();
      expectClosed(tester, 'held');
      wait.complete();
      await app.settle();
      expectClosed(tester, 'after it is done');
    });
  });

  testWidgets('an ended session has nothing left to delete', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    app.account.state = AccountState.ended;
    await app.settle();
    expect(find.textContaining('are deleted from this device'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Sign in again'), findsOneWidget);
  });

  testWidgets('a personal device knows none of it', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(chats: [chat(_ben, name: 'Ben Brandt')]);
    await app.start();
    await app.unlock();
    final registry = ActionScope.registryOf(
      tester.element(find.byType(AppSplit).first),
    );
    for (final action in AppAction.values.where((a) => a.isForWorkplace)) {
      expect(registry.canRun(action), isFalse, reason: action.name);
    }
    await app.tap(find.text('Ben Brandt').first);
    expect(find.textContaining('on your other devices'), findsNothing);
  });

  for (final (name, size, scale) in [
    ('phone', const Size(360, 640), 2.0),
    ('desktop', desktop, 2.0),
    ('phone', const Size(360, 640), 1.3),
  ]) {
    testWidgets('fits from right to left on a $name at $scale', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final app = await _open(tester, chosen: {_ben});
      app.account.keptChats!.unsent[_ben] = const UnsentWork(messages: 3);
      tester.view.physicalSize = size * 2;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      final content = (app.phase as Unlocked).content;
      await app.showMirrored(
        UncontrolledProviderScope(
          container: content,
          child: const KeptChatsDialog(),
        ),
      );
      await app.picture('chats-mirrored-$name-$scale');
      // Only what is near is built.
      await tester.scrollUntilVisible(
        _row('Ben Brandt'),
        50,
        scrollable: find
            .descendant(of: _dialog, matching: find.byType(Scrollable))
            .last,
      );
      await app.settle();
      final mark = tester.getCenter(find.byType(AppCheckMark).first);
      expect(mark.dx, lessThan(tester.getCenter(_row('Ben Brandt')).dx));
      await app.tap(_row('Ben Brandt'));
      await app.picture('chats-mirrored-question-$name-$scale');
    });
  }
}
