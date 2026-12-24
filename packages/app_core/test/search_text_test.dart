// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// What [query] marks in [text].
List<String> marked(String query, String text) => [
  for (final mark in SearchQuery(query).marksIn(text))
    text.substring(mark.start, mark.end),
];

void main() {
  group('Words', () {
    for (final (query, text, marks) in [
      // Capitals and accents.
      ('müller', 'Frau MÜLLER', ['MÜLLER']),
      ('muller', 'Müller', ['Müller']),
      ('mueller', 'Müller', ['Müller']),
      ('müller', 'Mueller', ['Mueller']),
      ('Müll', 'Mu\u0308ller', ['Mu\u0308ll']),
      ('strasse', 'Lange Straße', ['Straße']),
      ('straße', 'STRASSE', ['STRASSE']),
      ('stras', 'Straße', ['Straß']),
      ('cafe', 'Im Café.', ['Café']),
      ('café', 'cafe', ['cafe']),
      ('smorrebrod', 'smørrebrød', ['smørrebrød']),
      ('lodz', 'Łódź', ['Łódź']),
      ('istanbul', 'İstanbul', ['İstanbul']),
      ('ışık', 'ISIK', ['ISIK']),
      ('æble', 'aeble', ['aeble']),
      ('oeuvre', 'œuvre', ['œuvre']),
      ('fin', 'ﬁn', ['ﬁn']),
      ('f', 'ﬁn f', ['ﬁ', 'f']),
      ('2026', '２０２６', ['２０２６']),
      ('οδος', 'ΟΔΌΣ', ['ΟΔΌΣ']),
      ('елка', 'Ёлка', ['Ёлка']),
      ('tieng viet', 'Tiếng Việt', ['Tiếng', 'Việt']),
      // Beginnings, and insides of long words.
      ('miet', 'Mietvertrag', ['Miet']),
      ('vertrag', 'Der Mietvertrag', ['vertrag']),
      ('vertrag', 'Mietvertragsentwurf', ['vertrag']),
      ('tag', 'Montag Tagung', ['Tag']),
      ('ein', 'kein Verein', <String>[]),
      ('trag', 'Vertrag', ['trag']),
      ('banane', 'Bananen-Banane', ['Banane', 'Banane']),
      ('ue', 'Uebung', ['Ue']),
      ('mue', 'Mutter', <String>[]),
      ('neue', 'neun', <String>[]),
      ('quelle', 'Qulle', <String>[]),
      // Only words count, and they may be anywhere.
      ('foo bar', 'bar, then foo', ['bar', 'foo']),
      ('foo-bar', 'foo_bar', ['foo', 'bar']),
      ('foo bar', 'foo', <String>[]),
      (
        'example.org/a',
        'See https://example.org/abc?d',
        ['example', 'org', 'a'],
      ),
      ('a1', 'A1B2', ['A1']),
      ("don't", 'Don’t', ['Don', 't']),
      ('secret', 'se\u200Bcr\u00ADet', ['se\u200Bcr\u00ADet']),
      // Marks in quotation marks.
      ('"new york"', 'New York City, york new', ['New York']),
      ('"new yo', 'New York', ['New Yo']),
      ('"new yo"', 'New York', <String>[]),
      ('„new york“ city', 'New-York City', ['New-York', 'City']),
      ('"tag"', 'Tagung am Tag', ['Tag']),
      ('"tür zu"', 'Tuer zu', ['Tuer zu']),
      // Without spaces between the words.
      ('東京', '東京タワーへ行く', ['東京']),
      ('タワー', '東京タワーへ', ['タワー']),
      ('京東', '東京', <String>[]),
      ('が', 'か', <String>[]),
      ('ガ', 'ｶﾞ', ['ｶﾞ']),
      ('東京 行く', '行く、東京', ['行く', '東京']),
      ('ไทย', 'ภาษาไทย', ['ไทย']),
      ('東京abc', '東京abcd', ['東京abc']),
      // Other scripts.
      ('서울', '한국어 서울에서', ['서울']),
      (
        '한국',
        '\u1112\u1161\u11AB\u1100\u116E\u11A8',
        ['\u1112\u1161\u11AB\u1100\u116E\u11A8'],
      ),
      ('محمد', 'مُحَمَّد', ['مُحَمَّد']),
      ('שלום', 'שָׁלוֹם', ['שָׁלוֹם']),
      ('शब्द', 'शब्दकोश', ['शब्द']),
      // Pictures.
      ('👍', 'ok 👍🏽!', ['👍🏽']),
      ('👍🏿', 'ok👍', ['👍']),
      ('👩', 'x👩\u200D👧 👩', ['👩\u200D👧', '👩']),
      ('👧', '👩\u200D👩\u200D👧', ['👩\u200D👩\u200D👧']),
      ('🇩🇪', '🇫🇷🇩🇪', ['🇩🇪']),
      ('🇩🇪', '🇩🇰', <String>[]),
      ('❤', '❤\uFE0F', ['❤\uFE0F']),
      ('😀', '😁', <String>[]),
    ]) {
      test('"$query" in "$text"', () {
        expect(marked(query, text), marks);
        expect(SearchQuery(query).matches(text), marks.isNotEmpty);
      });
    }
  });

  test('says what is too little for a search', () {
    for (final text in ['', ' ', '"', '" * ( ) -', '\u0000\u200B', '\uD83D']) {
      final query = SearchQuery(text);
      expect(query.isEmpty, isTrue, reason: text);
      expect(query.isTooShort, isTrue);
      expect(query.expression, '');
      expect(query.matches('anything'), isFalse);
      expect(query.marksIn('anything'), isEmpty);
    }
    expect(SearchQuery('a').isTooShort, isTrue);
    expect(SearchQuery('a').isEmpty, isFalse);
    for (final text in ['ab', 'a b', '東', '👍', '한국']) {
      expect(SearchQuery(text).isTooShort, isFalse, reason: text);
    }
    expect(SearchQuery('ab'), SearchQuery('ab'));
    expect(SearchQuery('ab').hashCode, SearchQuery('ab').hashCode);
    expect(SearchQuery('ab'), isNot(SearchQuery('ac')));
  });

  test('nothing that is typed is a command for the database', () {
    expect(SearchQuery('tag').expression, 'words : "tag" *');
    expect(SearchQuery('vertrag').expression, '{words parts} : "vertrag" *');
    expect(SearchQuery('müll').expression, contains(' OR '));
    final safe = RegExp(
      r'^\(?(?:words|\{words parts\}) : "[\p{L}\p{N}\p{M}\uE000\uE001 ]+"'
      r'(?: \*)?\)?(?: (?:AND|OR) \(?(?:words|\{words parts\}) : '
      r'"[\p{L}\p{N}\p{M}\uE000\uE001 ]+"(?: \*)?\)?)*$',
      unicode: true,
    );
    for (final text in [
      '" OR words : "x',
      'a* NEAR(b c, 2) NOT d',
      '-parts : secret',
      "'; DROP TABLE words; --",
      '{words} ^x + y',
      'x\u0000y "z\u0000"',
      '\uE000\uE001 1f44d',
      '""""""a""',
      '👍"👍👍"東京',
    ]) {
      expect(SearchQuery(text).expression, matches(safe), reason: text);
    }
  });

  test('uses 200 characters and ten words at most', () {
    final many = SearchQuery([for (var i = 0; i < 50; i++) 'w$i'].join(' '));
    expect(' AND '.allMatches(many.expression), hasLength(9));
    expect(SearchQuery('x' * 100000).expression.length, lessThan(300));
    // Characters beyond the 64th count neither here nor there.
    expect(SearchQuery('x' * 100).matches('x' * 200), isTrue);
  });

  test('folds names and commands but keeps their spaces', () {
    expect(SearchText.fold('Über Łódź & Straße!'), 'uber lodz & strasse!');
    expect(SearchText.fold('A\u200BB\uD83D'), 'ab ');
  });

  test('stores words, and the ends of long ones', () {
    expect(SearchText.index('Der Mietvertrag, ok'), (
      words: 'der mietvertrag ok ',
      parts: 'etvertrag tvertrag vertrag ertrag rtrag trag ',
    ));
    expect(
      SearchText.index('👍🏽 東京 🇩🇪').words,
      '\uE0001f44d 東 京 '
      '\uE0001f1e9\uE0011f1ea ',
    );
    // Our own marks cannot be written by somebody else.
    expect(SearchText.index('\uE0001f44d').words, '1f44d ');
  });

  /// What FTS5 does with one term, on what is stored.
  bool isFound(String query, String text) {
    final (:words, :parts) = SearchText.index(text);
    final columns = {'words': words.split(' '), 'parts': parts.split(' ')};
    final terms = SearchQuery(query).expression.split(' AND ');
    return terms.every(
      (term) => term.replaceAll(RegExp('[()]'), '').split(' OR ').any((one) {
        final match = RegExp(r'^\{?([a-z ]+)\}? : "(.*)"( \*)?$')
            .firstMatch(one)!;
        final phrase = match[2]!.split(' ');
        return match[1]!.split(' ').any((name) {
          final column = columns[name]!;
          for (var i = 0; i + phrase.length <= column.length; i++) {
            var isHere = true;
            for (final (j, word) in phrase.indexed) {
              final isLast = j == phrase.length - 1;
              isHere =
                  isHere &&
                  (isLast && match[3] != null
                      ? column[i + j].startsWith(word)
                      : column[i + j] == word);
            }
            if (isHere) return true;
          }
          return false;
        });
      }),
    );
  }

  test('index and check agree on random texts', () {
    final random = Random(7);
    const letters = [
      'a', 'e', 'o', 'u', 'b', 'N', 'ä', 'u\u0308', 'ß', 'ﬁ', 'é', ' ', ' ', //
      '-',
      '"',
      '1',
      '東',
      '京',
      'が',
      'か\u3099',
      '한',
      '\u1112',
      '\u1161',
      '👍',
      '🏽',
      '\u200D',
      '🇩',
      '🇪',
      'ِ',
      'ש',
      '\u0301',
      '\uD83D',
      '\uDE00',
      '\u0000',
      '𝒳',
      '\uE000',
    ];
    String text(int longest) => [
      for (var i = random.nextInt(longest) + 1; i > 0; i--)
        letters[random.nextInt(letters.length)],
    ].join();
    var found = 0;
    for (var i = 0; i < 20000; i++) {
      final long = text(40);
      // Often a piece of the text, so that something is found.
      final start = random.nextInt(long.length);
      final query = random.nextInt(3) == 0
          ? text(5)
          : long.substring(start, min(long.length, start + random.nextInt(9)));
      if (SearchQuery(query).isEmpty) continue;
      final matches = SearchQuery(query).matches(long);
      expect(
        matches,
        isFound(query, long),
        reason: '${query.codeUnits} in ${long.codeUnits}',
      );
      if (matches) found++;
      var end = 0;
      for (final mark in SearchQuery(query).marksIn(long)) {
        expect(mark.start, greaterThanOrEqualTo(end));
        expect(mark.end, greaterThan(mark.start));
        end = mark.end;
      }
      expect(end, lessThanOrEqualTo(long.length));
    }
    expect(found, greaterThan(2000));
  });

  test('odd texts take no longer than others', () {
    for (final text in [
      'a' * 65000,
      'a${'\u0301\u0323' * 32000}',
      '\u1112' * 65000,
      '\u1161' * 65000,
      '\uFDFA' * 21000,
      '${'x' * 63} ' * 1000,
      '\uD83D' * 65000,
      '"' * 65000,
      '東' * 65000,
      String.fromCharCodes([for (var i = 1; i < 65000; i++) i]),
    ]) {
      final watch = Stopwatch()..start();
      final (:words, :parts) = SearchText.index(text);
      expect(words.length + parts.length, lessThan(1500000));
      SearchQuery(text).matches(text);
      SearchQuery('東京 "a a a" aaaa').marksIn(text);
      expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    }
  });

  test('a long work lets others go on', () async {
    final pauses = WorkPauses(longest: Duration.zero);
    var ran = false;
    Future<void>.delayed(Duration.zero, () => ran = true).ignore();
    await pauses.pause();
    expect(ran, isTrue);
    expect(WorkPauses(longest: const Duration(days: 1)).pause(), isNull);
  });

  test('hits, reach and status are equal if they look the same', () {
    SearchHit hit(String text) => SearchHit(
      chatId: 'c',
      messageId: 'm',
      senderId: 's',
      senderName: 'S',
      time: DateTime(2026),
      text: text,
    );
    expect(hit('a'), hit('a'));
    expect(hit('a').hashCode, hit('a').hashCode);
    expect(hit('a'), isNot(hit('b')));
    const reach = ChatReach(isComplete: false, unreadable: 1);
    // Another object with the same values.
    // ignore: prefer_const_constructors
    expect(reach, ChatReach(isComplete: false, unreadable: 1));
    expect(reach.hashCode, isNot(const ChatReach(isComplete: true).hashCode));
    expect(reach, isNot(const ChatReach(isComplete: false)));
    const status = SearchStatus(SearchReadiness.preparing, waiting: 2);
    // ignore: prefer_const_constructors
    expect(status, SearchStatus(SearchReadiness.preparing, waiting: 2));
    expect(status, isNot(const SearchStatus(SearchReadiness.preparing)));
    expect(status.hashCode, isNotNull);
    expect(SearchPage(const []).next, isNull);
    expect(
      '${const SearchIndexException(SearchIndexFailure.damaged)}',
      'SearchIndexException(damaged)',
    );
  });
}
