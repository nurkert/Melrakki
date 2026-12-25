// SPDX-License-Identifier: AGPL-3.0-or-later

/// Control characters except the line break, marks that turn the direction of
/// the text around them, and characters without a width.
final _invisible = RegExp(
  '[\\u0000-\\u0009\\u000B-\\u001F\\u007F-\\u009F\\u00AD\\u061C\\u180E\\u200B'
  '\\u200E\\u200F\\u2028-\\u202E\\u2060-\\u206F\\uFEFF]+',
);

/// Whether [text] is one line in which everything can be seen.
bool isVisibleLine(String text) =>
    !text.contains('\n') && !text.contains(_invisible);

/// [text] without anything that cannot be seen, except its line breaks.
String withoutInvisible(String text) => text.replaceAll(_invisible, '');

/// Text that a bridge wrote. Untrusted: shown as plain text, never as markup,
/// and never a reason to do something. Never prints itself, since a bridge can
/// repeat a secret that was entered.
final class BridgeText {
  const BridgeText._(this.value);

  /// Cuts [text] and takes out what is invisible or turns its direction.
  factory BridgeText(String text, {int max = 2000}) {
    var cut = text;
    if (text.length > max) {
      final isInPair = text.codeUnitAt(max - 1) & 0xFC00 == 0xD800;
      cut = text.substring(0, isInPair ? max - 1 : max);
    }
    return BridgeText._(withoutInvisible(cut).trim());
  }

  final String value;

  bool get isEmpty => value.isEmpty;

  @override
  bool operator ==(Object other) => other is BridgeText && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'BridgeText';
}

/// Something secret. Lives in memory only and never prints itself.
final class Secret {
  const Secret(this._value);

  final String _value;

  T use<T>(T Function(String value) body) => body(_value);

  @override
  String toString() => 'Secret';
}
