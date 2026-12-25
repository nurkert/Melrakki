// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'support.dart';

/// The dialogues that server/dialogues/record.py has with the real programs.
/// It writes "?" where a sentence is new; then the test below names what the
/// profile makes of it, and somebody has to decide whether that is right.
Map<String, List<Map<String, Object?>>> _dialogues() => {
  for (final file in Directory('test/data/dialogues').listSync())
    file.uri.pathSegments.last.split('.').first: jsonList(file.path),
};

const _commands = {
  'help': 'help',
  'version': 'version',
  'list-logins': 'accounts',
  'ping': 'accounts',
  'logout': 'logout',
  'cancel': 'cancel',
  'search': 'search',
  'resolve-identifier': 'resolveIdentifier',
  'start-chat': 'createDm',
  'create-group': 'createGroup',
  'relogin': 'relogin',
  'login': 'login',
  'join': 'joinByLink',
};

BotProfile _profileOf(ProfileBook book, String dialogue) => switch (dialogue) {
  'whatsapp' ||
  'telegram' ||
  'signal' ||
  'linkedin' ||
  'instagram' => book['mautrix-$dialogue']!,
  'meta' => book['mautrix-messenger']!,
  'discord' => book['mautrix-discord-legacy']!,
  _ => book['example']!,
};

/// The action that a line of the script starts, or null.
BotAction? _started(BotProfile profile, String line) {
  if (!line.startsWith('> ') && !line.startsWith('>> ')) return null;
  final words = line.split(' ').skip(1).toList();
  if (words.first == profile.prefix) words.removeAt(0);
  if (words case ['guilds', 'status']) return profile.actions['communities'];
  if (words case ['guilds', 'bridge', _])
    return profile.actions['addCommunity'];
  if (profile.id == 'mautrix-discord-legacy') {
    final flow = switch (words) {
      ['login'] => 'qr',
      ['login-token', ...] => 'browser',
      _ => null,
    };
    if (flow != null) {
      return profile.logins.firstWhere((login) => login.flow == flow).action;
    }
  }
  final name = _commands[words.first];
  return profile.actions[name == 'login' && words.last == 'nonsense'
      ? 'flows'
      : name];
}

void main() {
  final book = testBook();
  final dialogues = _dialogues();

  test('every reply in a dialogue means what it should', () {
    expect(dialogues, hasLength(13));
    final wrong = <String>[];
    var count = 0;
    dialogues.forEach((name, turns) {
      final profile = _profileOf(book, name);
      final reader = ReplyReader(profile, server: 'matrix.test');
      BotAction? action;
      for (final turn in turns) {
        action = _started(profile, turn['line']! as String) ?? action;
        for (final reply in (turn['replies']! as List).cast<Map>()) {
          if (!reply.containsKey('content')) continue;
          count++;
          final content = (reply['content'] as Map).cast<String, Object?>();
          final means = describe(
            reader.read(BotMessage.fromContent(content), action: action),
          );
          if (means != reply['is']) {
            wrong.add(
              '$name, "${turn['line']}": ${jsonEncode(content['body'])}\n'
              '  is:    ${jsonEncode(reply['is'])}\n'
              '  means: ${jsonEncode(means)}',
            );
          }
        }
      }
    });
    expect(wrong, isEmpty, reason: wrong.join('\n'));
    expect(count, greaterThan(250));
  });

  test('every command of the framework is known as one', () {
    final turn = dialogues['sign-in']!.firstWhere(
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
    dialogues.forEach((name, turns) {
      final profile = _profileOf(book, name);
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
    dialogues.forEach((name, turns) {
      final first = (turns.first['replies']! as List).first as Map;
      if (first['content'] case {'body': final String greeting}) {
        final bot = book.recognise(greeting)!;
        expect(bot.profile.id, _profileOf(book, name).id);
      }
    });
  });
}
