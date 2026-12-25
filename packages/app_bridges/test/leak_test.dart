// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'scene.dart';
import 'support.dart';

const _phone = '+15550100';

/// What stays in the chat, what is shown, and what may be sent at all.
void main() {
  group('an entry', () {
    scene('is marked before it leaves, a command is not', (s) {
      s
        ..start('phone')
        ..answer(_phone);
      final marked = {
        for (final message in s.bot.messages.values)
          if (message.isMine) message.body: message.mustVanish,
      };
      expect(marked['!ex $_phone'], isTrue);
      expect(marked['!ex login phone'], isFalse);
    });

    scene('is deleted once the bot has answered', (s) {
      s.start('phone');
      s.bot.isSilent = true;
      s.answer(_phone);
      expect(s.isGone(_phone), isFalse);
      s.bot.isSilent = false;
      s.bot.forge('Please enter your Code');
      s.pass();
      expect(s.question, 'Code');
      expect(s.isGone(_phone), isTrue);
    });

    scene('that is on its way is deleted when the user cancels', (s) {
      s.start('phone');
      s.bot.confirmTime = const Duration(seconds: 5);
      s.answer(_phone);
      s.signIn.cancel().ignore();
      s.pass(const Duration(seconds: 6));
      expect(s.isGone(_phone), isTrue);
    });

    scene('that is on its way is deleted when the talk is closed', (s) {
      s.start('phone');
      s.bot.confirmTime = const Duration(seconds: 5);
      s.answer(_phone);
      unawaited(s.talk.close());
      s.pass(const Duration(seconds: 6));
      expect(s.isGone(_phone), isTrue);
    });

    scene('that is confirmed long after the bot has answered', (s) {
      s.start('phone');
      s.bot.confirmTime = const Duration(seconds: 50);
      s
        ..answer(_phone)
        ..pass(const Duration(seconds: 35));
      expect(s.question, 'Code');
      s.pass(const Duration(seconds: 20));
      expect(s.isGone(_phone), isTrue);
    });

    scene('with something invisible in it is refused', (s) {
      s.start('phone');
      expect(s.answer('+1555\u200B0100'), EntryProblem.notALine);
      expect(s.answer('+1555\u202E0100'), EntryProblem.notALine);
    });

    scene('does not leave once the talk is closed', (s) {
      s.start('phone');
      s.bot.sendTime = const Duration(seconds: 5);
      s.answer(_phone);
      unawaited(s.talk.close());
      s.pass(const Duration(seconds: 10));
      expect(s.bot.sent, isNot(contains(_phone)));
    });

    scene('is the skip word, also with a blank behind it', (s) {
      s
        ..start('select')
        ..answer('sms');
      expect(s.answer('skip '), EntryProblem.isCommand);
    });
  });

  group('a chat that others can read', () {
    scene('gets no entry without a yes for this very one', (s) {
      s.bot.secretTrail = SecretTrail.readableChat;
      s.start('phone');
      final step = s.step.id;
      expect(s.answer(_phone), EntryProblem.needsConsent);
      expect(s.step.id, step);
      expect(s.visible(_phone), isEmpty);
      expect(s.answer(_phone, mayBeReadable: true), isNull);
      expect(s.question, 'Code');
      // The yes is not remembered.
      expect(s.answer('12345'), EntryProblem.needsConsent);
    });

    scene('and one that becomes so in the last moment neither', (s) {
      s.start('phone');
      s.bot.sendTime = const Duration(milliseconds: 500);
      Timer(
        const Duration(milliseconds: 200),
        () => s.bot.secretTrail = SecretTrail.readableChat,
      );
      expect(s.answer(_phone), FailReason.chatNotSafe);
      expect(s.failure, FailReason.chatNotSafe);
      expect(s.visible(_phone), isEmpty);
    });
  });

  group('what the bot says', () {
    /// An entry with everything in it that is written in another way.
    const entry = r'Aa"b\c+d <e>';
    for (final (form, text) in [
      ('as it is', 'Bad: $entry!'),
      ('in capitals', 'Bad: ${entry.toUpperCase()}'),
      ('in JSON', r'Bad: {"password":"Aa\"b\\c+d <e>"}'),
      ('in the JSON of Go', r'Bad: "Aa\"b\\c+d \u003ce\u003e"'),
      ('in an address', 'Bad: https://example.com/?a=Aa%22b%5Cc%2Bd%20%3Ce%3E'),
      ('in a form', 'Bad: a=Aa%22b%5cc%2bd+%3ce%3e'),
      ('in HTML', r'Bad: Aa&quot;b\c+d &lt;e&gt;'),
      ('in HTML with numbers', r'Bad: Aa&#34;b\c+d &lt;e&gt;'),
    ]) {
      scene('repeats an entry $form', (s) {
        s.start('phone');
        s.bot.isSilent = true;
        s.answer(entry);
        s.bot.isSilent = false;
        s.bot.forge(text);
        s.pass();
        expect(s.isGone(text), isTrue);
        final shown = (s.step as WaitStep).instructions!.value;
        expect(shown, startsWith('Bad: '));
        expect(shown, contains('•••'));
        expect(shown.toLowerCase(), isNot(contains('+d')));
        expect(shown.toLowerCase(), isNot(contains('%2bd')));
      });
    }

    for (final text in [
      '+1 555-0100',
      '1 (555) 0100',
      '15550100',
      '1.555.0100',
    ]) {
      scene('repeats a number as $text', (s) {
        s
          ..start('phone')
          ..answer(_phone);
        s.bot.forge('Failed to submit input: $text is banned');
        s.pass();
        expect(s.isGone('is banned'), isTrue);
        final failed = s.step as SignInFailed;
        expect(failed.text!.value, isNot(contains('0100')));
      });
    }

    scene('and nobody can read, after an entry', (s) {
      s
        ..start('phone')
        ..answer(_phone);
      final long = 'x' * 17000;
      s.bot.forge(long);
      s.pass();
      expect(s.isGone('xxx'), isTrue);
    });

    scene('and nobody can read, without an entry, stays', (s) {
      s.bot.forge('x' * 17000);
      s.pass();
      expect(s.isGone('xxx'), isFalse);
    });

    scene('is forgotten a while after the sign-in', (s) {
      s
        ..start('phone')
        ..answer(_phone);
      s.result(s.signIn.cancel());
      s.pass(const Duration(minutes: 6));
      s.bot.forge('Call $_phone');
      s.pass();
      expect(s.isGone('Call'), isFalse);
    });

    scene('repeats an entry shortly after the end', (s) {
      s
        ..start('phone')
        ..answer(_phone);
      s.result(s.signIn.cancel(), const Duration(minutes: 1));
      s.bot.forge('Call $_phone');
      s.pass();
      final message = s.bot.messages.values.last;
      expect((message.isDeleted, message.mustVanish), (true, true));
    });
  });

  group('shown without the entry:', () {
    void after(String text, void Function(Scene s) body) => scene(text, (s) {
      s.start('phone');
      s.bot.isSilent = true;
      s.answer('hunter22 secret');
      s.bot.isSilent = false;
      s.bot.forge(text);
      s.pass();
      body(s);
    });

    after('Please enter your Code sent to hunter22 secret', (s) {
      expect(s.question, 'Code sent to •••');
    });
    after('Please enter your Code\nSent to hunter22 secret', (s) {
      final field = (s.step as AskStep).fields.single;
      expect(field.hint!.value, 'Sent to •••');
    });
    after(
      'Please enter your Way\nOptions: `a` (To hunter22 secret), `b` (Else)',
      (s) {
        final options = (s.step as AskStep).fields.single.options;
        expect(options.first.label.value, 'To •••');
        expect(options.first.value, 'a');
      },
    );
    after('You have two-factor authentication, hunter22 secret', (s) {
      expect((s.step as WaitStep).instructions!.value, endsWith('•••'));
    });
    after('Nobody knows hunter22 secret', (s) {
      s.pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.notUnderstood);
      expect((s.step as SignInFailed).text!.value, 'Nobody knows •••');
    });
    after('Failed to do this: hunter22 secret', (s) {
      expect((s.step as SignInFailed).text!.value, endsWith('•••'));
    });
    after('Invalid value: hunter22 secret', (s) {
      s.pass(const Duration(seconds: 3));
      expect((s.step as AskStep).problem!.text!.value, endsWith('•••'));
    });
  });

  group('codes', () {
    scene('of a cancelled sign-in go, and are marked before', (s) {
      s.start('silent');
      s.result(s.signIn.cancel(), const Duration(minutes: 9));
      s.bot.forge('`ABCD-EFGH`');
      s.pass();
      final code = s.bot.messages.values.last;
      expect((code.isDeleted, code.mustVanish), (true, true));
    });

    scene('are marked as soon as they are there', (s) {
      s.start('qr');
      final code = s.bot.messages.values.last;
      expect((code.isDeleted, code.mustVanish), (false, true));
    });

    scene('of another device stay while this one only prepares', (s) {
      s.bot.isSilent = true;
      s.start('phone');
      s.bot.forge('`ABCD-EFGH`');
      s.pass();
      expect(s.visible('ABCD'), hasLength(1));
    });

    scene('that are renewed after a cancel never show in the next one', (s) {
      s.start('qr');
      final old = s.bot.messages.values.last;
      expect(old.body, contains('/link#'));
      s.result(s.signIn.cancel(), const Duration(seconds: 5));
      s.start('silent');
      s.pass(const Duration(seconds: 3));
      s.bot.say(
        'https://example.com/link#stale',
        isImage: true,
        replaces: old.id,
      );
      s.pass();
      expect(s.step, isA<WaitStep>());
      expect(s.visible('stale'), isEmpty);
    });

    scene('that the bot has deleted are not shown again', (s) {
      s.start('qr');
      final code = s.bot.messages.values.last;
      s.bot.redact(code.id);
      s.pass();
      expect(s.step, isA<WaitStep>());
      s.bot.say(
        'https://example.com/link#stale',
        isImage: true,
        replaces: code.id,
      );
      s.pass();
      expect(s.step, isA<WaitStep>());
      expect(s.visible('stale'), isEmpty);
    });
  });

  group('for a restart', () {
    scene('the chat is guarded from the command until all is over', (s) {
      s.result(s.talk.accounts());
      expect(s.bot.guards, isEmpty);
      final before = s.bot.messages.length;
      s.start('phone');
      expect(s.bot.guards, ['guard']);
      expect(s.bot.guardedFrom, lessThanOrEqualTo(before + 2));
      s.result(s.signIn.cancel(), const Duration(minutes: 4));
      expect(s.bot.guards, ['guard']);
      s.pass(const Duration(minutes: 2));
      expect(s.bot.guards, ['guard', 'release']);
    });

    scene('the guard stays if the app ends in between', (s) {
      s
        ..start('phone')
        ..answer(_phone);
      unawaited(s.talk.close());
      s.pass(const Duration(minutes: 30));
      expect(s.bot.guards, everyElement('guard'));
    });
  });

  scene('what the chat may not delete is reported', (s) {
    final seen = <Leftovers>[];
    s.talk.leftovers.listen(seen.add);
    s.bot.canDelete = false;
    s
      ..start('phone')
      ..answer(_phone);
    expect(seen.last.refused, 1);
    expect(seen.last.isEmpty, isFalse);
    expect(const Leftovers().isEmpty, isTrue);
  });

  group('an action with a secret', () {
    const profile = '''
{
  "schema": 1, "id": "keeper", "extends": "mautrix-bridgev2",
  "service": { "id": "keeper", "name": "Keeper" },
  "identify": { "bots": ["keeperbot"], "programs": ["keeper"], "ghosts": "keeper_.+" },
  "prefix": { "default": "!ex" },
  "actions": {
    "version": {
      "send": "token {token}",
      "params": { "token": { "kind": "secret" } },
      "replies": [{ "when": "Saved", "then": "done" }]
    }
  }
}''';
    final book = ProfileBook.read(
      bundledProfiles(),
      added: {'keeper.json': profile},
    );

    void keeper(String name, void Function(Scene s) body) => test(name, () {
      fakeAsync((async) {
        final bot = InventedBot()..isSilent = true;
        final talk = BotTalk(
          profile: book['keeper']!,
          room: bot,
          bot: InventedBot.bot,
          looksLikeOwnKey: (entry) => entry.startsWith('EsTx'),
        );
        body(Scene(async, bot, talk));
        unawaited(talk.close());
        async.flushMicrotasks();
      });
    });

    Object? run(Scene s, String token) => s.result(
      s.talk.run('version', {'token': token}),
      const Duration(seconds: 1),
    );

    keeper('marks and deletes it after the answer', (s) {
      s.bot.isSilent = true;
      Object? reply;
      s.talk
          .run('version', {'token': 'abcdef'})
          .then((r) => reply = r)
          .ignore();
      s.pass();
      final message = s.bot.messages.values.first;
      expect((message.isDeleted, message.mustVanish), (false, true));
      s.bot.forge('Saved');
      s.pass();
      expect(reply, isA<DoneReply>());
      expect(message.isDeleted, isTrue);
      s.bot.forge('The token abcdef is old');
      s.pass();
      expect(s.visible('abcdef'), isEmpty);
      s.pass(const Duration(minutes: 6));
      s.bot.forge('abcdef is a word');
      s.pass();
      expect(s.visible('abcdef'), hasLength(1));
      expect(s.bot.guards, ['guard', 'release']);
    });

    keeper('marks it before the server has named it', (s) {
      s.bot.confirmTime = const Duration(seconds: 5);
      run(s, 'abcdef');
      expect(s.bot.messages.values.first.mustVanish, isTrue);
    });

    keeper('deletes it without an answer too', (s) {
      run(s, 'abcdef');
      s.pass(const Duration(seconds: 40));
      expect(s.visible('abcdef'), isEmpty);
    });

    keeper('refuses a key of the app', (s) {
      final error = run(s, 'EsTxKey');
      expect((error! as EntryException).problem, EntryProblem.isOwnKey);
      expect(s.bot.messages, isEmpty);
    });

    keeper('refuses a chat that others can read', (s) {
      s.bot.secretTrail = SecretTrail.readableChat;
      expect(run(s, 'abcdef'), FailReason.chatNotSafe);
      expect(s.bot.messages, isEmpty);
      expect(s.bot.guards, isEmpty);
    });

    keeper('shows no failure that repeats it', (s) {
      BridgeFailure? failure;
      s.talk
          .run('version', {'token': 'abcdef'})
          .then<void>(
            (_) {},
            onError: (Object e) => failure = e as BridgeFailure,
          )
          .ignore();
      s.pass();
      s.bot.forge('Failed to save: abcdef');
      s.pass();
      expect(failure!.text!.value, 'Failed to save: •••');
    });
  });

  group('a token that goes into the command', () {
    void legacy(String name, void Function(Scene s) body) => test(name, () {
      fakeAsync((async) {
        // It speaks another language, so it only says what stands below.
        final bot = InventedBot()..isSilent = true;
        final talk = BotTalk(
          profile: testBook()['mautrix-discord-legacy']!,
          room: bot,
          bot: InventedBot.bot,
          looksLikeOwnKey: (_) => false,
          prefix: InventedBot.prefix,
        );
        final s = Scene(async, bot, talk)..start('bot');
        bot.forge("You're not logged in");
        s.pass();
        body(s);
        unawaited(talk.close());
        async.flushMicrotasks();
      });
    });

    legacy('is marked before the server has named it', (s) {
      s.bot.confirmTime = const Duration(seconds: 5);
      s.answer('aa.bb.cc');
      final message = s.bot.messages.values.lastWhere((m) => m.isMine);
      expect(message.body, contains('aa.bb.cc'));
      expect(message.mustVanish, isTrue);
    });

    legacy('is deleted once the bot has answered', (s) {
      s.answer('aa.bb.cc');
      expect(s.isGone('aa.bb.cc'), isFalse);
      s.bot.forge('Connecting to Discord as user ID 123');
      s.pass();
      expect(s.step, isA<WaitStep>());
      expect(s.isGone('aa.bb.cc'), isTrue);
    });

    legacy('needs a yes in a chat that others can read', (s) {
      s.bot.secretTrail = SecretTrail.readableChat;
      expect(s.answer('aa.bb.cc'), EntryProblem.needsConsent);
      s.answer('aa.bb.cc', mayBeReadable: true);
      expect(s.visible('aa.bb.cc'), hasLength(1));
    });

    legacy('stays here if the chat becomes readable just then', (s) {
      s.bot.sendTime = const Duration(milliseconds: 500);
      Timer(
        const Duration(milliseconds: 200),
        () => s.bot.secretTrail = SecretTrail.readableChat,
      );
      s.answer('aa.bb.cc');
      expect(s.failure, FailReason.chatNotSafe);
      expect(s.visible('aa.bb.cc'), isEmpty);
    });
  });

  test('nothing says what it holds', () {
    expect('${const SendingUnknown()}', 'SendingUnknown');
  });
}
