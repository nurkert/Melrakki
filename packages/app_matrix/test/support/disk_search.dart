// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The ways in which something can stand in a file. Each has a reason:
/// SQLite and JSON write text as UTF-8; UTF-16 is the other encoding of SQLite
/// and the one in which systems keep strings; keys, tokens and whole files are
/// written as base64; chats and people stand in addresses with signs of percent
/// and in JSON with `\u`; and a blob is written as hex in SQL and in logs.
///
/// Not found is what is compressed, encrypted, cut into parts, or written in one
/// of these ways within another, except for signs in JSON or an address that
/// stand in JSON or an address again. Our databases
/// do none of it but the last: the index of the search leaves out what a word
/// has in common with the one before. So a mark begins with letters that no
/// other word begins with, and its first letter is left out here.
enum Spelling { utf8, utf16, base64, escaped, hex }

/// Something to look for.
final class Mark {
  /// The first letter of [word] may be missing, see [Spelling].
  Mark(this.name, String word)
    : text = word.substring(1),
      bytes = utf8.encode(word.substring(1));

  /// What is no text, such as a key. Its base64 is how it is usually written.
  Mark.bytes(this.name, List<int> bytes)
    : text = null,
      bytes = Uint8List.fromList(bytes);

  final String name;
  final String? text;
  final Uint8List bytes;

  late final Map<Spelling, Set<String>> _needles = {
    // Whatever is folded for the search has small letters.
    Spelling.utf8: {
      _small(bytes),
      if (text case final text?) _small(utf8.encode(text.toUpperCase())),
    },
    if (text case final text?)
      Spelling.utf16: {
        _small([
          for (final unit in text.codeUnits) ...[unit & 0xFF, unit >> 8],
        ]),
        _small([
          for (final unit in text.codeUnits) ...[unit >> 8, unit & 0xFF],
        ]),
      },
    Spelling.base64: {
      for (var before = 0; before < 3; before++) ...[
        _inBase64(before, base64),
        _inBase64(before, base64Url),
      ],
    },
    Spelling.escaped: {
      for (final sign in const ['%', '%25'])
        _each((byte) => '$sign${_two(byte)}'),
      if (text case final text?) ...{
        for (final sign in const [r'\u', r'\\u'])
          [for (final unit in text.codeUnits) sign + _four(unit)].join(),
        // As it is usually done: letters that need no sign stay.
        if (Uri.encodeComponent(text) case final needed when needed != text)
          needed.toLowerCase(),
        if (text.codeUnits.any((unit) => unit > 0x7F))
          [
            for (final unit in text.codeUnits)
              unit > 0x7F ? r'\u' + _four(unit) : String.fromCharCode(unit),
          ].join(),
      },
    },
    Spelling.hex: {_each(_two)},
  };

  static String _small(List<int> bytes) => latin1.decode(bytes).toLowerCase();
  static String _two(int value) => value.toRadixString(16).padLeft(2, '0');
  static String _four(int value) => value.toRadixString(16).padLeft(4, '0');
  String _each(String Function(int byte) write) => bytes.map(write).join();

  /// The characters that are the same whatever stands beside it, with so many
  /// bytes [before] it in its group of three.
  String _inBase64(int before, Base64Codec codec) => codec
      .encode([...List.filled(before, 0), ...bytes])
      .substring((before * 8 / 6).ceil(), (before + bytes.length) * 8 ~/ 6);
}

/// The bytes of one file, ready to be looked through for many marks.
final class Haystack {
  Haystack(List<int> bytes) : _exact = latin1.decode(bytes);

  final String _exact;
  late final _small = _exact.toLowerCase();

  late final _hay = {
    for (final spelling in Spelling.values)
      spelling: spelling == Spelling.base64 ? _exact : _small,
  };

  Set<Spelling> spellingsOf(Mark mark) => {
    for (final MapEntry(key: spelling, value: needles) in mark._needles.entries)
      if (needles.any(_hay[spelling]!.contains)) spelling,
  };

  bool has(Mark mark, [Iterable<Spelling> spellings = Spelling.values]) =>
      spellings.any(
        (one) => mark._needles[one]?.any(_hay[one]!.contains) ?? false,
      );
}

/// Where each of [marks] stands below [folder], also in the names of files:
/// `matrix.db-wal utf8`. A file that goes meanwhile was not left behind.
Map<String, Set<String>> findOnDisk(Directory folder, Iterable<Mark> marks) {
  final result = <String, Set<String>>{};
  void look(String place, List<int> bytes) {
    final hay = Haystack(bytes);
    for (final mark in marks) {
      for (final spelling in hay.spellingsOf(mark)) {
        (result[mark.name] ??= {}).add('$place ${spelling.name}');
      }
    }
  }

  for (final entry in folder.listSync(recursive: true, followLinks: false)) {
    final name = entry.path.substring(folder.path.length + 1);
    look('the name of a file:', utf8.encode(name));
    if (entry is! File) continue;
    try {
      look(name, entry.readAsBytesSync());
    } on PathNotFoundException {
      continue;
    }
  }
  return result;
}

/// Whether each of [marks] is anywhere below [folder]: the names of those that
/// are not. Faster than [findOnDisk], as it stops at the first.
Set<String> missedOnDisk(Directory folder, Iterable<Mark> marks) {
  final left = {for (final mark in marks) mark.name: mark};
  final files = [
    for (final entry in folder.listSync(recursive: true, followLinks: false))
      if (entry is File) Haystack(entry.readAsBytesSync()),
  ];
  // Nearly all are found by the first look.
  for (final spellings in [
    [Spelling.utf8],
    Spelling.values,
  ]) {
    for (final hay in files) {
      left.removeWhere((_, mark) => hay.has(mark, spellings));
    }
  }
  return left.keys.toSet();
}
