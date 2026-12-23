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
}
