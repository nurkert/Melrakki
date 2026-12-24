// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Letters without a decomposition, and the last sigma of a Greek word.
const _more = {
  'ß': 'ss',
  'æ': 'ae',
  'œ': 'oe',
  'ø': 'o',
  'ł': 'l',
  'đ': 'd',
  'ð': 'd',
  'þ': 'th',
  'ı': 'i',
  'ς': 'σ',
};
final _moreLetters = RegExp('[${_more.keys.join()}]');

/// Marks on letters that many people leave out: of Latin, Greek, Cyrillic,
/// Hebrew and Arabic. In other scripts they are vowels or another sound.
final _marks = RegExp(
  '[\\u0300-\\u036F\\u0591-\\u05BD\\u05BF\\u05C1\\u05C2\\u05C4\\u05C5\\u05C7'
  '\\u064B-\\u065F\\u0670]',
);

/// What a character is in a text that is searched.
enum _Kind {
  /// Also a digit.
  letter,
  mark,

  /// A letter of a script without spaces between the words.
  single,
  emoji,

  /// Two of them are one flag.
  flag,

  /// Takes no room, so nobody sees that it is there, or is the colour of a skin.
  hidden,
  other,
}

final _kinds = {
  _Kind.hidden: RegExp(
    r'[\u00AD\u034F\u061C\u180E\u200B-\u200F\u202A-\u202E\u2060-\u206F'
    r'\uFE00-\uFE0F\uFEFF\u{1F3FB}-\u{1F3FF}]',
    unicode: true,
  ),
  // The two of narrow Japanese letters are no marks to Unicode.
  _Kind.mark: RegExp(r'[\p{M}\uFF9E\uFF9F]', unicode: true),
  _Kind.single: RegExp(
    r'[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Thai}'
    r'\p{Script=Lao}\p{Script=Khmer}\p{Script=Myanmar}\u30FC\uFF70]',
    unicode: true,
  ),
  _Kind.letter: RegExp(r'[\p{L}\p{N}]', unicode: true),
  _Kind.flag: RegExp(r'[\u{1F1E6}-\u{1F1FF}]', unicode: true),
  _Kind.emoji: RegExp(
    // The analysis server does not know the property; programs do.
    // ignore: valid_regexps
    r'\p{Extended_Pictographic}',
    unicode: true,
  ),
};

/// Of the characters seen before. A text can hold any number of others, so
/// they are forgotten at times.
final _knownKinds = <int, _Kind>{};
final _knownFolds = <int, String>{};
const _maxKnown = 5000;

_Kind _kindOf(int rune) {
  if (rune < 0x80) {
    final isLetter =
        rune >= 0x61 && rune <= 0x7A ||
        rune >= 0x30 && rune <= 0x39 ||
        rune >= 0x41 && rune <= 0x5A;
    return isLetter ? _Kind.letter : _Kind.other;
  }
  // Half of a pair.
  if (rune >= 0xD800 && rune <= 0xDFFF) return _Kind.other;
  if (_knownKinds[rune] case final known?) return known;
  final text = String.fromCharCode(rune);
  var kind = _Kind.other;
  for (final MapEntry(:key, :value) in _kinds.entries) {
    if (value.hasMatch(text)) {
      kind = key;
      break;
    }
  }
  if (_knownKinds.length >= _maxKnown) _knownKinds.clear();
  return _knownKinds[rune] = kind;
}

String _foldLetter(String letter) => unorm.nfc(
  unorm
      .nfkd(letter.toLowerCase())
      // Some have capitals only in their decomposition.
      .toLowerCase()
      .replaceAll(_marks, '')
      .replaceAllMapped(_moreLetters, (m) => _more[m[0]]!),
);

/// Calls [use] for each letter with its marks, folded, and its place in
/// [text]. All folding goes through here, so that what is stored, looked for
/// and marked cannot differ.
void _eachFolded(
  String text,
  void Function(String folded, int start, int end) use,
) {
  final length = text.length;
  (int, int) at(int i) {
    final unit = text.codeUnitAt(i);
    if (unit & 0xFC00 == 0xD800 && i + 1 < length) {
      final next = text.codeUnitAt(i + 1);
      if (next & 0xFC00 == 0xDC00) {
        return (0x10000 + ((unit & 0x3FF) << 10) + (next & 0x3FF), i + 2);
      }
    }
    return (unit, i + 1);
  }

  // Korean can be written in parts, too: first letters, then the others.
  bool isFirst(int rune) => rune >= 0x1100 && rune < 0x1160;
  bool isLater(int rune) => rune >= 0x1160 && rune < 0x1200;

  var i = 0;
  while (i < length) {
    final start = i;
    final (rune, next) = at(i);
    i = next;
    if (_kindOf(rune) == _Kind.hidden) continue;
    var last = rune;
    while (i < length) {
      final (other, end) = at(i);
      final belongs = switch (_kindOf(other)) {
        _Kind.mark || _Kind.hidden => true,
        _ =>
          isLater(other) && (isFirst(last) || isLater(last)) ||
              isFirst(other) && isFirst(last),
      };
      if (!belongs) break;
      last = other;
      i = end;
    }
    if (i > next) {
      // Nobody needs more on one letter, and sorting them takes time.
      final end = min(i, start + 12);
      final letter = StringBuffer();
      for (final rune in text.substring(start, end).runes) {
        if (_kindOf(rune) != _Kind.hidden && rune & 0xFFFFF800 != 0xD800) {
          letter.writeCharCode(rune);
        }
      }
      use(_foldLetter('$letter'), start, i);
    } else if (rune >= 0xD800 && rune <= 0xDFFF) {
      use(' ', start, i);
    } else if (rune < 0x80) {
      final isCapital = rune >= 0x41 && rune <= 0x5A;
      use(String.fromCharCode(isCapital ? rune + 32 : rune), start, i);
    } else {
      if (_knownFolds.length >= _maxKnown) _knownFolds.clear();
      use(
        _knownFolds[rune] ??= _foldLetter(String.fromCharCode(rune)),
        start,
        i,
      );
    }
  }
}

/// Characters of a word that count. Longer ones are no words.
const _maxWord = 64;

/// A word of a text, folded.
final class SearchWord {
  SearchWord._(this.text, this.kind, this._places);

  final String text;
  final SearchWordKind kind;

  /// Two numbers for every code unit of [text]: where its letter begins and
  /// ends in the original.
  final Int32List _places;

  int startOf(int i) => _places[2 * i];
  int endOf(int i) => _places[2 * i + 1];

  /// Where a search may begin inside, besides the start: after two letters,
  /// with at least four left. So "vertrag" is in "Mietvertrag".
  static const _firstPart = 2;
  static const _lastPart = 39;
  static const minPart = 4;
  static const _minCompound = 6;

  /// The places where [part] stands as SQLite would find it.
  Iterable<int> placesOf(String part, {required bool inside}) sync* {
    if (text.startsWith(part)) yield 0;
    if (!inside || !_isCompound) return;
    var i = text.indexOf(part, _firstPart);
    while (i >= 0 && i <= _lastPart) {
      if (i <= text.length - minPart) yield i;
      i = text.indexOf(part, i + 1);
    }
  }

  bool get _isCompound =>
      kind == SearchWordKind.word && text.length >= _minCompound;

  Iterable<String> get _parts sync* {
    if (!_isCompound) return;
    for (var i = _firstPart; i <= min(text.length - minPart, _lastPart); i++) {
      // Not in the middle of a pair.
      if (text.codeUnitAt(i) & 0xFC00 != 0xDC00) yield text.substring(i);
    }
  }
}

enum SearchWordKind {
  word,

  /// One character of a script without spaces.
  character,
  emoji,
}

/// The words of [text] in their order.
List<SearchWord> wordsOf(String text) {
  final words = <SearchWord>[];
  final word = StringBuffer();
  var places = <int>[];
  int? flag;
  var flagStart = 0;

  void end([SearchWordKind kind = SearchWordKind.word]) {
    if (word.isEmpty) return;
    words.add(SearchWord._('$word', kind, Int32List.fromList(places)));
    word.clear();
    places = [];
  }

  void add(String letter, int start, int stop) {
    if (word.length + letter.length > _maxWord) return;
    word.write(letter);
    for (var i = 0; i < letter.length; i++) {
      places
        ..add(start)
        ..add(stop);
    }
  }

  void addEmoji(List<int> runes, int start, int stop) {
    var begin = start;
    end();
    // Several that are joined are one picture on the screen.
    if (start > 0 && text.codeUnitAt(start - 1) == 0x200D) {
      for (final other in words.reversed) {
        final place = other._places;
        if (other.kind != SearchWordKind.emoji || place[1] != start) break;
        begin = place[0];
      }
      for (final other in words.reversed) {
        final place = other._places;
        if (other.kind != SearchWordKind.emoji || place[0] != begin) break;
        for (var i = 1; i < place.length; i += 2) {
          place[i] = stop;
        }
      }
    }
    // Private characters, which are none of the others, so nothing that is
    // written in a text looks the same.
    add(
      '\uE000${runes.map((r) => r.toRadixString(16)).join('\uE001')}',
      begin,
      stop,
    );
    end(SearchWordKind.emoji);
  }

  var isCharacter = false;
  _eachFolded(text, (folded, start, stop) {
    for (final rune in folded.runes) {
      final kind = _kindOf(rune);
      final before = flag;
      if (kind == _Kind.flag) {
        end();
        if (before == null) {
          flag = rune;
          flagStart = start;
        } else {
          flag = null;
          addEmoji([before, rune], flagStart, stop);
        }
        continue;
      }
      flag = null;
      if (isCharacter && kind != _Kind.mark) {
        end(SearchWordKind.character);
        isCharacter = false;
      }
      switch (kind) {
        case _Kind.letter:
          add(String.fromCharCode(rune), start, stop);
        case _Kind.mark:
          // One without a letter before it says nothing.
          if (word.isNotEmpty) add(String.fromCharCode(rune), start, stop);
        case _Kind.single:
          end();
          add(String.fromCharCode(rune), start, stop);
          isCharacter = true;
        case _Kind.emoji:
          addEmoji([rune], start, stop);
        case _Kind.flag || _Kind.hidden || _Kind.other:
          end();
      }
    }
  });
  end(isCharacter ? SearchWordKind.character : SearchWordKind.word);
  return words;
}

/// Makes texts equal that people take for the same word: capitals, accents,
/// wide and narrow forms.
abstract final class SearchText {
  /// Longer texts are looked at in a helper isolate, because folding one takes
  /// too long between two frames.
  static const long = 4000;

  /// More than any honest message needs for the ends of its words.
  static const _maxParts = 100000;

  /// [text] in small letters without accents, for names and commands.
  static String fold(String text) {
    final result = StringBuffer();
    _eachFolded(text, (folded, _, _) => result.write(folded));
    return '$result';
  }

  /// What the index stores: the words, and the ends of long ones, each with
  /// spaces between them.
  static ({String words, String parts}) index(String text) {
    final words = StringBuffer();
    final parts = StringBuffer();
    for (final word in wordsOf(text)) {
      words
        ..write(word.text)
        ..write(' ');
      if (parts.length > _maxParts) continue;
      for (final part in word._parts) {
        parts
          ..write(part)
          ..write(' ');
      }
    }
    return (words: '$words', parts: '$parts');
  }
}
