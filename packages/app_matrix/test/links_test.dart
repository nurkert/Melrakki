// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/links.dart';
import 'package:flutter_test/flutter_test.dart';

/// Links come from strangers. Only what is one in every part is read.
void main() {
  const person = PersonLink('@ben:example.org');
  final garden = RoomLink('#garden:example.org');
  final byId = RoomLink('!abc:example.org', servers: const ['example.org']);

  group('reads', () {
    final links = <String, ChatLink>{
      '@ben:example.org': person,
      '  @ben:example.org\n': person,
      '#garden:example.org': garden,
      '!abc:example.org': RoomLink('!abc:example.org'),
      '@ben:example.org:8448': const PersonLink('@ben:example.org:8448'),
      '@ben:[2001:db8::1]:8448': const PersonLink('@ben:[2001:db8::1]:8448'),
      'https://matrix.to/#/@ben:example.org': person,
      'https://matrix.to/#/%40ben%3Aexample.org': person,
      'HTTPS://Matrix.to/#/@ben:example.org': person,
      'https://matrix.to/#/#garden:example.org': garden,
      'https://matrix.to/#/%23garden%3Aexample.org': garden,
      'https://matrix.to/#/%23g%C3%A4rten:example.org': RoomLink(
        '#gärten:example.org',
      ),
      'https://matrix.to/#/!abc:example.org?via=example.org': byId,
      r'https://matrix.to/#/!abc:example.org/$ev?via=example.org&via=b.test':
          RoomLink(
            '!abc:example.org',
            servers: const ['example.org', 'b.test'],
            messageId: r'$ev',
          ),
      'matrix:u/ben:example.org': person,
      'matrix:u/ben:example.org?action=chat': person,
      'MATRIX:r/garden:example.org': garden,
      'matrix:roomid/abc:example.org?via=example.org': byId,
      // The newest chats have no server in their ID.
      'matrix:roomid/abcDEF_-1?via=example.org': RoomLink(
        '!abcDEF_-1',
        servers: const ['example.org'],
      ),
      'matrix:roomid/abc:example.org/e/ev?via=example.org': RoomLink(
        '!abc:example.org',
        servers: const ['example.org'],
        messageId: r'$ev',
      ),
      'matrix:r/garden:example.org/e/ev': RoomLink(
        '#garden:example.org',
        messageId: r'$ev',
      ),
    };
    for (final MapEntry(key: text, value: link) in links.entries) {
      test(text.trim(), () => expect(readMatrixLink(text), link));
    }

    test('the same after Uri has rewritten a link in a text', () {
      for (final MapEntry(key: text, value: link) in links.entries) {
        if (!text.contains(':/') && !text.startsWith('matrix:')) continue;
        expect(readMatrixLink('${Uri.parse(text)}'), link, reason: text);
      }
    });

    test('only a few servers, each once', () {
      final servers = [for (var i = 0; i < 50; i++) 'via=s$i.test'];
      final link = readMatrixLink(
        'https://matrix.to/#/!a:b.test?via=s0.test&${servers.join('&')}',
      );
      expect((link! as RoomLink).servers, [
        's0.test',
        's1.test',
        's2.test',
        's3.test',
        's4.test',
      ]);
    });
  });

  group('does not read', () {
    final texts = {
      'nothing': '',
      'a name': 'ben',
      'half an ID': '@ben',
      'an ID without a name': '@:example.org',
      'an address without a name': '#:example.org',
      'a server that is none': '@ben:exa_mple.org',
      'an address inside text': 'look at @ben:example.org',
      'a website': 'https://example.org/#/@ben:example.org',
      'a website that looks alike':
          'https://matrix.to.example.org/#/@ben:example.org',
      'a user before the website': 'https://matrix.to@example.org/#/@b:c.org',
      'no TLS': 'http://matrix.to/#/@ben:example.org',
      'something before the ID': 'https://matrix.to/x#/@ben:example.org',
      'a third part': r'https://matrix.to/#/!a:b.org/$ev/more',
      'an empty part': 'https://matrix.to/#/@ben:example.org/',
      'nothing after the website': 'https://matrix.to/#/',
      'a message of a person': r'https://matrix.to/#/@ben:example.org/$ev',
      'a person as a message': 'https://matrix.to/#/!a:b.org/@ben:example.org',
      'a message alone': r'https://matrix.to/#/$ev',
      'a group of the old kind': 'https://matrix.to/#/+group:example.org',
      'an address escaped twice': 'https://matrix.to/#/%2523garden:example.org',
      'a broken escape': 'https://matrix.to/#/%ZZ@ben:example.org',
      'a broken letter': 'https://matrix.to/#/%23g%C3:example.org',
      'an escaped line': 'https://matrix.to/#/%23a%0Ab:example.org',
      'an escaped zero': 'matrix:u/ben%00:example.org',
      'a server that is none to ask':
          'https://matrix.to/#/!a:b.org?via=a%2Fb.test',
      'one good and one bad server':
          'https://matrix.to/#/!a:b.org?via=b.org&via=%20',
      'a server in the app link': 'matrix://example.org/u/ben:example.org',
      'a slash first': 'matrix:/u/ben:example.org',
      'an unknown kind': 'matrix:x/ben:example.org',
      'an unknown second kind': 'matrix:r/garden:example.org/x/ev',
      'a message of a person in an app link':
          'matrix:u/ben:example.org/e/event',
      'too many parts': 'matrix:r/garden:example.org/e/ev/e/ev',
      'a part too few': 'matrix:r/garden:example.org/e',
      'an anchor': 'matrix:r/garden:example.org#more',
      'a program': 'javascript:alert(1)',
      'marks that turn text': '@ben\u202E:example.org',
      'escaped marks that turn text':
          'https://matrix.to/#/%23a%E2%80%AEb:example.org',
      'a name with letters nobody sees': '#gar\u200Bden:example.org',
      'joiners in an address': '#gar\u200Dden:example.org',
      'a letter that looks like a person': '@b\u0435n:example.org',
      'spaces inside': '#gar den:example.org',
      'an ID that is too long': '@${'a' * 250}:example.org',
      'an address that is too long': '#${'ä' * 130}:example.org',
      'a huge text': 'https://matrix.to/#/@ben:example.org?${'a' * 100000}',
      'many signs': 'https://matrix.to/#/${'#' * 1900}',
    };
    for (final MapEntry(:key, value: text) in texts.entries) {
      test(key, () => expect(readMatrixLink(text), isNull));
    }
  });

  group('writes what it reads', () {
    final links = <ChatLink>[
      person,
      const PersonLink('@b/e?n%20#x:example.org'),
      garden,
      RoomLink('#gärten/a?b#c%:example.org'),
      byId,
      RoomLink(
        '!a/b:example.org',
        servers: const ['example.org', '[2001:db8::1]:8448'],
        messageId: r'$a/b+c?d',
      ),
      RoomLink('!abcDEF_-1', messageId: r'$ev'),
    ];
    for (final form in LinkForm.values) {
      for (final (i, link) in links.indexed) {
        test('${form.name} $i', () {
          final text = '${writeMatrixLink(link, form)}';
          expect(readMatrixLink(text), link, reason: text);
          expect(
            text,
            startsWith(
              form == LinkForm.web ? 'https://matrix.to/#/' : 'matrix:',
            ),
          );
        });
      }
    }

    test('so that others can read it', () {
      expect(
        '${writeMatrixLink(byId, LinkForm.web)}',
        'https://matrix.to/#/!abc:example.org?via=example.org',
      );
      expect(
        '${writeMatrixLink(garden, LinkForm.web)}',
        'https://matrix.to/#/%23garden:example.org',
      );
      expect(
        '${writeMatrixLink(garden, LinkForm.app)}',
        'matrix:r/garden:example.org',
      );
    });
  });
}
