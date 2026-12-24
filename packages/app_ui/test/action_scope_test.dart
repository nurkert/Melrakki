// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _apple = TargetPlatformVariant({TargetPlatform.macOS});
const _linux = TargetPlatformVariant({TargetPlatform.linux});

Future<void> press(
  WidgetTester tester,
  List<LogicalKeyboardKey> held,
  LogicalKeyboardKey key, {
  String? character,
  PhysicalKeyboardKey? place,
}) async {
  for (final k in held) {
    await tester.sendKeyDownEvent(k);
  }
  await tester.sendKeyDownEvent(key, character: character, physicalKey: place);
  await tester.sendKeyUpEvent(key, physicalKey: place);
  for (final k in held.reversed) {
    await tester.sendKeyUpEvent(k);
  }
}

void main() {
  late ActionRegistry actions;
  late List<AppAction> ran;

  Widget app({Keymap keymap = Keymap.defaults, bool enabled = true}) =>
      Directionality(
        textDirection: TextDirection.ltr,
        child: ActionScope(
          registry: actions,
          keymap: keymap,
          enabled: enabled,
          child: const Focus(autofocus: true, child: SizedBox()),
        ),
      );

  setUp(() {
    ran = [];
    actions = ActionRegistry();
    for (final action in AppAction.values) {
      actions.register(action, () => ran.add(action));
    }
  });

  testWidgets('Command is the main modifier on Apple systems', (tester) async {
    await tester.pumpWidget(app());
    await press(tester, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.keyK);
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
    ], LogicalKeyboardKey.keyK);
    expect(ran, [AppAction.openPalette]);
  }, variant: _apple);

  testWidgets('Ctrl is the main modifier elsewhere', (tester) async {
    await tester.pumpWidget(app());
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
    ], LogicalKeyboardKey.keyK);
    await press(tester, [LogicalKeyboardKey.metaLeft], LogicalKeyboardKey.keyK);
    expect(ran, [AppAction.openPalette]);
  }, variant: _linux);

  testWidgets('named keys and several modifiers work', (tester) async {
    await tester.pumpWidget(app());
    await press(tester, [
      LogicalKeyboardKey.altLeft,
    ], LogicalKeyboardKey.arrowDown);
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
    ], LogicalKeyboardKey.keyL);
    expect(ran, [AppAction.nextConversation, AppAction.lock]);
  }, variant: _linux);

  testWidgets('a slash typed as Shift+7 is still a slash', (tester) async {
    await tester.pumpWidget(app());
    const held = [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.shiftLeft];
    await press(tester, held, LogicalKeyboardKey.digit7, character: '/');
    await press(tester, held, LogicalKeyboardKey.slash);
    expect(ran, [AppAction.openShortcuts, AppAction.openShortcuts]);
  }, variant: _linux);

  testWidgets('typing never runs an action', (tester) async {
    await tester.pumpWidget(app());
    await press(tester, [], LogicalKeyboardKey.keyK);
    await press(tester, [
      LogicalKeyboardKey.shiftLeft,
    ], LogicalKeyboardKey.keyK);
    expect(ran, isEmpty);
  });

  for (final (language, letter) in [('Russian', 0x043B), ('Greek', 0x03BA)]) {
    testWidgets('a $language keyboard means the place of the key', (
      tester,
    ) async {
      final event = KeyDownEvent(
        logicalKey: LogicalKeyboardKey(letter),
        physicalKey: PhysicalKeyboardKey.keyK,
        character: String.fromCharCode(letter),
        timeStamp: Duration.zero,
      );
      // Typed alone it stays what it is.
      expect(
        '${readKeyCombo(event)}',
        String.fromCharCode(letter).toUpperCase(),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      expect('${readKeyCombo(event)}', 'primary+K');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }, variant: _linux);
  }

  testWidgets('German letters stay themselves', (tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    expect(
      '${readKeyCombo(const KeyDownEvent(logicalKey: LogicalKeyboardKey(0xE4), physicalKey: PhysicalKeyboardKey.quote, timeStamp: Duration.zero))}',
      'primary+Ä',
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }, variant: _linux);

  testWidgets('a French keyboard runs what is printed on the key', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    // A stands where others have Q.
    await press(
      tester,
      [LogicalKeyboardKey.altLeft],
      LogicalKeyboardKey.keyA,
      place: PhysicalKeyboardKey.keyQ,
    );
    expect(ran, [AppAction.reply]);
  }, variant: _linux);

  for (final (key, character) in [
    (LogicalKeyboardKey.keyQ, '@'),
    (LogicalKeyboardKey.keyE, '€'),
  ]) {
    testWidgets('$character with AltGr is typed', (tester) async {
      final typed = Keymap.fromJson({'reply': 'primary+alt+${key.keyLabel}'});
      await tester.pumpWidget(app(keymap: typed));
      const altGr = [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altRight,
      ];
      await press(tester, altGr, key, character: character);
      expect(ran, isEmpty);
      await press(tester, altGr, key, character: '');
      expect(ran, [AppAction.reply]);
    }, variant: const TargetPlatformVariant({TargetPlatform.windows}));
  }

  testWidgets('holding the keys runs the action once', (tester) async {
    await tester.pumpWidget(app());
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
    expect(await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyK), isTrue);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(ran, [AppAction.openPalette]);
  }, variant: _linux);

  testWidgets('a changed binding applies at once', (tester) async {
    await tester.pumpWidget(app());
    final keymap = Keymap.defaults
        .assign(AppAction.openPalette, KeyCombo('P', {KeyModifier.primary}))
        .keymap;
    await tester.pumpWidget(app(keymap: keymap));
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
    ], LogicalKeyboardKey.keyK);
    expect(ran, isEmpty);
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
    ], LogicalKeyboardKey.keyP);
    expect(ran, [AppAction.openPalette]);
  }, variant: _linux);

  testWidgets('nothing runs while switched off or after removal', (
    tester,
  ) async {
    await tester.pumpWidget(app(enabled: false));
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
    ], LogicalKeyboardKey.keyK);
    await tester.pumpWidget(const SizedBox());
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
    ], LogicalKeyboardKey.keyK);
    expect(ran, isEmpty);
  }, variant: _linux);
}
