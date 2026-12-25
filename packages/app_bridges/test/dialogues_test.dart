// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:test/test.dart';

import 'support.dart';

void main() {
  final book = testBook();
  final all = dialogues();

  test('every reply in a dialogue means what it should', () {
    expect(all, hasLength(13));
    final replies = dialogueReplies(book);
    final wrong = [
      for (final reply in replies)
        if (reply.read() case final means when means != reply.meaning)
          '${reply.where}: ${jsonEncode(reply.content['body'])}\n'
              '  is:    ${jsonEncode(reply.meaning)}\n'
              '  means: ${jsonEncode(means)}',
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect(replies.length, greaterThan(250));
  });

  test('every command of the framework is known as one', () {
    final turn = all['sign-in']!.firstWhere(
      (turn) => turn['line'] == '> all-commands',
    );
    final body =
        (((turn['replies']! as List).single as Map)['content'] as Map)['body']
            as String;
    final names = body.split(': ').last.split(' ');
    expect(names.length, greaterThan(40));
    expect(book['mautrix-bridgev2']!.reserved, containsAll(names));
  });

  test('the real prefix is that of the profile', () {
    all.forEach((name, turns) {
      final profile = profileOf(book, name);
      for (final turn in turns.where((turn) => turn['line'] == '> help')) {
        final body =
            (((turn['replies']! as List).first as Map)['content']
                    as Map)['body']
                as String;
        expect(profile.prefixIn(body), profile.prefix, reason: name);
      }
    });
  });

  test('a greeting leads to its profile', () {
    all.forEach((name, turns) {
      final first = (turns.first['replies']! as List).first as Map;
      if (first['content'] case {'body': final String greeting}) {
        final bot = book.recognise(greeting)!;
        expect(bot.profile.id, profileOf(book, name).id);
      }
    });
  });
}
