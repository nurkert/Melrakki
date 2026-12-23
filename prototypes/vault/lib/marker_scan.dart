// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The forms in which [bytes] could appear in a file: as they are, as UTF-16
/// if they are ASCII text, hexadecimal, and Base64 at its three alignments.
Map<String, Uint8List> encodingsOf(List<int> bytes) {
  final hex = [
    for (final b in bytes) b.toRadixString(16).padLeft(2, '0'),
  ].join();
  return {
    'raw': Uint8List.fromList(bytes),
    'utf-16le': Uint8List.fromList([
      for (final b in bytes) ...[b, 0],
    ]),
    'hex': ascii.encode(hex),
    'HEX': ascii.encode(hex.toUpperCase()),
    for (var shift = 0; shift < 3; shift++)
      'base64+$shift': _base64Core(bytes, shift),
  };
}

/// Base64 of [bytes] when [shift] unknown bytes precede them, without the
/// characters at both ends that depend on their neighbours.
Uint8List _base64Core(List<int> bytes, int shift) {
  final encoded = base64.encode([...List.filled(shift, 0), ...bytes]);
  final start = shift == 0 ? 0 : 4;
  final wholeGroups = (shift + bytes.length) ~/ 3 * 4;
  return ascii.encode(encoded.substring(start, wholeGroups));
}

/// Every hit of [needles] (name to content) in the files below [directory],
/// as `file: name (encoding)`. File names are searched as well.
List<String> scan(Directory directory, Map<String, List<int>> needles) {
  final encoded = {
    for (final MapEntry(:key, :value) in needles.entries)
      key: encodingsOf(value),
  };
  final hits = <String>[];
  for (final file in directory.listSync(recursive: true).whereType<File>()) {
    final Uint8List content;
    try {
      content = file.readAsBytesSync();
    } on PathNotFoundException {
      continue; // a journal that was deleted in the meantime
    }
    final name = utf8.encode(file.path.substring(directory.path.length));
    for (final needle in encoded.entries) {
      for (final MapEntry(key: encoding, value: pattern)
          in needle.value.entries) {
        if (containsBytes(content, pattern) || containsBytes(name, pattern)) {
          hits.add('${file.uri.pathSegments.last}: ${needle.key} ($encoding)');
        }
      }
    }
  }
  return hits;
}

bool containsBytes(Uint8List haystack, List<int> needle) {
  final first = needle.first;
  final last = haystack.length - needle.length;
  outer:
  for (var i = haystack.indexOf(first); i >= 0 && i <= last;) {
    for (var j = 1; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        i = haystack.indexOf(first, i + 1);
        continue outer;
      }
    }
    return true;
  }
  return false;
}
