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
}) async {
  for (final k in held) {
    await tester.sendKeyDownEvent(k);
  }
  await tester.sendKeyDownEvent(key, character: character);
  await tester.sendKeyUpEvent(key);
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
