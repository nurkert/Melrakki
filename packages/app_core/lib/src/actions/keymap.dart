// SPDX-License-Identifier: AGPL-3.0-or-later
import 'app_action.dart';
import 'key_combo.dart';

/// The result of assigning a combination.
final class KeymapChange {
  const KeymapChange(this.keymap, {this.swappedWith});

  final Keymap keymap;

  /// The action that held the combination before and now has the old one.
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

  /// Gives [action] the [combo]. If another action holds it, the two swap.
  /// Throws [ArgumentError] unless [KeyCombo.isAssignable].
  KeymapChange assign(AppAction action, KeyCombo combo) {
    if (!combo.isAssignable) {
      throw ArgumentError.value(combo, 'combo', 'would collide with typing');
    }
    final holder = actionFor(combo);
    if (holder == action) return KeymapChange(this);
    final next = {..._overrides, action: combo};
    if (holder != null) next[holder] = comboFor(action);
    return KeymapChange(_normalized(next), swappedWith: holder);
  }

  Keymap clear(AppAction action) => _normalized({..._overrides, action: null});

  Keymap _normalized(Map<AppAction, KeyCombo?> overrides) => Keymap._(
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in overrides.entries)
        if (value != key.defaultCombo(isApple: isApple)) key: value,
    }),
    isApple: isApple,
  );
}
