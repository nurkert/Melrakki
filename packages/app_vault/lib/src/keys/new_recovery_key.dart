// SPDX-License-Identifier: AGPL-3.0-or-later
import 'recovery_key.dart';

/// A recovery key that exists only on the screen so far.
final class NewRecoveryKey {
  const NewRecoveryKey(this.text);

  /// To show, print or write down.
  final String text;

  /// The proof that the key was written down, or null if [typed] is not it.
  /// Case, spaces and hyphens do not matter.
  ConfirmedRecoveryKey? confirm(String typed) {
    final key = RecoveryKeyText.tryDecode(typed);
    if (key == null) return null;
    final same = RecoveryKeyText.encode(key) == text;
    key.fillRange(0, key.length, 0);
    return same ? ConfirmedRecoveryKey._(text) : null;
  }
}

/// Only [NewRecoveryKey.confirm] creates one, so no vault can depend on a
/// recovery key that nobody has.
final class ConfirmedRecoveryKey {
  const ConfirmedRecoveryKey._(this.text);

  final String text;
}
