// SPDX-License-Identifier: AGPL-3.0-or-later
import 'app_action.dart';
import 'key_combo.dart';
import 'key_rules.dart';

/// The result of assigning a combination.
final class KeymapChange {
  const KeymapChange(this.keymap, {this.swappedWith});

  final Keymap keymap;

  /// The action that held the combination before. It has the old one now, or
  /// none if there was no old one or it cannot be used for this action.
  final AppAction? swappedWith;
}

/// Which combination runs which action. Immutable; two actions never share one.
final class Keymap {
  const Keymap._(this._overrides, {required this.isApple});

  /// The default binding of every action.
  static const defaults = Keymap._({}, isApple: false);

  /// The same on the systems of Apple, see [AppAction.defaultCombo].
  static const appleDefaults = Keymap._({}, isApple: true);

  /// Restores stored changes. Entries that are unknown, not assignable or
  /// already taken are skipped, so a damaged file never blocks the keyboard.
  factory Keymap.fromJson(Map<String, Object?> json, {bool isApple = false}) {
    final overrides = <AppAction, KeyCombo?>{};
    for (final MapEntry(:key, :value) in json.entries) {
      final action = AppAction.values.asNameMap()[key];
      if (action == null) continue;
      if (value == null) {
        overrides[action] = null;
      } else if (value is String) {
        final combo = KeyCombo.tryParse(value);
        if (combo != null && combo.isAssignable) overrides[action] = combo;
      }
    }
    // Drop overrides until no combination is used twice. Dropping one can
    // bring back a default that collides with another override.
    while (true) {
      final seen = <KeyCombo, AppAction>{};
      AppAction? clash;
      for (final action in AppAction.values) {
        final combo = overrides.containsKey(action)
            ? overrides[action]
            : action.defaultCombo(isApple: isApple);
        if (combo == null) continue;
        final other = seen[combo];
        if (other != null) {
          clash = overrides.containsKey(action) ? action : other;
          break;
        }
        seen[combo] = action;
      }
      if (clash == null) {
        return Keymap._(Map.unmodifiable(overrides), isApple: isApple);
      }
      overrides.remove(clash);
    }
  }

  final Map<AppAction, KeyCombo?> _overrides;

  /// Whose defaults hold where nothing was changed.
  final bool isApple;

  /// Only the differences from the defaults; null means no shortcut.
  Map<String, String?> toJson() => {
    for (final MapEntry(:key, :value) in _overrides.entries)
      key.name: value?.toString(),
  };

  KeyCombo? comboFor(AppAction action) => _overrides.containsKey(action)
      ? _overrides[action]
      : action.defaultCombo(isApple: isApple);

  AppAction? actionFor(KeyCombo combo) {
    for (final action in AppAction.values) {
      if (comboFor(action) == combo) return action;
    }
    return null;
  }

  /// Whether [action] has another combination than at first.
  bool isChanged(AppAction action) => _overrides.containsKey(action);

  /// Gives [action] the [combo]. If another action holds it, the two swap,
  /// unless that one could not use the old combination on this [system].
  /// Throws [ArgumentError] unless [KeyCombo.isAssignable].
  KeymapChange assign(AppAction action, KeyCombo combo, {KeySystem? system}) {
    if (!combo.isAssignable) {
      throw ArgumentError.value(combo, 'combo', 'would collide with typing');
    }
    final holder = actionFor(combo);
    if (holder == action) return KeymapChange(this);
    final next = {..._overrides, action: combo};
    if (holder != null) {
      final old = comboFor(action);
      final isUsable =
          old != null &&
          (system == null || problemOf(holder, old, system) == null);
      next[holder] = isUsable ? old : null;
    }
    return KeymapChange(_normalized(next), swappedWith: holder);
  }

  /// Gives [action] what it had at first. Swaps like [assign].
  KeymapChange restore(AppAction action, {KeySystem? system}) =>
      switch (action.defaultCombo(isApple: isApple)) {
        null => KeymapChange(clear(action)),
        final combo => assign(action, combo, system: system),
      };

  Keymap clear(AppAction action) => _normalized({..._overrides, action: null});

  Keymap _normalized(Map<AppAction, KeyCombo?> overrides) => Keymap._(
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in overrides.entries)
        if (value != key.defaultCombo(isApple: isApple)) key: value,
    }),
    isApple: isApple,
  );
}
