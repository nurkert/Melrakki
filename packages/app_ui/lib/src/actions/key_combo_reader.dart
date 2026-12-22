// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether Command is the main modifier here, as on every Apple system.
bool get isApplePlatform =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Translates a key press into a [KeyCombo], or null for a modifier alone and
/// for combinations with the Windows or Super key, which belong to the system.
KeyCombo? readKeyCombo(KeyEvent event, {HardwareKeyboard? keyboard}) {
  final keys = keyboard ?? HardwareKeyboard.instance;
  if (_modifierKeys.contains(event.logicalKey)) return null;
  if (keys.isMetaPressed && !isApplePlatform) return null;

  final key = _keyName(event);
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
