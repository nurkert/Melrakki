// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final book = testBook();
  BotAction action(String profile, String name) =>
      book['mautrix-$profile']!.actions[name]!;
  final refuses = throwsA(isA<ParamException>());

  test('a command is filled in once', () {
    final search = action('whatsapp', 'search');
    expect(
      search.line({'account': '1', 'query': ' {account} x '}),
      'search 1 {account} x',
    );
    expect(() => search.line({'account': '1'}), refuses);
    expect(() => search.line({'account': '1 2', 'query': 'x'}), refuses);
    expect(() => search.line({'account': '1', 'query': 'x\ny'}), refuses);
    expect(
      () => search.line({'account': '1', 'query': 'x', 'more': ''}),
      refuses,
    );
    expect('${const ParamException('query')}', 'ParamException(query)');
  });

  test('a person has to be named the way the service knows', () {
    String start(String profile, String person) => action(
      profile,
      'createDm',
    ).line({'account': '1', 'person': person}).split(' ').last;

    expect(start('whatsapp', '+49 (30) 23125-100'), '+493023125100');
    expect(() => start('whatsapp', '@erika'), refuses);
    expect(start('telegram', '@erika'), '@erika');
    expect(start('telegram', 'https://t.me/erika'), 'https://t.me/erika');
    expect(start('signal', 'erika.01'), 'erika.01');
    expect(
      start('signal', 'https://signal.me/#eu/abc'),
      'https://signal.me/#eu/abc',
    );
    expect(() => start('signal', '03023125100'), refuses);
    expect(() => start('linkedin', 'Erika Example'), refuses);
  });

  test('a link has to lead to the service', () {
    final join = action('whatsapp', 'joinByLink');
    expect(
      join.line({'link': 'https://chat.whatsapp.com/abc'}),
      'join https://chat.whatsapp.com/abc',
    );
    for (final link in [
      'https://chat.whatsapp.com.example.com/abc',
      'https://chat.whatsapp.com/abc def',
      'javascript:alert(1)',
      '',
    ]) {
      expect(() => join.line({'link': link}), refuses, reason: link);
    }
    expect(
      action(
        'telegram',
        'joinByLink',
      ).line({'account': '1', 'link': 't.me/+abc'}),
      'join 1 t.me/+abc',
    );
  });

  test('a token has its form', () {
    final login = book['mautrix-discord-legacy']!.logins
        .firstWhere((login) => login.flow == 'browser')
        .action!;
    expect(login.params['token']!.web, 'discord');
    expect(login.line({'token': 'a.b.c'}), 'login-token user a.b.c');
    expect(() => login.line({'token': 'a.b c'}), refuses);
    expect(() => login.line({'token': 'abc'}), refuses);
  });

  test('an entry that the bot would run is recognised', () {
    final profile = book['mautrix-whatsapp']!;
    bool runs(String entry) => profile.runsAsCommand(entry, prefix: '!wa');
    for (final entry in [
      'help',
      'help me please',
      'HELP me',
      '  cancel',
      'Login 1',
      '\u0085pm x', //
      'accept', 'F\u0130LTER x', '!wa', '!wash', 'version\nx',
    ]) {
      expect(runs(entry), isTrue, reason: entry);
    }
    for (final entry in ['helpful', '+15550100', '', ' ', 'my help', '12345']) {
      expect(runs(entry), isFalse, reason: entry);
    }
  });

  test('a page opens only what belongs to it', () {
    final page = book['mautrix-instagram']!.web['instagram']!;
    for (final address in [
      'https://instagram.com',
      'https://www.instagram.com/accounts/login/?next=%2F#x',
    ]) {
      expect(page.allows(address), isTrue, reason: address);
    }
    for (final address in [
      'http://www.instagram.com/',
      'https://instagram.com.example.com/',
      'https://notinstagram.com/',
      'https://instagram.com@example.com/',
      'https://user:x@instagram.com/',
      'https://instagram.com:8443/',
      r'https://example.com\.instagram.com/',
      r'https://instagram.com\@example.com',
      'https://EXAMPLE.com/instagram.com',
      'https://xn--nstagram-j8a.com/',
      'https://ınstagram.com/',
      'https://instagram.com./',
      'https://.instagram.com/',
      'https:/instagram.com/',
      '//instagram.com/',
      ' https://instagram.com/',
      'https://instagram.com/ x',
      'https://instagram.com/\nx',
      'data:text/html,instagram.com',
      'https://instagram.com/${'x' * 2048}',
      '',
    ]) {
      expect(page.allows(address), isFalse, reason: address);
    }
    expect(page.isFinishedAt('https://www.instagram.com/'), isTrue);
    expect(page.isFinishedAt('https://www.instagram.com/challenge/'), isFalse);
    expect(page.isFinishedAt('https://example.com/'), isFalse);
  });

  test('a value of a page has its form', () {
    final values = {
      for (final value in book['mautrix-linkedin']!.web['linkedin']!.values)
        value.places.first.key: value,
    };
    final cookie = values['fi.mau.linkedin.login.cookie_header']!;
    expect(cookie.accepts('a=b; JSESSIONID="invented"; c=d'), isTrue);
    expect(cookie.accepts('XJSESSIONID=x'), isFalse);
    expect(cookie.accepts(''), isFalse);
    expect(values['X-LI-Track']!.places.single.source, WebSource.header);
    expect(
      cookie.places.single.url!.matches('https://www.linkedin.com/feed'),
      isTrue,
    );
  });
}
