// SPDX-License-Identifier: AGPL-3.0-or-later
import 'app_action.dart';
import 'key_combo.dart';

/// A family of systems with the same habits on the keyboard.
enum KeySystem {
  apple,
  linux,
  windows,
  android;

  bool get isApple => this == apple;
}

/// Why a combination cannot be used for an action.
enum ComboProblem {
  /// Without Ctrl, Command or Alt it would be typed.
  collidesWithTyping,

  /// These keys write a character, such as `@`.
  typesCharacter,

  /// Text fields need it, such as copying.
  editsText,

  /// The system answers to it before any app does.
  ownedBySystem,
}

/// Why [combo] cannot run [action], or null if it can. The default of an
/// action is always allowed for it, such as Ctrl+C for copying a message.
///
/// What a system keeps is a list, not a question to it: a desktop can be set
/// up in another way, and then some keys simply never arrive.
ComboProblem? problemOf(AppAction action, KeyCombo combo, KeySystem system) {
  if (!combo.isAssignable) return ComboProblem.collidesWithTyping;
  if (combo == action.defaultCombo(isApple: system.isApple)) return null;
  if (_owned[system]!.contains('$combo')) return ComboProblem.ownedBySystem;
  if (_types(combo, system)) return ComboProblem.typesCharacter;
  return _edits(combo, system) ? ComboProblem.editsText : null;
}

bool _types(KeyCombo combo, KeySystem system) {
  final KeyCombo(:key, :modifiers) = combo;
  // "Space" writes something as well.
  if (key.length > 1 && key != 'Space') return false;
  if (!modifiers.contains(KeyModifier.alt)) return false;
  final hasControl = modifiers.contains(KeyModifier.primary);
  return system.isApple
      ? !hasControl && !modifiers.contains(KeyModifier.control)
      // The same as the key AltGr on Windows.
      : hasControl;
}

bool _edits(KeyCombo combo, KeySystem system) {
  final KeyCombo(:key, :modifiers) = combo;
  final held = modifiers.difference({KeyModifier.shift});
  final isShifted = modifiers.contains(KeyModifier.shift);
  if (held.length != 1) return false;
  const sideways = {'ArrowLeft', 'ArrowRight'};
  const deleting = {'Backspace', 'Delete'};
  const upAndDown = {'ArrowUp', 'ArrowDown'};
  return switch (held.single) {
    KeyModifier.primary =>
      sideways.contains(key) ||
          deleting.contains(key) ||
          key == 'Z' ||
          !isShifted && const {'A', 'C', 'V', 'X'}.contains(key) ||
          !isShifted && !system.isApple && key == 'Y' ||
          system.isApple && upAndDown.contains(key),
    // From Emacs, in every text field of Apple systems: to the start or the
    // end of a line, one character on or back, and deleting.
    KeyModifier.control => 'ABDEFHKNPT'.split('').contains(key),
    // Jumps over a word on Apple systems.
    KeyModifier.alt =>
      system.isApple && (sideways.contains(key) || deleting.contains(key)),
    _ => false,
  };
}

final _owned = {
  KeySystem.apple: {
    for (final key in ['Q', 'H', 'M', 'Tab', 'Space', '`']) 'primary+$key',
    for (final key in ['Escape', 'H', 'M', 'D']) 'primary+alt+$key',
    for (final key in ['3', '4', '5']) 'primary+shift+$key',
    for (final key in ['Q', 'F', 'Space']) 'primary+control+$key',
    for (final key in [
      'ArrowUp',
      'ArrowDown',
      'ArrowLeft',
      'ArrowRight',
      'Space',
      for (var i = 1; i <= 8; i++) 'F$i',
    ])
      'control+$key',
    'F11',
  },
  KeySystem.linux: {
    for (final key in [
      'Tab',
      'Escape',
      'Space',
      for (final i in [1, 2, 4, 7, 8, 10]) 'F$i',
    ])
      'alt+$key',
    for (final key in [
      'Delete',
      'Escape',
      'Tab',
      'ArrowUp',
      'ArrowDown',
      'ArrowLeft',
      'ArrowRight',
      for (var i = 1; i <= 12; i++) 'F$i',
    ])
      'primary+alt+$key',
    'primary+shift+U',
  },
  KeySystem.windows: {
    for (final key in ['Tab', 'Escape', 'Space', 'F4']) 'alt+$key',
    for (final key in ['Delete', 'Tab']) 'primary+alt+$key',
    'primary+Escape',
    'primary+shift+Escape',
    'F12',
  },
  KeySystem.android: {
    for (final key in ['Tab', 'Escape']) 'alt+$key',
  },
};
