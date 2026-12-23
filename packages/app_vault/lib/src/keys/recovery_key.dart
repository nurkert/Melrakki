// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

/// The written form of a 256-bit recovery key: 13 groups of four characters.
///
/// Uses Crockford's Base32 alphabet, which has no I, L, O and U. Reading is
/// forgiving: case, spaces and hyphens do not matter, and O, I and L count as
/// the digits they are mistaken for.
abstract final class RecoveryKeyText {
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const _bytes = 32;
  static const _characters = 52; // 256 bits and four zero bits at the end

  static String encode(Uint8List key) {
    if (key.length != _bytes) throw ArgumentError('needs 256 bits');
    final out = StringBuffer();
    var buffer = 0;
    var bits = 0;
    var written = 0;
    void add(int value) {
      if (written > 0 && written % 4 == 0) out.write('-');
      out.write(_alphabet[value]);
      written++;
    }

    for (final byte in key) {
      buffer = (buffer << 8 | byte) & 0xFFFF;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        add(buffer >> bits & 31);
      }
    }
    if (bits > 0) add(buffer << (5 - bits) & 31);
    return out.toString();
  }

  /// The key, or null if [text] cannot be one. The caller overwrites it.
  static Uint8List? tryDecode(String text) {
    final clean = text
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-\u2010-\u2015]'), '')
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1');
    if (clean.length != _characters) return null;
    final key = Uint8List(_bytes);
    var buffer = 0;
    var bits = 0;
    var index = 0;
    for (var i = 0; i < clean.length; i++) {
      final value = _alphabet.indexOf(clean[i]);
      if (value < 0) return null;
      buffer = (buffer << 5 | value) & 0xFFFF;
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        key[index++] = buffer >> bits & 0xFF;
      }
    }
    // The unused bits must be zero, so every key has exactly one text.
    return buffer & ((1 << bits) - 1) == 0 ? key : null;
  }
}
