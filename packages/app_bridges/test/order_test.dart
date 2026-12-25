// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'scene.dart';

String _created(String id, String room) =>
    'Created chat with `$id` / [Somebody]'
    '(https://matrix.to/#/@example_$id:matrix.test): '
    '[Somebody](https://matrix.to/#/!$room:matrix.test)';

/// Messages, confirmations and limits that come in an unlucky order.
void main() {
  group('a server that confirms slowly', () {
    Object? dm(Scene s, String person, Duration time) => s.result(
      s.talk.run('createDm', {'account': '1', 'person': person}),
      time,
    );

    for (final isLost in [false, true]) {
      final how = isLost ? 'or never' : 'at last';
      scene('$how: no answer for one person counts for the next', (s) {
        s.bot
          ..isSilent = true
          ..confirmTime = const Duration(seconds: 40)
          ..losesConfirmation = isLost;
        // It may have been sent, so it is not "nothing was sent".
        expect(dm(s, '1111', const Duration(seconds: 95)), FailReason.noAnswer);
        s.bot
          ..confirmTime = null
          ..losesConfirmation = false;
        DoneReply? second;
        s.talk
            .run('createDm', {'account': '1', 'person': '2222'})
            .then((reply) => second = reply as DoneReply)
            .ignore();
        s.pass();
        expect(s.bot.sent, hasLength(1));
        s.bot.forge(_created('1111', 'erika'));
        s.pass();
        expect(second, isNull);
        expect(s.bot.sent, hasLength(2));
        s.bot.forge(_created('2222', 'anna'));
        s.pass();
        expect(second!.room, '!anna:matrix.test');
      });

      scene('$how: an entry goes out once', (s) {
        s.start('phone');
        s.bot
          ..isSilent = true
          ..confirmTime = const Duration(seconds: 40)
          ..losesConfirmation = isLost;
        final step = s.step.id;
        expect(s.answer('+15550100'), isNull);
        s.pass(const Duration(seconds: 45));
        expect(s.step, isA<WaitStep>());
        expect(s.answer('+15550100', step: step), EntryProblem.questionClosed);
        expect(s.count('+15550100'), 1);
        // The bot says nothing more, so it ends there too.
        s.bot
          ..isSilent = false
          ..confirmTime = null
          ..losesConfirmation = false;
        s.pass(const Duration(minutes: 2, seconds: 10));
        expect(s.failure, FailReason.noAnswer);
        expect(s.bot.sent.last, 'cancel');
        expect(s.visible('+15550100'), isEmpty);
      });

      scene('$how: the sign-in goes on when the bot does', (s) {
        s.start('phone');
        s.bot
          ..confirmTime = const Duration(seconds: 40)
          ..losesConfirmation = isLost;
        s
          ..answer('+15550100')
          ..pass(const Duration(seconds: 32));
        expect(s.question, 'Code');
        s.pass(const Duration(minutes: 1));
        expect(s.question, 'Code');
        expect(s.visible('+15550100'), isEmpty);
      });

      scene('$how: a command is answered all the same', (s) {
        s.bot
          ..confirmTime = const Duration(seconds: 40)
          ..losesConfirmation = isLost;
        final list = s.result(s.talk.accounts(), const Duration(seconds: 32));
        expect(list, isA<AccountList>());
      });

      scene('$how: a sign-in that may have begun is ended', (s) {
        s.signIn = s.talk.signIn(
          const SignInMethod(id: 'silent', kind: SignInKind.other),
        );
        s.signIn.steps.listen(s.steps.add);
        while (s.bot.sent.isEmpty) {
          s.pass(const Duration(milliseconds: 5));
        }
        s.bot
          ..confirmTime = const Duration(seconds: 40)
          ..losesConfirmation = isLost;
        s.pass(const Duration(seconds: 1));
        expect(s.bot.sent.last, 'login silent');
        s.bot
          ..confirmTime = null
          ..losesConfirmation = false;
        s.pass(const Duration(minutes: 2));
        expect(s.failure, FailReason.noAnswer);
        expect(s.bot.sent, contains('cancel'));
      });
    }

    scene('an entry of before the limit does not follow the new one', (s) {
      s.start('phone');
      s.bot
        ..isSilent = true
        ..sendTime = const Duration(seconds: 40);
      expect(s.answer('+15550100'), isNull);
      s.pass(const Duration(seconds: 30));
      expect(s.question, 'Phone number');
      s.bot.sendTime = const Duration(milliseconds: 80);
      s
        ..answer('+15550101')
        ..pass(const Duration(seconds: 15));
      expect(s.count('+15550101'), 1);
      expect(s.count('+15550100'), 0);
    });

    scene('nothing leaves after the limit', (s) {
      s.bot.sendTime = const Duration(seconds: 40);
      expect(
        dm(s, '1111', const Duration(seconds: 31)),
        FailReason.unreachable,
      );
      s.pass(const Duration(minutes: 1));
      expect(s.bot.sent, isEmpty);
    });

    scene('a command that was given up does not leave', (s) {
      s.start('silent');
      s.bot.sendTime = const Duration(seconds: 5);
      // It makes the sign-in look at the list.
      s.bot.forge('Successfully logged in as Mallory');
      s.pass();
      s.signIn.cancel().ignore();
      s.pass(const Duration(seconds: 6));
      expect(s.count('list-logins'), 1);
    });
  });

  group('an answer that is still awaited', () {
    void after(String name, String text) => scene(name, (s) {
      s.bot.isSilent = true;
      Future<Object?> dm(String person) =>
          s.talk.run('createDm', {'account': '1', 'person': person});
      expect(
        s.result(dm('1111'), const Duration(seconds: 65)),
        FailReason.noAnswer,
      );
      dm('2222').ignore();
      s.bot.forge(text);
      s.pass();
      expect(s.bot.sent, hasLength(1));
    });

    after('is not a general success', 'Successfully logged in as Erika');
    after('is not one for somebody else', _created('3333', 'anna'));
  });

  group('the answer to an action', () {
    Object? ask(Scene s, String person, String answer) {
      s.bot.isSilent = true;
      Object? result;
      s.talk
          .run('createDm', {'account': '1', 'person': person})
          .then((reply) => result = reply)
          .ignore();
      s.pass();
      s.bot.forge(answer);
      s.pass();
      return result;
    }

    scene('names another ID, so it is none', (s) {
      expect(ask(s, '2222', _created('1111', 'erika')), isNull);
    });

    scene('names the ID', (s) {
      expect(ask(s, '1111', _created('1111', 'erika')), isA<DoneReply>());
    });

    scene('names an ID of another form, as some services do', (s) {
      // For a number, the bridge can name its own ID.
      expect(ask(s, '+15550100', _created('1111', 'a')), isA<DoneReply>());
    });

    scene('names an ID with a word in front', (s) {
      expect(ask(s, '15550100', _created('lid-77', 'a')), isA<DoneReply>());
    });

    scene('is never the new version of an old message', (s) {
      s.bot.isSilent = true;
      Object? result;
      s.talk
          .run('logout', {'account': '1'})
          .then((reply) => result = reply)
          .ignore();
      s.pass();
      s.bot.isSilent = false;
      s.bot.say('Logged out', replaces: r'$old');
      s.pass();
      expect(result, isNull);
    });

    scene('names another message, so it is none', (s) {
      s.bot.isSilent = true;
      Object? list;
      s.talk.accounts().then((now) => list = now).ignore();
      s.pass();
      s.bot.isSilent = false;
      s.bot.say("You're not logged in", answers: r'$other');
      s.pass();
      expect(list, isNull);
      s.bot.say("You're not logged in", answers: r'$1');
      s.pass();
      expect(list, isNotNull);
    });

    scene('a failure of the one before does not end the next', (s) {
      s.bot.isSilent = true;
      const limit = Duration(seconds: 65);
      s.result(
        s.talk.run('createDm', {'account': '1', 'person': '1111'}),
        limit,
      );
      Object? list;
      s.talk
          .accounts()
          .then<void>((now) => list = now, onError: (Object e) => list = e)
          .ignore();
      s.pass();
      s.bot.forge('Failed to resolve identifier: no such person');
      s.pass();
      expect(list, isNull);
      s.bot.forge("You're not logged in");
      s.pass();
      expect(list, isA<AccountList>());
    });

    scene('signing out needs a list without a gap', (s) {
      s.bot.accounts['a b'] = 'CONNECTED';
      expect(
        s.result(s.talk.signOut(const LoginId('1'))),
        FailReason.notSignedIn,
      );
    });
  });

  group('an account that is there but not connected', () {
    for (final state in ['CONNECTING', 'BACKFILLING']) {
      scene('is waited for: $state', (s) {
        s.start('silent');
        s.bot
          ..restart()
          ..accounts['1'] = state
          ..forge('Successfully logged in as Erika');
        s.pass(const Duration(minutes: 9));
        expect(s.step, isA<WaitStep>());
        s.bot.accounts['1'] = 'CONNECTED';
        s.pass(const Duration(seconds: 40));
        expect((s.step as SignInDone).login.id.value, '1');
      });
    }

    scene('has an end too', (s) {
      s.start('silent');
      s.bot
        ..restart()
        ..accounts['1'] = 'CONNECTING'
        ..forge('Successfully logged in as Erika');
      s.pass(const Duration(minutes: 31));
      expect(s.failure, FailReason.noAnswer);
    });

    scene('and then vanishes', (s) {
      s.start('silent');
      s.bot
        ..restart()
        ..accounts['1'] = 'CONNECTING'
        ..forge('Successfully logged in as Erika');
      s.pass(const Duration(minutes: 1));
      s.bot.accounts.clear();
      s.pass(const Duration(minutes: 1));
      expect(s.failure, FailReason.notUnderstood);
    });
  });

  group('an old message', () {
    scene('of a success does not say "already signed in"', (s) {
      s.start('silent');
      s.bot.forge('Successfully logged in as Old');
      s.pass(const Duration(minutes: 1));
      expect(s.failure, FailReason.notUnderstood);
      expect(s.bot.sent, contains('cancel'));
    });

    scene('of a success while it asks changes nothing', (s) {
      s.start('phone');
      final step = s.step.id;
      s.bot.accounts['1'] = 'CONNECTED';
      s.bot.forge('Successfully logged in as Old');
      s.pass(const Duration(minutes: 1));
      expect(s.step.id, step);
      expect(s.count('list-logins'), 1);
    });

    for (final end in [
      'Login failed: context canceled',
      'Login failed: Login process timed out',
      'Login failed: something else',
    ]) {
      scene('of an end while it asks leaves nothing open: $end', (s) {
        s.start('phone');
        s.bot.forge(end);
        s.pass(const Duration(seconds: 5));
        expect(s.step, isA<SignInFailed>());
        expect(s.bot.isSignInOpen, isFalse);
        s.start('phone');
        expect(s.question, 'Phone number');
      });
    }

    scene('that becomes readable late does not change the prefix', (s) {
      s.bot.deliverLate(
        'This is your management room: prefixing commands with `!old` is not '
        'required.',
      );
      s.pass();
      expect(s.talk.prefix, '!ex');
    });

    scene('with a new text asks nothing', (s) {
      s.start('silent');
      final step = s.step.id;
      s.bot.say('Please enter your Password', replaces: r'$old');
      s.pass();
      expect(s.step.id, step);
    });

    scene('of a question is no new question', (s) {
      s.start('phone');
      s.bot.isSilent = true;
      s.answer('+15550100');
      s.bot.forge(
        'Please enter your Phone number\nInclude the country code with +',
      );
      s.pass();
      expect(s.step, isA<WaitStep>());
    });

    scene('comes again much later, and is still known', (s) {
      s.start('silent');
      s.bot.forge('Please hold the line');
      s.pass();
      final first = s.bot.messages.values.last.id;
      final step = s.step.id;
      s.bot.deliverAgain(first);
      s.pass();
      expect(s.step.id, step);
    });
  });

  group('the prefix', () {
    const greeting =
        'This is your management room: prefixing commands with `!new` is not '
        'required.';
    scene('changes when the bot says so', (s) {
      s.bot.forge(greeting);
      s.pass();
      expect(s.talk.prefix, '!new');
    });

    scene('never changes during a sign-in', (s) {
      s.start('silent');
      s.bot.forge(greeting);
      s.pass();
      expect(s.talk.prefix, '!ex');
    });
  });

  group('a limit', () {
    scene('that meets a new question lets it stand', (s) {
      s.start('approve');
      s.bot.restart();
      s.pass(const Duration(minutes: 4, seconds: 58));
      s.bot.sendTime = const Duration(seconds: 2);
      s.pass(const Duration(seconds: 2));
      s.bot.forge('Please enter your Password');
      s.pass(const Duration(seconds: 5));
      expect(s.question, 'Password');
    });

    scene('for the whole ends even a bot that never stops', (s) {
      s.start('silent');
      for (var i = 0; i < 31 * 60; i++) {
        s.bot.forge('Scan it, number $i');
        s.pass();
      }
      expect(s.step, isA<SignInFailed>());
    });

    scene('counts for the first step as announced', (s) {
      s.bot.isSilent = true;
      s.talk.accounts().ignore();
      s.pass(const Duration(seconds: 31));
      s.start('phone');
      final end = s.step.expiresAt!.difference(s.bot.time);
      s.pass(end + const Duration(seconds: 1));
      expect(s.failure, FailReason.noAnswer);
    });
  });

  group('cancelling', () {
    scene('answers at once if nothing was sent for it', (s) {
      s.bot.isSilent = true;
      s.talk.accounts().ignore();
      s.pass(const Duration(seconds: 31));
      s.talk.accounts().ignore();
      s.start('phone');
      expect(
        s.result(s.signIn.cancel(), const Duration(seconds: 1)),
        CancelResult.cancelled,
      );
    });

    scene('waits for what still follows before the next one starts', (s) {
      s.start('qr');
      s.signIn.cancel().ignore();
      s.start('silent');
      expect(s.count('cancel'), 1);
      expect(s.count('login silent'), 0);
      s.pass(const Duration(seconds: 3));
      expect(s.count('login silent'), 1);
    });

    scene('a day later ends no sign-in of another device', (s) {
      s.start('silent');
      expect(s.result(s.signIn.cancel()), CancelResult.mayRunOutLater);
      s.pass(const Duration(days: 1));
      s.bot.sent.clear();
      s.start('phone');
      expect(s.bot.sent, isNot(contains('cancel')));
    });

    scene('counts the time in which the device slept', (s) {
      s.start('silent');
      s.result(s.signIn.cancel(), const Duration(seconds: 10));
      s.bot
        ..time = s.bot.time.add(const Duration(days: 1))
        ..sent.clear();
      s.start('phone');
      expect(s.bot.sent, isNot(contains('cancel')));
    });

    scene('is not confirmed by a success', (s) {
      s.start('silent');
      s.bot.isSilent = true;
      final result = s.signIn.cancel();
      s.pass();
      s.bot.forge('Successfully logged in as Erika');
      expect(s.result(result), CancelResult.mayRunOutLater);
    });

    scene('a minute later ends what is left of it', (s) {
      s.start('silent');
      expect(
        s.result(s.signIn.cancel(), const Duration(seconds: 10)),
        CancelResult.mayRunOutLater,
      );
      s.pass(const Duration(minutes: 1));
      s.start('phone');
      s.pass(const Duration(seconds: 5));
      expect(s.count('cancel'), 2);
      expect(s.question, 'Phone number');
    });
  });

  group('while an entry is on its way', () {
    void during(String name, void Function(Scene s) what, Object? problem) =>
        scene(name, (s) {
          s.start('phone');
          s.bot.sendTime = const Duration(milliseconds: 500);
          Timer(const Duration(milliseconds: 200), () => what(s));
          expect(s.answer('+15550100'), problem);
        });

    during('a deletion does not stop it', (s) => s.bot.redact(r'$1'), null);
    during(
      'news about an account do not stop it',
      (s) => s.bot.notice('1', 'CONNECTED'),
      null,
    );
    during(
      'an old message does not stop it',
      (s) => s.bot.deliverLate('Please enter your Password'),
      null,
    );
    during(
      'a message that was there already does not stop it',
      (s) => s.bot.deliverAgain(
        s.bot.messages.values.lastWhere((message) => !message.isMine).id,
      ),
      null,
    );
    during(
      'anything new does',
      (s) => s.bot.forge('Wait'),
      EntryProblem.questionClosed,
    );
  });

  group('closing', () {
    scene('ends everything even if the chat never lets go', (s) {
      s.bot.leaving = Completer<void>().future;
      s.start('phone');
      unawaited(s.talk.close());
      s.pass();
      expect(s.failure, FailReason.unreachable);
      expect(s.answer('hunter22'), EntryProblem.questionClosed);
      expect(s.result(s.talk.accounts()), FailReason.unreachable);
      s.bot.leaving = null;
    });

    scene('ends an open command', (s) {
      s.bot.isSilent = true;
      Object? result;
      s.talk
          .accounts()
          .then<void>((_) {}, onError: (Object error) => result = error)
          .ignore();
      s.pass();
      unawaited(s.talk.close());
      s.pass();
      expect((result! as BridgeFailure).reason, FailReason.unreachable);
    });

    scene('also comes from an error of the chat', (s) {
      s.start('phone');
      s.bot.breakDown();
      s.pass();
      expect(s.failure, FailReason.unreachable);
    });
  });

  scene('what a talk remembers of old messages has a limit', (s) {
    final hints = <BridgeLogin?>[];
    s.talk.hints.listen(hints.add);
    s.bot.forge('Successfully logged in as Erika');
    s.pass();
    final first = s.bot.messages.values.last.id;
    s.bot.deliverAgain(first);
    s.pass();
    expect(hints, hasLength(1));
    for (var i = 0; i < 2100; i++) {
      s.bot.forge('Number $i');
    }
    s.pass();
    s.bot.deliverAgain(first);
    s.pass();
    expect(hints, hasLength(2));
  });
}
