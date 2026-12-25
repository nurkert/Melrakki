// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/src/secret_sweep.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'scene.dart';
import 'support.dart';

/// What happens when one sign-in, command or entry reaches into the next.
void main() {
  // A bridge that takes entries in its commands, also two at once.
  final keeper = ProfileBook.read(
    bundledProfiles(),
    added: {'keeper.json': _keeper},
  )['keeper']!;
  final discord = exampleBook['mautrix-discord-legacy']!;

  void other(String name, BotProfile profile, void Function(Scene s) body) =>
      test(name, () {
        fakeAsync((async) {
          final bot = InventedBot();
          final talk = BotTalk(
            profile: profile,
            room: bot,
            bot: InventedBot.bot,
            looksLikeOwnKey: (_) => false,
            now: () => bot.time,
          );
          body(Scene(async, bot, talk));
          unawaited(talk.close());
          async.flushMicrotasks();
        });
      });

  Future<Object> dm(Scene s) => s.talk
      .run('createDm', {'account': '1', 'person': '1111'})
      .then<Object>(
        (reply) => reply,
        onError: (Object error) => (error as BridgeFailure).reason,
      );

  group('a code in words of its own command', () {
    void startDiscord(Scene s) {
      s.start('qr');
      s.bot.forge("You're not logged in");
      s.pass();
    }

    const code = 'https://discord.com/ra/invented';

    other('is deleted after the end', discord, (s) {
      startDiscord(s);
      s.result(s.signIn.cancel(), const Duration(seconds: 5));
      s.bot.say(code, isImage: true);
      s.pass();
      expect(s.visible(code), isEmpty);
    });

    other('is deleted while the next one asks or prepares', discord, (s) {
      startDiscord(s);
      s.result(s.signIn.cancel(), const Duration(seconds: 5));
      s.start('bot');
      s.bot.say(code, isImage: true);
      s.pass();
      expect(s.visible(code), isEmpty);
      expect(s.step, isA<WaitStep>());
    });

    other('is deleted out of order', discord, (s) {
      startDiscord(s);
      s.result(s.signIn.cancel(), const Duration(seconds: 5));
      final id = s.bot.say(code, isImage: true);
      s.bot.forge('Hm');
      s.pass();
      expect(s.bot.messages[id]!.isDeleted, isTrue);
    });
  });

  scene('a code that came after the end is not shown when it is renewed', (s) {
    s.start('silent');
    s.result(s.signIn.cancel(), const Duration(seconds: 10));
    final id = s.bot.say('https://example.com/link#old1', isImage: true);
    s.pass();
    s
      ..start('silent')
      ..pass(const Duration(seconds: 5));
    s.bot.say('https://example.com/link#old2', isImage: true, replaces: id);
    s.pass();
    expect(s.step, isA<WaitStep>());
    expect(s.isGone('old2'), isTrue);
  });

  group('an entry in a text that is cut', () {
    final token = List.generate(3000, (i) => '${i * 7919 % 10007}x').join();

    scene('is not shown in part', (s) {
      s.start('phone');
      s.bot.isSilent = true;
      s.answer(token.substring(0, 3000));
      s.bot.forge('Failed to submit input: ${token.substring(0, 3000)} is bad');
      s.pass();
      final text = (s.step as SignInFailed).text!.value;
      expect(text, 'Failed to submit input: ••• is bad');
    });

    scene('is not shown with something invisible in it', (s) {
      s.start('phone');
      s.bot.isSilent = true;
      s.answer('hunter22secret');
      s.bot.forge('Failed to submit input: hunter\u200B22secret');
      s.pass();
      final text = (s.step as SignInFailed).text!.value;
      expect(text, 'Failed to submit input: •••');
    });

    scene('is not shown in a label', (s) {
      s.start('phone');
      s.bot.isSilent = true;
      s.answer('hunter22secret');
      s.bot.forge('Please enter your ${'x' * 187} hunter22secret');
      s.pass();
      expect(s.question, startsWith('xxx'));
      expect(s.question, isNot(contains('hunter')));
    });

    other('is not in the result of an action', keeper, (s) {
      s.bot.isSilent = true;
      Object? result;
      s.talk
          .run('version', {'token': 'abcdef'})
          .then((reply) => result = reply)
          .ignore();
      s.pass();
      s.bot.forge('Saved abcdef');
      s.pass();
      expect((result! as DoneReply).remark!.value, '•••');
    });
  });

  group('a command', () {
    scene('is not replaced by a look of the sign-in before', (s) {
      s.start('silent');
      s.bot.forge('Successfully logged in as Erika');
      s.async.elapse(Duration.zero);
      s.bot.isSilent = true;
      s.pass(const Duration(seconds: 40));
      s.signIn.cancel().ignore();
      s.pass(const Duration(seconds: 80));
      Object? result;
      dm(s).then((value) => result = value).ignore();
      s
        ..pass(const Duration(seconds: 56))
        ..bot.forge(
          'Created chat with `1111` / '
          '[S](https://matrix.to/#/@example_1111:matrix.test): '
          '[S](https://matrix.to/#/!r:matrix.test)',
        )
        ..pass();
      expect(result, isA<DoneReply>());
    });

    scene('stays when a sign-in that waits is cancelled', (s) {
      s.bot.isSilent = true;
      Object? result;
      dm(s).then((value) => result = value).ignore();
      s
        ..pass()
        ..start('phone');
      s.signIn.cancel().ignore();
      s.pass();
      expect(result, isNull);
    });

    scene('that ends a sign-in leaves although the next is cancelled', (s) {
      s.start('qr');
      s.signIn.cancel().ignore();
      s.async.flushMicrotasks();
      final next = s.talk.signIn(
        const SignInMethod(id: 'qr', kind: SignInKind.qr),
      );
      s.async.elapse(const Duration(milliseconds: 20));
      next.cancel().ignore();
      s.pass(const Duration(seconds: 10));
      expect(s.bot.isSignInOpen, isFalse);
    });
  });

  group('an answer that names an entry', () {
    for (final isLost in [false, true]) {
      final how = isLost ? 'was never' : 'was late';

      void enter(Scene s) {
        s.start('phone');
        s.bot
          ..isSilent = true
          ..confirmTime = const Duration(seconds: 40)
          ..losesConfirmation = isLost;
        s
          ..answer('+15550100')
          ..pass(const Duration(seconds: 45));
        s.bot
          ..isSilent = false
          ..confirmTime = null
          ..losesConfirmation = false;
      }

      String entry(Scene s) =>
          s.bot.messages.values.lastWhere((m) => m.body == '!ex +15550100').id;

      scene('counts if that $how confirmed', (s) {
        enter(s);
        s.bot.say('`ABCD-EFGH`', answers: entry(s));
        s.pass();
        expect(s.step, isA<ShowStep>());
      });

      scene('is deleted after the end if that $how confirmed', (s) {
        enter(s);
        s.result(s.signIn.cancel(), const Duration(minutes: 1));
        s.bot.say('`ABCD-EFGH`', answers: entry(s));
        s.pass();
        expect(s.visible('ABCD'), isEmpty);
      });
    }

    scene('is deleted after the end if it is a code', (s) {
      s
        ..start('phone')
        ..answer('+15550100');
      final entry = s.bot.messages.values
          .lastWhere((m) => m.body == '!ex +15550100')
          .id;
      s.result(s.signIn.cancel(), const Duration(seconds: 10));
      s.bot.say('`ABCD-EFGH`', answers: entry);
      s.pass();
      expect(s.visible('ABCD'), isEmpty);
    });

    scene('of another device stays, also long after a lost confirmation', (s) {
      s.start('phone');
      s.bot.losesConfirmation = true;
      s.answer('+15550100');
      s.bot.losesConfirmation = false;
      s
        ..pass(const Duration(minutes: 1))
        ..result(s.signIn.cancel(), const Duration(minutes: 20))
        ..start('silent')
        ..pass(const Duration(seconds: 5));
      s.bot.say('`ABCD-EFGH`', answers: r'$elsewhere');
      s.pass();
      expect(s.visible('ABCD'), hasLength(1));
    });

    scene('of another device changes nothing and stays', (s) {
      s
        ..start('silent')
        ..pass(const Duration(seconds: 5));
      s.bot.say('`ABCD-EFGH`', answers: r'$elsewhere');
      s.pass();
      expect(s.step, isA<WaitStep>());
      expect(s.visible('ABCD'), hasLength(1));
    });
  });

  for (final (text, reason) in [
    ('context canceled', FailReason.cancelled),
    ('Login process timed out', FailReason.expired),
  ]) {
    scene('the late end of the one before ends this one too: $text', (s) {
      s.start('qr');
      s.bot.forge('Login failed: $text');
      s.pass(const Duration(seconds: 5));
      expect(s.failure, reason);
      expect(s.bot.isSignInOpen, isFalse);
      s
        ..start('phone')
        ..pass(const Duration(seconds: 5));
      expect(s.question, 'Phone number');
    });
  }

  group('the guard', () {
    other('stays for one that nobody could end', keeper, (s) {
      s.start('silent');
      s.bot.isSilent = true;
      s.result(s.signIn.cancel(), const Duration(minutes: 3));
      // The next one asks before its command, and the user gives up there.
      s.signIn = s.talk.signIn(
        const SignInMethod(id: 'one', kind: SignInKind.token),
      );
      s.signIn.steps.listen(s.steps.add);
      s.bot.isSilent = false;
      s.async.elapse(const Duration(milliseconds: 250));
      s.bot.isSilent = true;
      s.pass(const Duration(seconds: 35));
      expect(s.question, 'one');
      s.signIn.cancel().ignore();
      s
        ..pass(const Duration(minutes: 6))
        ..bot.forge('`ABCD-EFGH`')
        ..pass();
      expect(s.visible('ABCD'), isEmpty);
    });

    scene('starts anew with every entry', (s) {
      s
        ..start('phone')
        ..answer('+15550100');
      final before = s.bot.guards.length;
      s.answer('12345');
      expect(s.bot.guards, hasLength(before + 1));
    });

    scene('is not made longer by a try that never reached the bot', (s) {
      s.start('silent');
      s.bot.isSilent = true;
      s.result(s.signIn.cancel(), Duration.zero);
      void passBoth(Duration time) {
        for (var i = 0; i < time.inSeconds; i++) {
          s.bot.time = s.bot.time.add(const Duration(seconds: 1));
          s.pass();
        }
      }

      passBoth(const Duration(minutes: 8));
      s.start('silent');
      passBoth(const Duration(minutes: 1));
      expect(s.failure, FailReason.noAnswer);
      expect(s.bot.guards, isNot(contains('release')));
      passBoth(const Duration(minutes: 6));
      expect(s.bot.guards.last, 'release');
    });
  });

  group('an entry in the command', () {
    other('goes out once, also if another sign-in was open', keeper, (s) {
      s
        ..start('one', takeOver: true)
        ..pass(const Duration(seconds: 5));
      s.bot.isSilent = true;
      s.answer('first-secret');
      s.bot
        ..isSilent = false
        ..forge('You already have an ongoing login.');
      s.pass(const Duration(seconds: 10));
      expect(s.count('login-token first-secret'), 1);
      expect(s.question, 'one');
      expect((s.step as AskStep).problem!.reason, FailReason.busy);
      s.answer('second-secret');
      expect(s.count('login-token second-secret'), 1);
    });

    other('needs a yes only for what is entered after that', keeper, (s) {
      s
        ..start('one', takeOver: true)
        ..pass(const Duration(seconds: 5));
      s.bot.isSilent = true;
      s.answer('first-secret');
      s.bot
        ..isSilent = false
        ..forge('You already have an ongoing login.');
      s.pass(const Duration(seconds: 10));
      s.bot.secretTrail = SecretTrail.readableChat;
      s.answer('second-secret', mayBeReadable: true);
      expect(s.count('login-token second-secret'), 1);
    });

    other('needs a yes for each part', keeper, (s) {
      s.start('two');
      expect(s.answer('first-secret'), isNull);
      s.bot.secretTrail = SecretTrail.readableChat;
      s.answer('second-secret', mayBeReadable: true);
      expect(s.failure, FailReason.chatNotSafe);
      expect(s.visible('first-secret'), isEmpty);
    });

    other('leaves with a yes for each part', keeper, (s) {
      s.bot.secretTrail = SecretTrail.readableChat;
      s
        ..start('two')
        ..answer('first-secret', mayBeReadable: true)
        ..answer('second-secret', mayBeReadable: true);
      expect(s.count('login-token first-secret second-secret'), 1);
    });

    other('is remembered although an action ended before', keeper, (s) {
      s.bot.isSilent = true;
      s.talk.run('version', {'token': 'abcdef'}).ignore();
      s.async.elapse(const Duration(milliseconds: 200));
      s.signIn = s.talk.signIn(
        const SignInMethod(id: 'two', kind: SignInKind.token),
      );
      s.signIn.steps.listen(s.steps.add);
      s.bot
        ..isSilent = false
        ..forge('Saved');
      s
        ..pass()
        ..answer('first-secret')
        ..pass(const Duration(minutes: 6));
      s.bot.isSilent = true;
      s.answer('second-secret');
      s.bot.forge('Failed to log in: first-secret is bad');
      s.pass();
      final text = (s.step as SignInFailed).text!.value;
      expect(text, isNot(contains('first-secret')));
      expect(s.isGone('first-secret is bad'), isTrue);
    });
  });

  scene('a sign-in that never left ends none of another device', (s) {
    s.bot.forgeCommand('login approve');
    s.pass();
    s.signIn = s.talk.signIn(const SignInMethod(id: 'qr', kind: SignInKind.qr));
    while (s.count('list-logins') == 0) {
      s.async.elapse(const Duration(milliseconds: 5));
    }
    s.bot.sendTime = const Duration(seconds: 3);
    s.pass();
    expect(
      s.result(s.signIn.cancel(), const Duration(seconds: 10)),
      CancelResult.cancelled,
    );
    expect(s.count('login qr'), 0);
    expect(s.count('cancel'), 0);
    expect(s.bot.isSignInOpen, isTrue);
    // And the next one does not take it for one of this app.
    s.bot.sendTime = const Duration(milliseconds: 80);
    s
      ..start('phone')
      ..pass(const Duration(seconds: 5));
    expect(s.failure, FailReason.busy);
    expect(s.count('cancel'), 0);
  });

  scene('a sign-in is ended at the bot if it left just before', (s) {
    s.bot.confirmTime = const Duration(seconds: 3);
    s.signIn = s.talk.signIn(const SignInMethod(id: 'qr', kind: SignInKind.qr));
    while (s.count('login qr') == 0) {
      s.async.elapse(const Duration(milliseconds: 5));
    }
    s.result(s.signIn.cancel(), const Duration(seconds: 20));
    expect(s.count('cancel'), 1);
    expect(s.bot.isSignInOpen, isFalse);
  });

  scene('a success gives the account its time, whenever it comes', (s) {
    s.start('silent');
    s.bot.forge('Hmm, who knows');
    s.pass(const Duration(seconds: 22));
    s.bot.forge('Please enter your Password');
    s.pass();
    s.bot.isSilent = true;
    s.answer('right horse');
    s.bot
      ..isSilent = false
      ..forge('Successfully logged in as Erika');
    s.pass(const Duration(seconds: 2));
    s.bot.accounts['1'] = 'UNKNOWN_ERROR';
    Timer(const Duration(seconds: 32), () => s.bot.accounts['1'] = 'CONNECTED');
    s.pass(const Duration(minutes: 3));
    expect(s.step, isA<SignInDone>());
  });

  group('looking for entries', () {
    String clean(String entry, String text) =>
        (SecretSweep(InventedBot())..remember(Secret(entry))).clean(text);

    test('finds every form', () {
      const entry = r'a"b\c+d <ä>';
      for (final form in [
        entry,
        entry.toUpperCase(),
        r'a\"b\\c+d <ä>',
        r'a\"b\\c+d \u003cä\u003e',
        'a%22b%5Cc%2Bd%20%3C%C3%A4%3E',
        'a%22b%5Cc%2Bd+%3C%C3%A4%3E',
        r'a&quot;b\c+d &lt;&#228;&gt;',
        r'a&#34;b\c+d &#x3C;ä&#x3E;',
      ]) {
        expect(clean(entry, 'Bad: $form!'), 'Bad: •••!', reason: form);
      }
      expect(clean('a+b c', 'Bad: a+b%20c!'), 'Bad: •••!');
      expect(clean('+15550100', 'to +1 (555) 01-00 now'), 'to +••• now');
    });

    test('covers entries that overlap', () {
      final sweep = SecretSweep(InventedBot())
        ..remember(const Secret('abcdef'))
        ..remember(const Secret('defghi'));
      expect(sweep.clean('xabcdefghiy'), 'x•••y');
    });

    test('ends soon, whatever is entered', () {
      for (final (entry, text) in [
        ('${r'\' * 8191}a', '${r'\' * 16000}b'),
        ('${'1' * 8191}2', '1' * 16384),
        ('${'<' * 8191}b', '<' * 16384),
        ('${'ä' * 8191}b', 'ä' * 16384),
        ('${'%41' * 2700}b', '%41' * 5400),
      ]) {
        final time = Stopwatch()..start();
        expect(clean(entry, text), text);
        expect(time.elapsed, lessThan(const Duration(seconds: 5)));
      }
    });
  });
}

const _keeper = '''
{ "schema": 1, "id": "keeper", "extends": "mautrix-bridgev2",
  "service": { "id": "keeper", "name": "Keeper" },
  "identify": { "bots": ["keeperbot"], "programs": ["keeper"],
    "ghosts": "keeper_.+" },
  "prefix": { "default": "!ex" },
  "actions": { "version": { "send": "token {token}",
    "params": { "token": { "kind": "secret" } },
    "replies": [{ "when": "Saved(?: (?P<remark>.+))?", "then": "done" }] } },
  "logins": [
    { "flow": "two", "kind": "token", "action": {
      "send": "login-token {one} {two}",
      "params": { "one": { "kind": "secret" }, "two": { "kind": "secret" } } } },
    { "flow": "one", "kind": "token", "action": {
      "send": "login-token {one}",
      "params": { "one": { "kind": "secret" } } } }
  ] }''';
