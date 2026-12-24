// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('a name loses what would hide something', () {
    expect(cleanName(' Anna  Berg\n'), 'Anna Berg');
    expect(cleanName('Bank\u0085Support\u009F'), 'Bank Support');
    expect(cleanName('\u202Eevil\u2069 \u200Bname'), 'evil name');
    expect(cleanName('B\uD800en'), 'Ben', reason: 'half a character');
    expect(cleanName('👩‍🚀 Mira'), '👩‍🚀 Mira', reason: 'joined on purpose');
  });

  test('a name without anything to see is none', () {
    for (final name in [
      '',
      ' ',
      '\u200B',
      '\u2800\u2800',
      '\u3164',
      '\u200D',
    ]) {
      expect(cleanName(name), isEmpty, reason: name.runes.toString());
    }
  });

  test('a name has an end', () {
    expect(cleanName('n' * 60000), '${'n' * 100}…');
    expect(cleanName('🦊' * 101), '${'🦊' * 100}…');
    expect(cleanName('n' * 200, longest: 255), 'n' * 200);
  });

  test('names that look the same are the same', () {
    expect(comparableName('Anna Berg'), comparableName('anna\u200B  berg'));
    expect(comparableName('Anna'), isNot(comparableName('Anne')));
  });

  test('a name that poses as the ID of somebody else is none', () {
    const mallory = '@mallory:evil.example';
    for (final name in [
      '@mira:example.org',
      ' @mira:example.org ',
      'Mira (@mira:example.org)',
      '@mi\u200Bra:example.org',
      '\uFF20mira:example.org',
      '@mira\uFF1Aexample.org',
      '$mallory.example.org',
      '${'n' * 200}@mira:example.org',
      '@mira:192.0.2.7',
      '@mira:[2001:db8::7]',
    ]) {
      expect(posesAsId(name, userId: mallory), isTrue, reason: name);
      expect(const Person(mallory, '').shownName, isEmpty);
      expect(Person(mallory, name).shownName, isEmpty, reason: name);
    }
    for (final name in [
      mallory,
      'Mallory',
      'M ($mallory)',
      'a@b',
      '10:30',
      'Lunch @12:30',
    ]) {
      expect(posesAsId(name, userId: mallory), isFalse, reason: name);
      expect(Person(mallory, name).shownName, name);
    }
    expect(posesAsId(mallory), isTrue, reason: 'nobody says whose it is');
  });
}
