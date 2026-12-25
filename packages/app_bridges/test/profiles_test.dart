// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'mini_schema.dart';
import 'support.dart';

Map<String, Object?> _map(String text) =>
    jsonDecode(text) as Map<String, Object?>;

/// A small profile, changed by [edit].
String _own(void Function(Map<String, dynamic> json) edit) {
  final json = <String, dynamic>{
    'schema': 1,
    'id': 'own',
    'service': <String, dynamic>{'id': 'own', 'name': 'Own'},
    'prefix': <String, dynamic>{'default': '!own'},
    'actions': <String, dynamic>{
      'accounts': <String, dynamic>{
        'send': 'list',
        'replies': <dynamic>[
          <String, dynamic>{'when': 'None', 'then': 'items'},
        ],
      },
    },
    'replies': <dynamic>[
      <String, dynamic>{'when': 'Done', 'then': 'done'},
    ],
    'web': <String, dynamic>{
      'own': <String, dynamic>{
        'url': 'https://www.example.com/login',
        'domains': <dynamic>['example.com'],
        'values': <dynamic>[
          <String, dynamic>{'name': 'a', 'from': 'cookie'},
        ],
      },
    },
  };
  edit(json);
  return jsonEncode(json);
}

ProfileException? _problem(String text) => ProfileBook.read(
  bundledProfiles(),
  added: {'own.json': text},
).problems['own.json'];

void main() {
  final schema = MiniSchema(_map(fileText('profiles/profile.schema.json')));

  test('all profiles of the app can be read and follow the schema', () {
    final book = testBook();
    expect(book.problems, isEmpty);
    expect(book.profiles.map((profile) => profile.service?.value).toSet(), {
      null, 'whatsapp', 'telegram', 'signal', 'instagram', 'discord', //
      'linkedin', 'messenger', 'example',
    });
    for (final MapEntry(:key, :value) in bundledProfiles().entries) {
      expect(schema.problems(_map(value)), isEmpty, reason: key);
    }
    expect(_problem(_own((_) {})), isNull);
    expect(schema.problems(_map(_own((_) {}))), isEmpty);
  });

  test('a profile adds to the one it extends', () {
    final book = testBook();
    final signal = book['mautrix-signal']!;
    final whatsapp = book['mautrix-whatsapp']!;
    expect(signal.actions, isNot(contains('search')));
    expect(signal.abilities, {'resolveIdentifier', 'createDm', 'createGroup'});
    expect(whatsapp.abilities, containsAll(['search', 'joinByLink']));
    expect(whatsapp.reserved, containsAll(['help', 'accept']));
    expect(whatsapp.actions['createDm']!.send, 'start-chat {account} {person}');
    expect(whatsapp.actions['createDm']!.replies, isNotEmpty);
    expect(signal.actions['createGroup']!.group!.name, GroupName.required);
    expect(whatsapp.actions['createGroup']!.place, CommandPlace.newRoom);
    expect(book['mautrix-discord-legacy']!.risk, RiskLevel.high);
    expect(whatsapp.isGhost('whatsapp_15550100'), isTrue);
    expect(whatsapp.isGhost('admin'), isFalse);
  });

  group('refuses', () {
    final bad = <String, String>{
      'nothing': '',
      'no object': '[]',
      'too much': '"${'x' * 70000}"',
      'endless nesting': '[' * 60000,
      'another version': _own((p) => p['schema'] = 2),
      'no ID': _own((p) => p.remove('id')),
      'no prefix': _own((p) => p.remove('prefix')),
      'an unknown key': _own((p) => p['script'] = 'x'),
      'an unknown action': _own((p) => p['actions']['format'] = {'send': 'x'}),
      'an unknown base': _own((p) => p['extends'] = 'none'),
      'a base that extends': _own((p) => p['extends'] = 'mautrix-signal'),
      'the ID of a profile of the app': _own((p) => p['id'] = 'mautrix-signal'),
      'a list that is none': _own((p) => p['reserved'] = 'help'),
      'a hidden list below a base': _own(
        (p) => p
          ..['extends'] = 'mautrix-bridgev2'
          ..['reserved'] = 'help',
      ),
      'looking around': _own((p) => p['replies'][0]['when'] = '(?=a)a'),
      'a reference back': _own((p) => p['replies'][0]['when'] = r'(a)\1'),
      'a pattern that leaves its brackets': _own(
        (p) => p['replies'][0]['when'] = 'a)|(?:b',
      ),
      'a huge pattern': _own(
        (p) => p['replies'][0]['when'] = '((a{100}){100}){10}',
      ),
      'a long pattern': _own((p) => p['replies'][0]['when'] = 'a' * 601),
      'a success for everything': _own(
        (p) => p['replies'][0]['when'] = '(?s:.*)',
      ),
      'a success for failures': _own(
        (p) => p['replies'][0]['when'] = 'Login .*',
      ),
      'an unknown part': _own((p) => p['replies'][0]['when'] = '(?P<x>a)b'),
      'a question without a field': _own(
        (p) => p['replies'][0]['then'] = 'ask',
      ),
      'a failure without a reason': _own(
        (p) => p['replies'][0]['then'] = 'fail',
      ),
      'a reason that only the app knows': _own(
        (p) => p['replies'][0]
          ..['then'] = 'fail'
          ..['reason'] = 'noAnswer',
      ),
      'a list without lines': _own(
        (p) => p['replies'][0]
          ..['when'] = 'List: (?P<list>.+)'
          ..['then'] = 'items',
      ),
      'a QR code as text': _own(
        (p) => p['replies'][0]
          ..['when'] = '(?P<data>.+)'
          ..['then'] = 'qr',
      ),
      'too many patterns': _own(
        (p) => p['replies'] = [
          for (var i = 0; i < 300; i++) {'when': 'Done $i', 'then': 'done'},
        ],
      ),
      'a page without encryption': _own(
        (p) => p['web']['own']['url'] = 'http://www.example.com/',
      ),
      'a page outside its domains': _own(
        (p) => p['web']['own']['url'] = 'https://example.org/',
      ),
      'a whole top-level domain': _own(
        (p) => p['web']['own']['domains'] = ['com'],
      ),
      'an address as a domain': _own(
        (p) => p['web']['own']['domains'] = ['example.com', '127.0.0.1'],
      ),
      'a cookie of others': _own(
        (p) => p['web']['own']['values'][0]['domain'] = 'example.org',
      ),
      'a value twice': _own(
        (p) => p['web']['own']['values'].add({'name': 'a', 'from': 'cookie'}),
      ),
      'a page without values': _own(
        (p) => p['web']['own']['values'] = <dynamic>[],
      ),
      'a header without a name': _own(
        (p) => p['web']['own']['values'][0]['from'] = 'header',
      ),
      'two pages for one domain': _own(
        (p) => p['web']['other'] = {
          ...p['web']['own'] as Map,
          'url': 'https://a.example.com/',
          'domains': ['a.example.com'],
        },
      ),
      'a gap without a parameter': _own(
        (p) => p['actions']['accounts']['send'] = 'list {x}',
      ),
      'a command of two lines': _own(
        (p) => p['actions']['accounts']['send'] = 'list\nlogout',
      ),
      'a command that is a parameter': _own(
        (p) => p['actions']['accounts']
          ..['send'] = '{x}'
          ..['params'] = {
            'x': {'kind': 'text'},
          },
      ),
      'text in the middle': _own(
        (p) => p['actions']['accounts']
          ..['send'] = 'list {x} y'
          ..['params'] = {
            'x': {'kind': 'text'},
          },
      ),
      'a secret from an unknown page': _own(
        (p) => p['actions']['accounts']
          ..['send'] = 'list {x}'
          ..['params'] = {
            'x': {'kind': 'secret', 'web': 'none'},
          },
      ),
      'a prefix with a space': _own((p) => p['prefix']['default'] = '! x'),
      'an endless wait': _own(
        (p) => p['actions']['accounts']['timeout'] = 100000,
      ),
    };
    for (final MapEntry(key: what, value: text) in bad.entries) {
      test(what, () {
        final book = ProfileBook.read(
          bundledProfiles(),
          added: {'own.json': text},
        );
        expect(book.problems.keys, ['own.json']);
        expect(book.profiles, hasLength(bundledProfiles().length));
        expect(
          '${book.problems.values.single}',
          startsWith('ProfileException'),
        );
      });
    }

    test('a file with the name of one of the app', () {
      final book = ProfileBook.read(
        bundledProfiles(),
        added: {'signal.json': _own((_) {})},
      );
      expect(book.problems.keys, ['signal.json']);
      expect(book['mautrix-signal'], isNotNull);
      expect(book['own'], isNull);
    });
  });

  test('a changed profile is read or refused, and agrees with the schema', () {
    final random = Random(3);
    const junk = <Object?>[
      null, 0, -1, true, '', 'x', '(', '.*', '{x}', 'done', 1.5, //
      <Object?>[], <String, Object?>{}, [1], {'a': 1},
    ];
    Object? change(Object? value, int depth) {
      if (depth == 0 || value is! Map && value is! List) {
        return junk[random.nextInt(junk.length)];
      }
      if (value is Map) {
        if (value.isEmpty) return junk[random.nextInt(junk.length)];
        final key = value.keys.elementAt(random.nextInt(value.length));
        if (random.nextInt(8) == 0) return {...value}..remove(key);
        return {...value, key: change(value[key], depth - 1)};
      }
      final list = [...value! as List<Object?>];
      if (list.isEmpty) return junk[random.nextInt(junk.length)];
      final at = random.nextInt(list.length);
      list[at] = change(list[at], depth - 1);
      return list;
    }

    final files = bundledProfiles();
    final base = {'mautrix-bridgev2.json': files['mautrix-bridgev2.json']!};
    final own = _map(
      files['discord.json']!.replaceAll('mautrix-discord-legacy', 'own'),
    );
    var refused = 0;
    for (var i = 0; i < 1500; i++) {
      final changed = change(own, 1 + random.nextInt(7));
      final book = ProfileBook.read(
        base,
        added: {'own.json': jsonEncode(changed)},
      );
      if (book.problems.isNotEmpty) {
        refused++;
      } else {
        // The app is never less strict than the schema.
        expect(schema.problems(changed), isEmpty, reason: '$changed');
      }
    }
    expect(refused, greaterThan(500));
  });

  test('the worst profile cannot stop the app', () {
    // Each tries to make the work as large as its limits allow.
    final text = _own((p) {
      p['replies'] = [
        for (var i = 0; i < 200; i++)
          {'when': '(?:(?:a|a?|.*a){1,8}.{0,9}){1,3}b$i', 'then': 'note'},
      ];
    });
    final loading = Stopwatch()..start();
    final book = ProfileBook.read({'own.json': text});
    loading.stop();
    expect(book.problems, isEmpty);
    final reading = Stopwatch()..start();
    final reply = ReplyReader(
      book['own']!,
      server: 'matrix.test',
    ).read(BotMessage(body: 'a' * BotMessage.maxBody));
    reading.stop();
    expect(reply, isA<NotUnderstoodReply>());
    expect(loading.elapsed, lessThan(const Duration(seconds: 5)));
    expect(reading.elapsed, lessThan(const Duration(seconds: 3)));
  });

  group('a bot is recognised', () {
    final book = testBook();
    String hello(String service) =>
        "Hello, I'm a $service bridge bot.\n\nUse `help` for help or `login` "
        'to log in.\n\nThis room has been marked as your management room.';

    test('by its greeting', () {
      for (final (service, id) in [
        ('WhatsApp', 'mautrix-whatsapp'),
        ('Instagram', 'mautrix-instagram'),
        ('Facebook Messenger', 'mautrix-messenger'),
      ]) {
        final bot = book.recognise(hello(service))!;
        expect(bot.profile.id, id);
        expect(bot.isGeneral, isFalse);
      }
      expect(
        book
            .recognise(
              "Hello, I'm a Signal bridge bot.\n\nUse `!s help` for help.",
            )!
            .profile
            .id,
        'mautrix-signal',
      );
    });

    test('as an old or a new one', () {
      final old = book.recognise("Hello, I'm a Discord bridge bot.")!;
      expect(old.profile.id, 'mautrix-discord-legacy');
      final next = book.recognise(hello('Discord'))!;
      expect(next.profile.id, 'mautrix-bridgev2');
      expect(next.serviceName.value, 'Discord');
      expect(next.isGeneral, isTrue);
    });

    test('by its program, where it says more', () {
      const version = BotVersion('other', '1');
      final bot = book.recognise(hello('WhatsApp'), version: version)!;
      expect(bot.isGeneral, isTrue);
    });

    test('not at all if it greets differently', () {
      expect(book.recognise('Hello!'), isNull);
      expect(book.recognise('x' * 3000), isNull);
    });

    test('without a profile of its own and can still sign in', () {
      final general = book.recognise(hello('Never Heard'))!;
      final profile = general.profile;
      final reader = ReplyReader(profile, server: 'matrix.test');
      String read(String action, String body) => describe(
        reader.read(BotMessage(body: body), action: profile.actions[action]),
      );
      expect(profile.actions['login']!.command({'flow': 'qr'}), 'login qr');
      expect(
        read(
          'flows',
          'Invalid login flow `?`. Available options:\n\n* `qr` - QR',
        ),
        'items [qr | QR]',
      );
      expect(
        read('login', 'Please enter your Magic word'),
        'ask unknown "Magic word"',
      );
      expect(
        read('login', 'Login URL: <https://example.com/>'),
        'not understood pageRefused',
      );
      expect(
        read('accounts', '* `1` (Erika) - `CONNECTED`'),
        'items [1 | Erika | CONNECTED]',
      );
      expect(profile.logins, isEmpty);
    });
  });
}
