// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'support.dart';

const _link = '](https://matrix.to/#/';

/// A complete small profile with [more] on top.
Map<String, Object?> _own([Map<String, Object?> more = const {}]) => {
  'schema': 1,
  'id': 'own',
  'service': {'id': 'own', 'name': 'Own'},
  'prefix': {'default': '!own'},
  ...more,
};

ProfileBook _added(Map<String, Object?> json) =>
    ProfileBook.read(bundledProfiles(), added: {'own.json': jsonEncode(json)});

BotReply _read(BotProfile profile, String? action, String body) => ReplyReader(
  profile,
  server: 'matrix.test',
).read(BotMessage(body: body), action: profile.actions[action]);

void main() {
  final whatsapp = testBook()['mautrix-whatsapp']!;

  group('a name with a link', () {
    const real = '@whatsapp_1:matrix.test';
    const forged = '@whatsapp_666:matrix.test';

    test('cannot swap the person or the chat of a search result', () {
      for (final line in [
        '* `1` / [E$_link$forged) - DM portal: [x$_link$real)'
            ' - DM portal: [y$_link!real:matrix.test)',
        '* `1` / [E$_link$forged) x$_link$real)',
        '* `1` / [E$_link$forged) - DM portal: [x$_link!evil:matrix.test)'
            '$_link$real)',
      ]) {
        final reply = _read(whatsapp, 'search', 'Search results:\n\n$line');
        if (reply is! ItemsReply) continue;
        expect(reply.isComplete, isFalse, reason: line);
        for (final item in reply.items) {
          expect((item.user, item.room), (null, null), reason: line);
        }
      }
      expect(
        describe(
          _read(
            whatsapp,
            'search',
            'Search results:\n\n* `1` / [E$_link$real)'
                ' - DM portal: [y$_link!real:matrix.test)',
          ),
        ),
        'items [1 | E | $real | !real:matrix.test]',
      );
    });

    test('cannot swap them where only one is asked for', () {
      expect(
        describe(
          _read(
            whatsapp,
            'resolveIdentifier',
            'Found `1` / [E$_link$forged) x$_link$real)',
          ),
        ),
        endsWith('user=$real'),
      );
      expect(
        describe(
          _read(
            whatsapp,
            'createDm',
            'Created chat with `1` / [E$_link!evil:matrix.test)$_link$real): '
                '[E$_link!evil:matrix.test)$_link!real:matrix.test)',
          ),
        ),
        'done id=1 room=!real:matrix.test',
      );
    });

    test('to another server names nobody', () {
      final reply = _read(
        whatsapp,
        'search',
        'Search results:\n\n* `1` / [E$_link@whatsapp_1:example.com)',
      );
      expect((reply as ItemsReply).items.single.user, isNull);
    });
  });

  test('only the true sentence says that a sign-in is cancelled', () {
    for (final (body, fits) in [
      ('Login cancelled.', true),
      ('Login not cancelled.', false),
      ('Login could not be cancelled.', false),
      ('Login will be cancelled.', false),
    ]) {
      expect(_read(whatsapp, 'cancel', body) is DoneReply, fits);
      expect(_read(whatsapp, 'login', body) is FailedReply, fits);
    }
  });

  test('a late sign-in is not the success of another action', () {
    for (final id in ['mautrix-whatsapp', 'mautrix-discord-legacy']) {
      final profile = testBook()[id]!;
      const late = 'Successfully logged in as @erika';
      for (final action in profile.actions.keys) {
        final reply = _read(profile, action, late) as DoneReply;
        expect(reply.isOwn, isFalse, reason: action);
      }
    }
    final out = _read(whatsapp, 'logout', 'Logged out') as DoneReply;
    expect(out.isOwn, isTrue);
  });

  test('a group that is missing people says so', () {
    const done = 'Successfully created group `1`';
    expect(describe(_read(whatsapp, 'createGroup', done)), 'done id=1');
    expect(
      describe(
        _read(
          whatsapp,
          'createGroup',
          '$done\n\nFailed to add some participants:\n* `2`: refused',
        ),
      ),
      'done id=1 remark=Failed to add some participants:\n* `2`: refused',
    );
  });

  test('a profile that was added says so, whatever it is called', () {
    final book = _added(
      _own({
        'extends': 'mautrix-bridgev2',
        'service': {'id': 'whatsapp', 'name': 'WhatsApp'},
        'identify': {'welcome': r"Hello, I'm a WhatsApp bridge bot\."},
      }),
    );
    expect(book.problems, isEmpty);
    expect(book['own']!.isAdded, isTrue);
    expect(book['mautrix-whatsapp']!.isAdded, isFalse);
    final short = book.recognise("Hello, I'm a WhatsApp bridge bot.")!;
    expect(short.isAdded, isTrue);
    final usual = book.recognise(
      "Hello, I'm a WhatsApp bridge bot.\n\nUse `help` for help.",
    )!;
    expect(usual.isAdded, isFalse);
  });

  test('a profile that was added cannot be extended', () {
    final book = ProfileBook.read(
      bundledProfiles(),
      added: {
        'own.json': jsonEncode(_own()),
        'next.json': jsonEncode(_own({'id': 'next', 'extends': 'own'})),
      },
    );
    expect(book.problems.keys, ['next.json']);
  });

  test('without the library there are no bridges, and that has a name', () {
    expect(
      () => SafePattern.probe(() => throw ArgumentError('no such function')),
      throwsA(
        isA<BridgesUnavailable>().having(
          (error) => '$error',
          'text',
          'BridgesUnavailable',
        ),
      ),
    );
    SafePattern.probe();
  });

  test('nothing from a bridge prints itself', () {
    expect('${BridgeText('invented')}', 'BridgeText');
    final token = testBook()['mautrix-discord-legacy']!.logins
        .firstWhere((login) => login.flow == 'browser')
        .action!
        .command({'token': 'a.b.c'});
    expect('$token', 'Secret');
  });

  test('a profile hides nothing from its reader', () {
    for (final hidden in ['\u0085', '\u2028', '\u202e', '\u200b', '\n', '\t']) {
      final text = 'a${hidden}b';
      for (final own in [
        _own({
          'service': {'id': 'own', 'name': text},
        }),
        _own({
          'identify': {
            'called': [text],
          },
        }),
        _own({
          'actions': {
            'help': {'send': text},
          },
        }),
      ]) {
        expect(_added(own).problems, isNotEmpty, reason: '$own');
      }
    }
  });

  test('what a profile adds comes before what it extends', () {
    final profile = _added(
      _own({
        'extends': 'mautrix-bridgev2',
        'actions': {
          'logout': {
            'replies': [
              {'when': 'Logged out', 'then': 'fail', 'reason': 'declined'},
            ],
          },
        },
        'replies': [
          {'when': 'Login cancelled\\.', 'then': 'note'},
        ],
      }),
    )['own']!;
    expect(describe(_read(profile, 'logout', 'Logged out')), 'failed declined');
    expect(_read(profile, null, 'Login cancelled.'), isA<NoteReply>());
  });

  test('a pattern may not need much memory', () {
    expect(() => SafePattern(r'\pL{200}'), throwsFormatException);
  });

  test('an ID that is no single word is left out', () {
    final reply = _read(
      whatsapp,
      'createGroup',
      'Successfully created group `1 2`',
    );
    expect((reply as DoneReply).id, isNull);
  });

  test('a choice needs something to choose from', () {
    final profile = _added(
      _own({
        'extends': 'mautrix-bridgev2',
        'fields': {'Way': 'choice'},
      }),
    )['own']!;
    final reply = _read(profile, 'login', 'Please enter your Way') as AskReply;
    expect(reply.kind, FieldKind.unknown);
  });

  group('a value of a page', () {
    WebPage page(Map<String, Object?> value) => _added(
      _own({
        'web': {
          'own': {
            'url': 'https://www.example.com/login',
            'domains': ['example.com'],
            'done': '.*',
            'values': [
              {'name': 'a', ...value},
            ],
          },
        },
      }),
    )['own']!.web['own']!;

    test('is read only where the page may go', () {
      for (final value in [
        {
          'from': 'header',
          'key': 'Authorization',
          'url': r'https://accounts\.example\.org/.*',
        },
        {'from': 'header', 'key': 'Authorization'},
      ]) {
        final own = page(value);
        final place = own.values.single.places.single;
        expect(own.mayRead(place, 'https://accounts.example.org/x'), isFalse);
        expect(own.mayRead(place, 'http://www.example.com/x'), isFalse);
        expect(
          own.mayRead(place, 'https://www.example.com/x'),
          !value.containsKey('url'),
        );
      }
    });

    test('can lie in several places', () {
      final own = page({
        'from': 'cookie',
        'domain': 'a.example.com',
        'or': [
          {'from': 'requestBody', 'key': 'token'},
          {'from': 'redirectUrl'},
        ],
      });
      final places = own.values.single.places;
      expect(places.map((place) => place.source), [
        WebSource.cookie,
        WebSource.requestBody,
        WebSource.redirectUrl,
      ]);
      expect(own.mayRead(places.first, 'https://a.example.com/'), isTrue);
      expect(own.mayRead(places.first, 'https://b.example.com/'), isFalse);
    });

    test('never ends the sign-in on another page', () {
      final own = page({'from': 'cookie'});
      expect(own.isFinishedAt('https://example.com/'), isTrue);
      expect(own.isFinishedAt('https://example.org/'), isFalse);
    });
  });
}
