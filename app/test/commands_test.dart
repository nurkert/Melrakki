// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:app/src/commands/shortcuts.dart';
import 'package:app/src/commands/shortcuts_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

FakeAccount _account() => FakeAccount(
  chats: [
    chat('a', name: 'Ben Brandt', last: message('last')),
    chat('b', name: 'Mira', people: ['Mira']),
    chat('c', name: 'Cabin', people: ['Mira', 'Lena Ott'], isDirect: false),
  ],
  messages: {
    'a': [message('newest text'), message('older text')],
    'b': [message('other text', sender: mira)],
    'c': [message('group text', sender: mira)],
  },
);

final _palette = find.byWidgetPredicate((w) => w is AppPalette);
final _composer = find.descendant(
  of: find.byType(AppComposer),
  matching: find.byType(EditableText),
);

String _typed(WidgetTester tester) =>
    tester.widget<EditableText>(_composer).controller.text;

Future<AppTester> _open(
  WidgetTester tester, {
  Size size = desktop,
  FakeAccount? account,
}) async {
  final app = await AppTester.create(tester);
  await app.createVault();
  app.account = account ?? _account();
  await app.start(size: size);
  await app.unlock();
  return app;
}

/// Presses [key] with what is [held].
Future<void> _keys(
  AppTester app,
  LogicalKeyboardKey key, [
  List<LogicalKeyboardKey> held = const [],
]) async {
  final tester = app.tester;
  for (final k in held) {
    await tester.sendKeyDownEvent(k);
  }
  await tester.sendKeyEvent(key);
  for (final k in held.reversed) {
    await tester.sendKeyUpEvent(k);
  }
  await app.settle();
}

const _control = LogicalKeyboardKey.controlLeft;
const _alt = LogicalKeyboardKey.altLeft;
const _shift = LogicalKeyboardKey.shiftLeft;

Future<void> _openPalette(AppTester app, [String text = '']) async {
  await _keys(app, LogicalKeyboardKey.keyK, [_control]);
  expect(_palette, findsOneWidget);
  if (text.isNotEmpty) await _type(app, text);
}

Future<void> _type(AppTester app, String text) async {
  await app.tester.enterText(
    find.descendant(of: _palette, matching: find.byType(EditableText)),
    text,
  );
  await app.settle();
}

ActionRegistry _registry(AppTester app) =>
    ActionScope.registryOf(app.tester.element(find.byType(AppStage)));

void main() {
  group('palette', () {
    testApp('opens a chat and gives its field the keyboard', (tester) async {
      final app = await _open(tester);
      await _openPalette(app, 'mira');
      await _keys(app, LogicalKeyboardKey.enter);
      expect(_palette, findsNothing);
      expect(find.text('other text'), findsWidgets);
      tester.testTextInput.enterText('goes here');
      await tester.pump();
      expect(_typed(tester), 'goes here');
    });

    testApp('a field loses nothing while it opens and closes', (tester) async {
      final app = await _open(tester);
      await app.tap(find.text('Ben Brandt').first);
      await tester.enterText(_composer, 'half a sentence');
      tester.widget<EditableText>(_composer).controller.selection =
          const TextSelection(baseOffset: 2, extentOffset: 6);
      await tester.pump();
      for (final close in [
        () => _keys(app, LogicalKeyboardKey.escape),
        () => _keys(app, LogicalKeyboardKey.keyK, [_control]),
      ]) {
        await _openPalette(app, 'something');
        await close();
        expect(_palette, findsNothing);
        final field = tester.widget<EditableText>(_composer);
        expect(field.controller.text, 'half a sentence');
        expect(
          field.controller.selection,
          const TextSelection(baseOffset: 2, extentOffset: 6),
        );
        expect(field.focusNode.hasPrimaryFocus, isTrue);
      }
      expect(app.account.timelines['a']!.calls, isNot(contains('send')));
    });

    testApp('runs a command for the message that had the keyboard', (
      tester,
    ) async {
      final app = await _open(tester);
      await app.tap(find.text('Ben Brandt').first);
      // Up from the empty field: to the newest message, then the older one.
      await _keys(app, LogicalKeyboardKey.keyK, [_alt]);
      await _keys(app, LogicalKeyboardKey.keyK, [_alt]);
      await _openPalette(app, 'reply');
      await _keys(app, LogicalKeyboardKey.enter);
      expect(
        find.descendant(
          of: find.byType(AppReplyBar),
          matching: find.text('older text'),
        ),
        findsOneWidget,
      );
    });

    testApp('offers only what can be done, and all of it runs', (tester) async {
      final app = await _open(tester);
      await app.tap(find.text('Ben Brandt').first);
      await _keys(app, LogicalKeyboardKey.keyK, [_alt]);
      final registry = _registry(app);
      final possible = registry.possible.toList();
      expect(possible, contains(AppAction.copyMessage));
      expect(possible, isNot(contains(AppAction.openPins)));
      await _openPalette(app);
      // Behind it nothing answers to keys.
      expect(registry.canRun(AppAction.copyMessage), isFalse);
      final offered = tester
          .widget<AppPalette<Object?>>(_palette)
          .entriesFor('')
          .length;
      // Two other chats. Without itself and the way back.
      expect(
        offered,
        2 +
            possible
                .where(
                  (a) => a != AppAction.openPalette && a != AppAction.goBack,
                )
                .length,
      );
      await _keys(app, LogicalKeyboardKey.escape);
    });

    testApp('says when a command cannot run any more', (tester) async {
      final app = await _open(tester);
      final own = message('mine', sender: anna);
      app.account.timelines['a'] = FakeTimeline([own]);
      await app.tap(find.text('Ben Brandt').first);
      await _keys(app, LogicalKeyboardKey.keyK, [_alt]);
      await _openPalette(app, 'copy');
      await app.account.timelines['a']!.delete(own.id);
      await app.settle();
      await _keys(app, LogicalKeyboardKey.enter);
      // It waits a moment for the screen behind.
      await app.settle();
      await app.settle();
      expect(find.text('That is not possible any more.'), findsOneWidget);
    });

    testApp('goes round with the arrows and by pages', (tester) async {
      final app = await _open(tester);
      await _openPalette(app);
      bool isMarked(int i) => tester
          .widgetList<AppPressable>(
            find.descendant(
              of: _palette,
              matching: find.byWidgetPredicate(
                (w) => w is AppPressable && w.selected != null,
              ),
            ),
          )
          .elementAt(i)
          .selected!;
      expect(isMarked(0), isTrue);
      await _keys(app, LogicalKeyboardKey.arrowDown);
      expect(isMarked(1), isTrue);
      await _keys(app, LogicalKeyboardKey.arrowUp);
      await _keys(app, LogicalKeyboardKey.arrowUp);
      expect(isMarked(0), isFalse);
      await _keys(app, LogicalKeyboardKey.arrowDown);
      expect(isMarked(0), isTrue);
      await _keys(app, LogicalKeyboardKey.pageDown);
      expect(isMarked(0), isFalse);
      expect(isMarked(1), isFalse);
      await _keys(app, LogicalKeyboardKey.pageUp);
      expect(isMarked(0), isTrue);
    });

    testApp('leads on to messages and people, and asks no server itself', (
      tester,
    ) async {
      final app = await _open(tester);
      final before = [...app.account.directory.calls];
      await _openPalette(app, 'zebra');
      expect(app.account.directory.calls, before);
      expect(app.account.search.calls, isEmpty);
      await app.tap(find.text('Search messages for “zebra”'));
      expect(_palette, findsNothing);
      expect(app.account.search.calls, ['find zebra']);

      await _openPalette(app, 'zoe');
      await app.tap(find.text('New chat with “zoe”'));
      expect(find.text('New chat'), findsWidgets);
      expect(find.text('zoe'), findsOneWidget);
    });

    testApp('one letter leads to people only', (tester) async {
      final app = await _open(tester);
      await _openPalette(app, 'q');
      expect(find.text('New chat with “q”'), findsOneWidget);
      expect(find.textContaining('Search messages for'), findsNothing);
    });

    testApp('shortens what was pasted', (tester) async {
      final app = await _open(tester);
      final pasted = 'begin ${'middle ' * 150}end';
      await _openPalette(app, pasted);
      final title = tester
          .widget<Text>(find.textContaining('Search messages for'))
          .data!;
      expect(title.length, lessThan(90));
      expect(title, allOf(contains('begin'), contains('…'), contains('end”')));
      await app.tap(find.textContaining('Search messages for'));
      expect(app.account.search.calls, ['find ${pasted.trim()}']);
    });

    testApp('says what Enter takes, and when nothing was found', (
      tester,
    ) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          if (message case {'data': {'message': final String text}}) {
            said.add(text);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
      final app = await _open(tester);
      await _openPalette(app, 'mira');
      await tester.pump(AppDurations.hint);
      expect(said.last, 'Mira, chat, 1 of 4');
      await _type(app, 'zebra');
      await tester.pump(AppDurations.hint);
      expect(
        said.last,
        'No chat or command matches. Search messages for “zebra”, 1 of 2',
      );
    });

    testApp('a long name of a member leaves the chat its title', (
      tester,
    ) async {
      const name =
          'Maximiliane Alexandra von Hohenlohe-Langenburg (Hausverwaltung)';
      final app = await _open(
        tester,
        size: const Size(360, 740),
        account: FakeAccount(
          chats: [
            chat('c', name: 'Cabin', people: ['Mira', name], isDirect: false),
          ],
        ),
      );
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _keysless(app, 'Account');
      await app.tap(find.text('Commands'));
      await app.settle();
      await _type(app, 'hohenlohe');
      final title = find.descendant(of: _palette, matching: find.text('Cabin'));
      expect(tester.getSize(title).width, greaterThan(40));
      expect(
        tester.getTopLeft(find.textContaining('Maximiliane')).dy,
        greaterThan(tester.getTopLeft(title).dy),
      );
    }, platform: TargetPlatform.android);

    testApp('locking closes it', (tester) async {
      final app = await _open(tester);
      await _openPalette(app, 'mira');
      await app.lock();
      expect(_palette, findsNothing);
      await app.unlock();
      expect(_palette, findsNothing);
    });

    testApp('on a phone it is a row in the account', (tester) async {
      final app = await _open(tester, size: phone);
      await _keysless(app, 'Account');
      expect(find.text('Keyboard shortcuts'), findsNothing);
      await app.tap(find.text('Commands'));
      await app.settle();
      expect(_palette, findsOneWidget);
      await _type(app, 'cabin');
      await app.tap(find.text('Cabin').last);
      expect(find.text('group text'), findsWidgets);
    }, platform: TargetPlatform.android);
  });

  group('shortcuts', () {
    Finder recorder(AppAction action) => find.descendant(
      of: find.byKey(ValueKey(action)),
      matching: find.byType(AppKeyRecorder),
    );
    Keymap keymap(AppTester app) =>
        app.container!.read(shortcutsProvider).keymap;
    Future<void> openEditor(AppTester app) async {
      _registry(app).run(AppAction.openShortcuts);
      await app.settle();
      expect(find.byType(ShortcutsDialog), findsOneWidget);
    }

    testApp('the keyboard is in its filter', (tester) async {
      final app = await _open(tester);
      await openEditor(app);
      tester.testTextInput.enterText('mute');
      await app.settle();
      expect(recorder(AppAction.muteChat), findsOneWidget);
      expect(recorder(AppAction.openPalette), findsNothing);
    });

    testApp('says that it records, and how that ends', (tester) async {
      final app = await _open(tester);
      await openEditor(app);
      await app.tap(recorder(AppAction.openPalette));
      expect(
        find.text(
          'Press the new keys for “Find and run anything”. '
          'Esc cancels, Backspace removes the shortcut.',
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<AppKeyRecorder>(recorder(AppAction.openPalette)).label,
        'Find and run anything, Press the keys',
      );
    });

    testApp('a new combination works at once, everywhere', (tester) async {
      final app = await _open(tester);
      await openEditor(app);
      await app.tap(recorder(AppAction.openPalette));
      expect(find.text('Press the keys'), findsOneWidget);
      await _keys(app, LogicalKeyboardKey.keyJ, [_control, _shift]);
      expect(
        find.text('“Find and run anything” is now on Ctrl\u00a0Shift\u00a0J.'),
        findsOneWidget,
      );
      await _keys(app, LogicalKeyboardKey.escape);
      expect(find.byType(ShortcutsDialog), findsNothing);

      await _keys(app, LogicalKeyboardKey.keyK, [_control]);
      expect(_palette, findsNothing);
      await _keys(app, LogicalKeyboardKey.keyJ, [_control, _shift]);
      expect(_palette, findsOneWidget);
    });

    testApp('swapped with the one that had it, then both work', (tester) async {
      final app = await _open(tester);
      final lockKeys = keymap(app).comboFor(AppAction.lock)!;
      await openEditor(app);
      await app.tap(recorder(AppAction.openPalette));
      await _keys(app, LogicalKeyboardKey.keyE, [_control]);
      expect(
        find.text('Swapped: “New chat” now has Ctrl\u00a0K.'),
        findsOneWidget,
      );
      expect(keymap(app).comboFor(AppAction.lock), lockKeys);
      await _keys(app, LogicalKeyboardKey.escape);
      // Tooltips read the same.
      expect(
        tester
            .widgetList<AppIconButton>(find.byType(AppIconButton))
            .firstWhere((b) => b.label == 'New chat')
            .shortcut,
        ['Ctrl', 'K'],
      );
      await _keys(app, LogicalKeyboardKey.keyE, [_control]);
      expect(_palette, findsOneWidget);
      await _keys(app, LogicalKeyboardKey.escape);
      await _keys(app, LogicalKeyboardKey.keyK, [_control]);
      expect(_palette, findsNothing);
      expect(find.byType(AppDialog), findsOneWidget);
    });

    testApp('no command runs while keys are recorded', (tester) async {
      final app = await _open(tester);
      await openEditor(app);
      final lock = keymap(app).comboFor(AppAction.lock)!;
      expect('$lock', 'primary+shift+L');
      await app.tap(recorder(AppAction.muteChat));
      await _keys(app, LogicalKeyboardKey.keyL, [_control, _shift]);
      expect(app.phase, isA<Unlocked>());
      expect(keymap(app).actionFor(lock), AppAction.muteChat);
    });

    testApp('keys that cannot be used say why and change nothing', (
      tester,
    ) async {
      final app = await _open(tester);
      await openEditor(app);
      final before = keymap(app);
      await app.tap(recorder(AppAction.muteChat));
      for (final (key, held, words) in [
        (LogicalKeyboardKey.keyX, <LogicalKeyboardKey>[], 'collides'),
        (LogicalKeyboardKey.tab, <LogicalKeyboardKey>[], 'collides'),
        (LogicalKeyboardKey.keyV, [_control], 'Text fields need'),
        (LogicalKeyboardKey.f4, [_alt], 'The system uses'),
        (LogicalKeyboardKey.keyQ, [_control, _alt], 'like AltGr'),
      ]) {
        await _keys(app, key, held);
        expect(find.textContaining(words), findsOneWidget, reason: words);
        expect(keymap(app), same(before));
      }
      // Still waiting. Esc ends only that.
      expect(find.text('Press the keys'), findsOneWidget);
      await _keys(app, LogicalKeyboardKey.escape);
      expect(find.text('Press the keys'), findsNothing);
      expect(find.text('Nothing changed.'), findsOneWidget);
      expect(find.byType(ShortcutsDialog), findsOneWidget);
      expect(app.container!.read(shortcutsProvider).isRecording, isFalse);
    });

    testApp('waiting long says that the system may keep the keys', (
      tester,
    ) async {
      final app = await _open(tester);
      await openEditor(app);
      await app.tap(recorder(AppAction.muteChat));
      await tester.pump(AppDurations.wait);
      await tester.pump();
      expect(find.textContaining('Nothing arrives?'), findsOneWidget);
    });

    testApp('removes one, restores it, resets all and brings it back', (
      tester,
    ) async {
      final app = await _open(tester);
      final first = keymap(app).comboFor(AppAction.muteChat);
      await openEditor(app);
      await app.tap(recorder(AppAction.muteChat));
      await _keys(app, LogicalKeyboardKey.backspace);
      expect(keymap(app).comboFor(AppAction.muteChat), isNull);
      expect(find.text('none'), findsOneWidget);
      await app.tap(
        find.descendant(
          of: find.byKey(const ValueKey(AppAction.muteChat)),
          matching: find.byType(AppIconButton),
        ),
      );
      expect(keymap(app).comboFor(AppAction.muteChat), first);

      await app.tap(recorder(AppAction.muteChat));
      await _keys(app, LogicalKeyboardKey.delete);
      await app.press('Reset all');
      expect(keymap(app).comboFor(AppAction.muteChat), first);
      await app.press('Undo');
      expect(keymap(app).comboFor(AppAction.muteChat), isNull);
    });

    testApp('are kept over a lock and a sign-out, and not before unlocking', (
      tester,
    ) async {
      final app = await _open(tester);
      await openEditor(app);
      await app.tap(recorder(AppAction.openPalette));
      await _keys(app, LogicalKeyboardKey.keyJ, [_control, _shift]);
      app.newAccount = _account;
      await app.lock();
      expect('${keymap(app).comboFor(AppAction.openPalette)}', 'primary+K');
      await app.unlock();
      expect(
        '${keymap(app).comboFor(AppAction.openPalette)}',
        'primary+shift+J',
      );
      app.account.state = AccountState.signedOut;
      await app.settle();
      expect(
        '${keymap(app).comboFor(AppAction.openPalette)}',
        'primary+shift+J',
      );
    });

    testApp('locking while recording leaves nothing behind', (tester) async {
      final app = await _open(tester);
      await openEditor(app);
      await app.tap(recorder(AppAction.muteChat));
      app.newAccount = _account;
      await app.lock();
      expect(app.container!.read(shortcutsProvider).isRecording, isFalse);
      await app.unlock();
      await _openPalette(app);
    });

    testApp('only commands that something offers are listed', (tester) async {
      final app = await _open(tester);
      await openEditor(app);
      expect(find.byKey(const ValueKey(AppAction.highlightLane)), findsNothing);
      expect(find.byKey(const ValueKey(AppAction.searchChat)), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, 'mute');
      await app.settle();
      expect(find.byType(AppKeyRecorder), findsOneWidget);
    });
  });

  testApp('every offered command has a place that runs it', (tester) async {
    final app = await _open(tester);
    await app.tap(find.text('Ben Brandt').first);
    final registry = _registry(app);
    for (final action in AppAction.values) {
      // The way back and the toast come and go.
      if (action == AppAction.goBack || action == AppAction.undo) continue;
      if (action.isForWindow) continue;
      // These belong to a picture in large, see media_test.dart.
      if (const {
        AppAction.zoomIn,
        AppAction.zoomOut,
        AppAction.zoomToFit,
      }.contains(action)) {
        continue;
      }
      expect(
        registry.isRegistered(action),
        action.isOffered,
        reason: action.name,
      );
    }
  });
}

Future<void> _keysless(AppTester app, String label) async {
  await app.tap(
    find.byWidgetPredicate((w) => w is AppIconButton && w.label == label),
  );
}
