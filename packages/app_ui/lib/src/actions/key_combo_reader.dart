// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether Command is the main modifier here, as on every Apple system.
bool get isApplePlatform =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

KeySystem get keySystem => isApplePlatform
    ? KeySystem.apple
    : switch (defaultTargetPlatform) {
        TargetPlatform.windows => KeySystem.windows,
        TargetPlatform.android => KeySystem.android,
        _ => KeySystem.linux,
      };

/// Whether [event] writes a character with AltGr, which Windows reports as
/// Ctrl and Alt: `@` is typed with it on a German keyboard.
bool isTypedWithAltGr(KeyEvent event, {HardwareKeyboard? keyboard}) {
  final keys = keyboard ?? HardwareKeyboard.instance;
  final typed = event.character;
  return !isApplePlatform &&
      keys.isControlPressed &&
      keys.isAltPressed &&
      typed != null &&
      typed.isNotEmpty &&
      typed.codeUnitAt(0) > 0x20 &&
      typed.codeUnitAt(0) != 0x7F;
}

/// Translates a key press into a [KeyCombo], or null for a modifier alone and
/// for combinations with the Windows or Super key, which belong to the system.
/// Also null for what is typed with AltGr.
KeyCombo? readKeyCombo(KeyEvent event, {HardwareKeyboard? keyboard}) {
  final keys = keyboard ?? HardwareKeyboard.instance;
  if (_modifierKeys.contains(event.logicalKey)) return null;
  if (keys.isMetaPressed && !isApplePlatform) return null;

  if (isTypedWithAltGr(event, keyboard: keys)) return null;

  final held = keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed;
  final name = _keyName(event);
  final key = held ? _latin(name, event.physicalKey) : name;
  if (key == null) return null;
  // Shift only helps to type a symbol: "/" is Shift+7 on a German keyboard.
  // For letters, digits and named keys it is part of the combination.
  final isSymbol =
      key.length == 1 && !RegExp('[\\p{L}\\p{N}]', unicode: true).hasMatch(key);
  return KeyCombo(key, {
    if (isApplePlatform ? keys.isMetaPressed : keys.isControlPressed)
      KeyModifier.primary,
    if (isApplePlatform && keys.isControlPressed) KeyModifier.control,
    if (keys.isAltPressed) KeyModifier.alt,
    if (keys.isShiftPressed && !isSymbol) KeyModifier.shift,
  });
}

/// A Russian or Greek keyboard has other letters. With Ctrl held, a key means
/// there what it means at the same place of a Latin one, as in other apps.
String? _latin(String? name, PhysicalKeyboardKey place) {
  if (name == null || !_foreignLetter.hasMatch(name)) return name;
  final letter = place.usbHidUsage - PhysicalKeyboardKey.keyA.usbHidUsage;
  return letter >= 0 && letter < 26 ? String.fromCharCode(0x41 + letter) : name;
}

final _foreignLetter = RegExp(r'^(?!\p{Script=Latin})\p{L}$', unicode: true);

String? _keyName(KeyEvent event) {
  final label = event.logicalKey.keyLabel;
  if (label == ' ') return 'Space';
  // Some systems report the digit and give the symbol only as the character.
  final typed = event.character;
  if (RegExp(r'^\d$').hasMatch(label) &&
      HardwareKeyboard.instance.isShiftPressed &&
      typed != null &&
      RegExp(r'^[!-/:-@\[-`{-~]$').hasMatch(typed)) {
    return typed;
  }
  // "Arrow Up" becomes "ArrowUp", the form that KeyCombo stores.
  return label.isEmpty ? null : label.replaceAll(' ', '');
}

bool isModifierKey(LogicalKeyboardKey key) => _modifierKeys.contains(key);

final _modifierKeys = {
  LogicalKeyboardKey.shiftLeft,
  LogicalKeyboardKey.shiftRight,
  LogicalKeyboardKey.controlLeft,
  LogicalKeyboardKey.controlRight,
  LogicalKeyboardKey.altLeft,
  LogicalKeyboardKey.altRight,
  LogicalKeyboardKey.altGraph,
  LogicalKeyboardKey.metaLeft,
  LogicalKeyboardKey.metaRight,
  LogicalKeyboardKey.capsLock,
  LogicalKeyboardKey.fn,
};
