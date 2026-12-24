// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'search_text.dart';

/// A part of a text that matches, in code units.
typedef TextMark = ({int start, int end});

/// Words that have to stand one after the other. Mostly it is one.
typedef _Phrase = List<String>;

/// Something that has to be there, in one of its spellings.
final class _Term {
  const _Term(this.spellings, {required this.isWhole, required this.inside});

  final List<_Phrase> spellings;

  /// Whether the last word is complete. Otherwise it is a beginning.
  final bool isWhole;

  /// Whether it is also looked for inside of words.
  final bool inside;

  /// For FTS5. The words hold letters, digits and our own marks only.
  String get expression {
    final columns = inside ? '{words parts}' : 'words';
    final all = [
      for (final phrase in spellings)
        '$columns : "${phrase.join(' ')}"${isWhole ? '' : ' *'}',
    ];
    return all.length == 1 ? all.single : '(${all.join(' OR ')})';
  }

  /// Where it stands in [words].
  Iterable<TextMark> marksIn(List<SearchWord> words) sync* {
    for (final phrase in spellings) {
      for (var i = 0; i + phrase.length <= words.length; i++) {
        var isHere = true;
        for (var j = 0; isHere && j < phrase.length - 1; j++) {
          isHere = words[i + j].text == phrase[j];
        }
        if (!isHere) continue;
        final word = words[i + phrase.length - 1];
        final last = phrase.last;
        if (isWhole) {
          if (word.text != last) continue;
          yield (
            start: words[i].startOf(0),
            end: word.endOf(word.text.length - 1),
          );
          continue;
        }
        for (final place in word.placesOf(last, inside: inside)) {
          yield (
            start: phrase.length == 1
                ? word.startOf(place)
                : words[i].startOf(0),
            end: word.endOf(place + last.length - 1),
          );
        }
      }
    }
  }
}

/// What somebody typed to find messages.
///
/// Every word counts as a beginning and all of them must be there. Words in
/// quotation marks stand in this order, and the last one is complete once the
/// second mark is there. At most 200 characters and 10 words are used.
final class SearchQuery {
  factory SearchQuery(String text) {
    final used = text.length > _maxLength
        ? text.substring(0, _maxLength)
        : text;
    final terms = <_Term>[];
    var words = 0;
    var letters = 0;
    var isQuoted = false;
    final pieces = used.split(_quotes);
    for (final (i, piece) in pieces.indexed) {
      final found = wordsOf(piece).take(_maxWords - words).toList();
      words += found.length;
      for (final word in found) {
        letters += word.kind == SearchWordKind.word ? word.text.length : 2;
      }
      if (found.isNotEmpty) {
        isQuoted
            ? terms.add(
                _Term(
                  _spellings(piece, found),
                  isWhole:
                      i < pieces.length - 1 ||
                      found.last.kind == SearchWordKind.emoji,
                  inside: false,
                ),
              )
            : terms.addAll(_loose(piece, found));
      }
      isQuoted = !isQuoted;
    }
    return SearchQuery._(text, terms, letters);
  }

  SearchQuery._(this.text, this._terms, this._letters);

  static const _maxLength = 200;
  static const _maxWords = 10;
  static final _quotes = RegExp('["\u201C\u201D\u201E\u00AB\u00BB]');

  /// As it was typed.
  final String text;
  final List<_Term> _terms;
  final int _letters;

  static Iterable<_Term> _loose(String piece, List<SearchWord> words) sync* {
    var i = 0;
    while (i < words.length) {
      final word = words[i++];
      switch (word.kind) {
        case SearchWordKind.word:
          yield _Term(
            _spellings(piece, [word]),
            isWhole: false,
            inside: word.text.length >= SearchWord.minPart,
          );
        case SearchWordKind.emoji:
          yield _Term(
            [
              [word.text],
            ],
            isWhole: true,
            inside: false,
          );
        case SearchWordKind.character:
          final run = [word];
          while (i < words.length &&
              words[i].kind == SearchWordKind.character &&
              words[i].startOf(0) == run.last.endOf(run.last.text.length - 1)) {
            run.add(words[i++]);
          }
          yield _Term(
            [
              [for (final word in run) word.text],
            ],
            isWhole: false,
            inside: false,
          );
      }
    }
  }

  /// People write "mueller" for "müller". The index has both without a point:
  /// "mueller" and "muller". So a search asks for both.
  static List<_Phrase> _spellings(String piece, List<SearchWord> words) {
    final plain = [for (final word in words) word.text];
    final spellings = {plain.join(' '): plain};
    for (final change in [_collapsed, _expanded]) {
      final other = [for (final word in words) change(piece, word)];
      spellings[other.join(' ')] = other;
    }
    return [...spellings.values];
  }

  /// Not after a vowel or q, as in "neue" and "Quelle", and not at the end,
  /// where the next letter is still missing.
  static final _twoLetters = RegExp('(?<![aeiouqy])([aou])e(?=.)');

  static String _collapsed(String piece, SearchWord word) =>
      word.kind == SearchWordKind.word
      ? word.text.replaceAllMapped(_twoLetters, (m) => m[1]!)
      : word.text;

  static final _umlaut = RegExp('^(?:[äöüÄÖÜ]|[aouAOU]\u0308)');

  static String _expanded(String piece, SearchWord word) {
    if (word.kind != SearchWordKind.word) return word.text;
    final result = StringBuffer();
    for (var i = 0; i < word.text.length; i++) {
      result.write(word.text[i]);
      if (_umlaut.hasMatch(piece.substring(word.startOf(i), word.endOf(i)))) {
        result.write('e');
      }
    }
    return '$result';
  }

  /// Nothing in it can be looked for.
  bool get isEmpty => _terms.isEmpty;

  /// One letter or digit: enough for names, too little for messages.
  bool get isTooShort => _letters < 2;

  /// For a table of FTS5 with the columns `words` and `parts`. Made only of
  /// quoted words, so nothing that is typed is ever read as a command. Empty
  /// if [isEmpty].
  String get expression => _terms.map((t) => t.expression).join(' AND ');

  /// Whether a table would find [text].
  bool matches(String text) {
    if (isEmpty) return false;
    final words = wordsOf(text);
    return _terms.every((term) => term.marksIn(words).isNotEmpty);
  }

  /// What to mark in [text], in order and without overlaps. Whole letters with
  /// everything that belongs to them, and nothing unless it [matches].
  List<TextMark> marksIn(String text) {
    final words = wordsOf(text);
    final all = <TextMark>[];
    for (final term in _terms) {
      final before = all.length;
      all.addAll(term.marksIn(words));
      if (all.length == before) return const [];
    }
    all.sort((a, b) => a.start.compareTo(b.start));
    final result = <TextMark>[];
    for (final mark in all) {
      if (result.isNotEmpty && mark.start <= result.last.end) {
        final last = result.removeLast();
        result.add((start: last.start, end: max(last.end, mark.end)));
      } else {
        result.add(mark);
      }
    }
    return result;
  }

  @override
  bool operator ==(Object other) => other is SearchQuery && other.text == text;

  @override
  int get hashCode => text.hashCode;
}
