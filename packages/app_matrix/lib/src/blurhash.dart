// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:blurhash_dart/blurhash_dart.dart';

const _digits =
    r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
    r'#$%*+,-.:;=?@[]^_{|}~';

/// Whether [text] has the letters of a blurhash, at most 9 x 9 parts, and as
/// many of them as its first letter says. Checked before the library sees it.
bool isBlurhash(String text) {
  if (text.length < 6 || text.length > 166) return false;
  if (!text.split('').every(_digits.contains)) return false;
  final sides = _digits.indexOf(text[0]);
  return sides <= 80 &&
      text.length == 4 + 2 * (sides % 9 + 1) * (sides ~/ 9 + 1);
}

/// The colours of [text] in a square of [side] pixels: red, green, blue, alpha.
Uint8List decodeBlurhash(String text, int side) => isBlurhash(text)
    ? BlurHash.decode(text).toImage(side, side).toUint8List()
    : throw const FormatException();
