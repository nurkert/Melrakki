// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'bot_message.dart';
import 'bot_room.dart';
import 'bridge_text.dart';

/// What a sign-in leaves in the chat and what has to go from there: entries,
/// codes, and messages of the bot that repeat an entry.
final class SecretSweep {
  SecretSweep(this._room);

  final BotRoom _room;

  /// What finds an entry again, by the entry, however the bot writes it.
  final _entries = <String, RegExp>{};
  final _open = <String>{};

  static const _cover = '•••';
  static final _notDigit = RegExp('[^0-9]');
  static final _plain = RegExp('[A-Za-z0-9]');

  /// Remembers an entry. A very short one is part of too many honest words.
  void remember(Secret entry) => entry.use((text) {
    final value = text.trim();
    if (value.length >= 4) {
      _entries[value] ??= RegExp(
        value.runes.map(_anyForm).join(),
        caseSensitive: false,
      );
    }
    // Bots write numbers in a form of their own.
    final digits = value.replaceAll(_notDigit, '');
    if (digits.length >= 7 && digits.length * 2 > value.length) {
      _entries['number $digits'] ??= RegExp(
        digits.split('').join(r'[\s()./\u00A0-]*'),
      );
    }
  });

  /// One character as it is, or as it stands in JSON, an address or HTML.
  static String _anyForm(int rune) {
    final char = String.fromCharCode(rune);
    if (_plain.hasMatch(char)) return char;
    final percent = [
      for (final byte in utf8.encode(char))
        '%${byte.toRadixString(16).padLeft(2, '0')}',
    ].join();
    final escaped = [
      for (final unit in char.codeUnits)
        '\\u${unit.toRadixString(16).padLeft(4, '0')}',
    ].join();
    final forms = {
      char,
      percent,
      jsonEncode(char).replaceAll(RegExp(r'^"|"$'), ''),
      escaped,
      const HtmlEscape().convert(char),
      '&#$rune;',
      if (char == ' ') '+',
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    return '(?:${forms.map(RegExp.escape).join('|')})';
  }

  /// [id] has to go once [flush] is called, or after a restart.
  void add(String id) {
    if (_open.add(id)) _room.noteForDeletion(id);
  }

  void flush() {
    _open.forEach(_room.delete);
    _open.clear();
  }

  /// Deletes the message [id] at once.
  void drop(String id) => _room
    ..noteForDeletion(id)
    ..delete(id);

  /// Deletes the message [id] at once if it repeats an entry, or if nobody can
  /// tell whether it does.
  void check(String id, BotMessage message) {
    if (_entries.isEmpty) return;
    final body = message.body;
    if (body == null || _entries.values.any(body.contains)) drop(id);
  }

  /// [text] without any entry, for showing it.
  BridgeText clean(BridgeText text) {
    if (_entries.isEmpty) return text;
    final longestFirst = [..._entries.keys]
      ..sort((a, b) => b.length.compareTo(a.length));
    return BridgeText(
      longestFirst.fold(
        text.value,
        (rest, entry) => rest.replaceAll(_entries[entry]!, _cover),
      ),
    );
  }

  void forget() {
    flush();
    _entries.clear();
  }
}
