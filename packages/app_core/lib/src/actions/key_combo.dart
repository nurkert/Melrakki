// SPDX-License-Identifier: AGPL-3.0-or-later

/// A modifier. [primary] is Command on Apple systems and Ctrl elsewhere.
enum KeyModifier { primary, control, alt, shift }

/// A key with its modifiers, independent of the interface toolkit.
///
/// [key] is the logical key, so a binding follows the keyboard layout: an
/// upper-case character such as `K` or `/`, or a name such as `ArrowUp`.
final class KeyCombo {
  KeyCombo(String key, [Set<KeyModifier> modifiers = const {}])
    : key = key.length == 1 ? key.toUpperCase() : key,
      modifiers = Set.unmodifiable(modifiers) {
    if (key.isEmpty) throw ArgumentError.value(key, 'key', 'must not be empty');
  }

  /// Reads the stored form, for example `primary+shift+F`. Returns null if
  /// the text is not valid, because it may come from an edited or newer file.
  static KeyCombo? tryParse(String text) {
    final parts = text.split('+');
    // "primary++" is the plus key.
    final plus = text.endsWith('++') || text == '+';
    if (plus) {
      parts
        ..removeLast()
        ..removeLast()
        ..add('+');
    }
    if (parts.any((p) => p.isEmpty)) return null;
    final modifiers = <KeyModifier>{};
    for (final name in parts.take(parts.length - 1)) {
      final modifier = KeyModifier.values.asNameMap()[name];
      if (modifier == null || !modifiers.add(modifier)) return null;
    }
    return KeyCombo(parts.last, modifiers);
  }

  final String key;
  final Set<KeyModifier> modifiers;

  /// Whether a person may assign this. Anything else would collide with typing.
  bool get isAssignable =>
      modifiers.any((m) => m != KeyModifier.shift) ||
      RegExp(r'^(F([1-9]|1\d|2[0-4])|PageUp|PageDown)$').hasMatch(key);

  /// The stored form. Modifiers always appear in the same order.
  @override
  String toString() => [
    for (final m in KeyModifier.values)
      if (modifiers.contains(m)) m.name,
    key,
  ].join('+');

  @override
  bool operator ==(Object other) =>
      other is KeyCombo && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;
}
