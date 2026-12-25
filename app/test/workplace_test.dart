// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A workplace device from the user's side: choosing chats, taking them out, and
// what the app itself forgets with them.
import 'dart:async';
import 'dart:io';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app/src/start/profile_store.dart';
import 'package:app/src/workplace/kept_chats.dart';
import 'package:app/src/workplace/kept_chats_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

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

/// The bytes of the main database without encryption, after the lock.
Future<String> _written(
  AppTester app,
) async => (await app.tester.runAsync(() async {
  final vault = await testVault(app.vaultFolder);
  final session = await vault.unlockWithPassphrase(testPassphrase);
  final Database main = await session.openDatabase(VaultSession.mainDatabase);
  // Deleted rows are overwritten, so a copy of the rows says it all.
  expect((await main.rawQuery('PRAGMA secure_delete')).single.values.single, 1);
  final copy = File('${app.root.path}/plain');
  await main.execute("ATTACH DATABASE '${copy.path}' AS plain KEY ''");
  await main.rawQuery("SELECT sqlcipher_export('plain')");
  await main.execute('DETACH DATABASE plain');
  await session.lock();
  await vault.release();
  final bytes = String.fromCharCodes(copy.readAsBytesSync());
  copy.deleteSync();
  return bytes;
}))!;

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
    expect(tester.widget<AppPersonRow>(_row('Hut trip')).text, isNotNull);
    await app.tap(_row('Hut trip'));
    expect(_isChosen(tester, 'Hut trip'), isTrue);
    expect(tester.widget<AppPersonRow>(_row('Hut trip')).text, isNull);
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

  group('what the app remembers', () {
    final old = DateTime.now().subtract(const Duration(days: 9));
    final fresh = DateTime.now().subtract(const Duration(days: 2));
    Future<void> fill(LocalStore store) async {
      store
        ..['open_chat'] = _ben
        ..['invented:$_ben'] = 'about ben'
        ..['invented:$_hut'] = 'about the hut'
        ..['invented_list'] = '$_ben\n$_hut'
        ..[noticeIdsName] = '{"7":"$_ben","8":"$_hut"}'
        ..['voices_heard'] =
            '${old.millisecondsSinceEpoch} \$old\n'
            '${fresh.millisecondsSinceEpoch} \$fresh'
        ..['voices_since'] = '1';
    }

    testWidgets('is gone at the start, on the disk too', (tester) async {
      // The control: with both chats chosen the same search finds it.
      final before = await _open(tester, chosen: {_ben, _hut}, fill: fill);
      await before.lock();
      final all = await _written(before);
      expect(all, allOf(contains(_ben), contains('about ben'), contains(_hut)));
      expect(all, isNot(contains(r'$old')), reason: 'over the limit');
      expect(all, contains(r'$fresh'));
      await before.tester.pumpWidget(const SizedBox());
      await tester.runAsync(before.controller!.vault.release);
      before.container!.dispose();
      before.container = null;

      final app = await _open(tester, chosen: {_hut}, fill: fill);
      await app.lock();
      final left = await _written(app);
      expect(left, isNot(contains(_ben)));
      expect(left, isNot(contains('about ben')));
      expect(left, allOf(contains(_hut), contains('about the hut')));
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

  testWidgets('the account page says what is stored, and erases', (
    tester,
  ) async {
    final app = await _open(tester, chosen: {_ben, _hut});
    final context = tester.element(find.byType(AppSplit).first);
    ActionScope.registryOf(context).run(AppAction.openAccount);
    await app.settle();
    expect(find.byType(AccountDialog), findsOneWidget);
    expect(find.text('Stored here: 2 chats, 7 days'), findsOneWidget);
    await app.tap(find.text('Erase everything here'));
    expect(find.textContaining('Sign out first'), findsOneWidget);
    final erase = find.byType(AppButton).last;
    expect(tester.widget<AppButton>(erase).onPressed, isNull);
    await tester.enterText(find.byType(EditableText).last, 'ERASE');
    await app.settle();
    await tester.tap(erase);
    await app.until(() => app.phase is FirstStart);
    expect(app.vaultFolder.existsSync(), isFalse);
  });

  testWidgets('older messages are said to be elsewhere', (tester) async {
    final app = await _open(tester, chosen: {_ben});
    await app.tap(find.text('Ben Brandt').first);
    expect(
      find.text('Older messages are on your other devices.'),
      findsOneWidget,
    );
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
      final mark = tester.getCenter(find.byType(AppCheckMark).first);
      expect(mark.dx, lessThan(tester.getCenter(_row('Ben Brandt')).dx));
      await app.tap(_row('Ben Brandt'));
      await app.picture('chats-mirrored-question-$name-$scale');
    });
  }
}
