// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_room.dart';
import 'bridge_text.dart';

/// What a sign-in leaves in the chat and what has to go from there: entries,
/// codes, and messages of the bot that repeat an entry.
final class SecretSweep {
  SecretSweep(this._room);

  final BotRoom _room;
  final _values = <String>{};
  final _open = <String>{};

  static const _cover = '•••';
  static final _notDigit = RegExp('[^0-9]');

  /// Remembers an entry. A very short one is part of too many honest words.
  void remember(Secret entry) => entry.use((text) {
    final value = text.trim();
    if (value.length >= 4) _values.add(value);
    // Bots write numbers in a form of their own.
    final digits = value.replaceAll(_notDigit, '');
    if (digits.length >= 7 && digits.length * 2 > value.length) {
      _values.add(digits);
    }
  });

  /// [id] has to go once [flush] is called, or after a restart.
  void add(String id) {
    if (_open.add(id)) _room.noteForDeletion(id);
  }

  void flush() {
    _open.forEach(_room.delete);
    _open.clear();
  }

  /// Deletes the message [id] at once if its text repeats an entry.
  void check(String id, String? body) {
    if (body == null || !_values.any(body.contains)) return;
    _room
      ..noteForDeletion(id)
      ..delete(id);
  }

  /// [text] without any entry, for showing it.
  BridgeText clean(BridgeText text) {
    final longestFirst = [..._values]
      ..sort((a, b) => b.length.compareTo(a.length));
    return BridgeText(
      longestFirst.fold(
        text.value,
        (rest, value) => rest.replaceAll(value, _cover),
      ),
    );
  }

  void forget() {
    flush();
    _values.clear();
  }
}
