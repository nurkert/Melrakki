// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'support.dart';

BotAction? _action(BotProfile profile, Map<String, Object?> entry) {
  for (final login in profile.logins) {
    if (login.flow == entry['login']) return login.action;
  }
  return profile.actions[entry['action']];
}

Map<String, Object?> _content(Map<String, Object?> entry) =>
    (entry['content']! as Map).cast();

BotMessage _message(String body) =>
    BotMessage.fromContent({'msgtype': 'm.notice', 'body': body});

void main() {
  final book = testBook();
  ReplyReader reader(Object? profile) =>
      ReplyReader(book[profile! as String]!, server: 'matrix.test');

  for (final (file, what) in [
    ('recorded', 'recorded from other versions than the pinned ones'),
    ('written', 'written after the source'),
  ]) {
    final entries = jsonList('test/data/$file.json');
    test('every reply $what means what it should', () {
      expect(entries.length, greaterThan(25));
      for (final entry in entries) {
        final own = reader(entry['profile']);
        final reply = own.read(
          BotMessage.fromContent(_content(entry)),
          action: _action(own.profile, entry),
        );
        expect(describe(reply), entry['is'], reason: '$entry');
      }
    });
  }

  test('a changed sentence is never a success', () {
    final random = Random(1);
    var tried = 0;
    for (final entry in [
      ...jsonList('test/data/recorded.json'),
      ...jsonList('test/data/written.json'),
    ]) {
      final own = reader(entry['profile']);
      final action = _action(own.profile, entry);
      // Cutting a forged one can leave the true sentence it is made from.
      if ('${entry['is']}'.startsWith('not understood')) continue;
      final body = _content(entry)['body']! as String;
      final wasSuccess = '${entry['is']}'.startsWith(RegExp('done|items'));
      for (var i = 0; i < 40; i++) {
        final at = random.nextInt(body.length + 1);
        final to = at + random.nextInt(body.length - at + 1);
        final changed = switch (i % 4) {
          0 => body.substring(0, at),
          1 => body.substring(at),
          2 => body.replaceRange(
            at,
            to,
            String.fromCharCode(random.nextInt(0x10000)),
          ),
          _ => body.substring(0, at) + body.substring(at) * 3,
        };
        final reply = own.read(_message(changed), action: action);
        tried++;
        if (!wasSuccess) {
          expect(reply, isNot(isA<DoneReply>()), reason: changed);
        }
        if (reply is ItemsReply && !wasSuccess) fail('list: $changed');
        for (final word in ['not', 'could not be', 'will be', 'never']) {
          final denied = body.replaceFirst(' ', ' $word ');
          if (denied == body || i > 0) continue;
          expect(
            own.read(_message(denied), action: action),
            isNot(isA<DoneReply>()),
            reason: denied,
          );
        }
        for (final before in ['Login failed: ', 'No. ', '> ', ' ']) {
          expect(
            own.read(_message('$before$body'), action: action),
            isNot(anyOf(isA<DoneReply>(), isA<ItemsReply>(), isA<WebReply>())),
          );
        }
      }
    }
    expect(tried, greaterThan(9000));
  });

  test('no content makes reading throw', () {
    final values = <Object?>[
      null, 1, true, '', 'x', 'm.text', 'm.image', 'm.replace', r'$1', //
      <Object?>[], <String, Object?>{}, 'a' * 20000, '\ud800', '\u0000',
      {'rel_type': 'm.replace', 'event_id': r'$1'},
      {'msgtype': 'm.text', 'body': 'Logged out'},
      {'remote_id': 'a b', 'state_event': 'CONNECTED'},
      {'remote_id': 1, 'state_event': <Object?>[]},
    ];
    const keys = [
      'msgtype', 'body', 'm.relates_to', 'm.new_content', //
      'fi.mau.bridge_state',
    ];
    final random = Random(2);
    final own = reader('example');
    for (var i = 0; i < 20000; i++) {
      final reply = own.read(
        BotMessage.fromContent({
          for (final key in keys)
            if (random.nextBool()) key: values[random.nextInt(values.length)],
        }),
      );
      expect(reply, isNot(anyOf(isA<DoneReply>(), isA<AccountReply>())));
    }
  });

  test('a new version is read, and one without content says nothing', () {
    final relation = {'rel_type': 'm.replace', 'event_id': r'$old'};
    final message = BotMessage.fromContent({
      'msgtype': 'm.image',
      'body': 'old',
      'm.new_content': {'msgtype': 'm.image', 'body': 'new'},
      'm.relates_to': relation,
    });
    expect(message.replaces, r'$old');
    expect(describe(reader('example').read(message)), 'show qr new');
    expect(
      BotMessage.fromContent({
        'msgtype': 'm.text',
        'body': 'Logged out',
        'm.relates_to': relation,
      }).body,
      isNull,
    );
    expect(
      BotMessage.fromContent({
        'body': 'x',
        'm.relates_to': {
          'm.in_reply_to': {'event_id': r'$mine'},
        },
      }).answers,
      r'$mine',
    );
  });

  test('a QR code has to be possible', () {
    BotReply read(String body) =>
        reader('example')
            .read(BotMessage.fromContent({'msgtype': 'm.image', 'body': body}));
    expect(read('a' * 2900), isA<ShowReply>());
    expect(read('a' * 2901), isA<NotUnderstoodReply>());
    expect(read('a\u202eb'), isA<NotUnderstoodReply>());
  });

  test('a list has an end', () {
    final own = reader('example');
    final short = own.read(
      _message([for (var i = 0; i < 600; i++) '* `$i` () - ``'].join('\n')),
      action: own.profile.actions['accounts'],
    );
    expect((short as ItemsReply).isComplete, isFalse);
    expect(short.items, hasLength(500));
  });

  test('text of a bot cannot hide or turn anything', () {
    expect(BridgeText(' a\u202eb\u200bc\nd\u0007 ').value, 'abc\nd');
    expect(BridgeText('a\u{1F422}', max: 2).value, 'a');
    expect(BridgeText('abc', max: 2), BridgeText('ab'));
    expect({BridgeText('a'), BridgeText('a')}, hasLength(1));
    expect('${const Secret('hidden')}', 'Secret');
  });

  test('the prefix is learnt from the help', () {
    final profile = book['mautrix-instagram']!;
    final help = jsonList('test/data/recorded.json').firstWhere(
      (entry) => entry['from'] == 'instagram' && entry['action'] == 'help',
    );
    expect(profile.prefix, '!ig');
    expect(profile.prefixIn(_content(help)['body']! as String), '!meta');
    expect(profile.prefixIn('Use `!evil`'), isNull);
    expect(
      profile.prefixIn(
        'This is your management room: prefixing commands with '
        '`!${'x' * 40}` is not required.',
      ),
      isNull,
    );
  });

  test('states of accounts', () {
    final profile = book['example']!;
    expect(profile.stateOf('CONNECTED'), LoginState.connected);
    expect(profile.stateOf('BAD_CREDENTIALS'), LoginState.signInAgain);
    expect(profile.stateOf('SOMETHING_NEW'), LoginState.unknown);
    expect(profile.stateOf(null), LoginState.unknown);
  });
}
