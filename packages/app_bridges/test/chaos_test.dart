// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'support.dart';

const _flows = ['qr', 'phone', 'code', 'cookies', 'select', 'approve', 'late'];

/// Somebody who signs in: answers right, wrong, twice, too late, or gives up.
final class _Person {
  _Person(this.bot, this.random, this.signIn) {
    signIn.steps.listen(_onStep);
  }

  final InventedBot bot;
  final Random random;
  final SignIn signIn;
  final steps = <SignInStep>[];

  bool get isDone => steps.last is SignInDone || steps.last is SignInFailed;
  int _entries = 0;

  void _onStep(SignInStep step) {
    steps.add(step);
    if (random.nextInt(60) == 0) _later(() => signIn.cancel().ignore());
    final values = switch (step) {
      AskStep(:final fields) => {fields.single.id: _entry(fields.single)},
      WebStep() => {
        'sessionid': random.nextInt(4) == 0 ? 'invented-old' : 'invented-right',
        'csrftoken': 'invented-token',
      },
      _ => null,
    };
    if (values == null) return;
    void send() => signIn
        .answer(
          step.id,
          SignInAnswer({
            for (final MapEntry(:key, :value) in values.entries)
              key: Secret(value),
          }),
        )
        .ignore();
    _later(send);
    if (random.nextInt(5) == 0) _later(send);
  }

  void _later(void Function() what) =>
      Timer(Duration(milliseconds: 300 + random.nextInt(15000)), what);

  String _entry(SignInField field) {
    final label = field.label.value;
    final isWrong = random.nextInt(4) == 0;
    final entry = switch (label) {
      'Phone number' => isWrong ? '0555-${1000 + _entries}' : '+15550100',
      'Code' => isWrong ? '9${1000 + _entries}' : '12345',
      'Password' => isWrong ? 'wrong horse $_entries' : 'right horse',
      'Verification method' => 'sms',
      'Nickname' => 'anna$_entries',
      _ => 'other-$_entries',
    };
    _entries++;
    bot.meantFor[entry] = label;
    return entry;
  }
}

/// One order of events. Returns how the sign-ins ended.
List<String> play(int seed, ProfileBook book) {
  final random = Random(seed);
  final ends = <String>[];
  fakeAsync((async) {
    double share(double most) =>
        random.nextBool() ? 0 : random.nextDouble() * most;
    final bot = InventedBot(
      seed: seed,
      accounts: {
        if (random.nextBool()) '15550100': 'CONNECTED',
        if (random.nextBool()) '15550101': 'BAD_CREDENTIALS',
      },
      weather: Weather(
        lost: share(0.2),
        late: share(0.4),
        twice: share(0.4),
        hostile: share(0.3),
      ),
    );
    final start = bot.time;
    final talk = talkWith(bot, book);
    void pass(Duration time) {
      final end = async.elapsed + time;
      while (async.elapsed < end) {
        async.elapse(const Duration(seconds: 1));
        bot.time = start.add(async.elapsed);
      }
    }

    for (var round = 1 + random.nextInt(3); round > 0; round--) {
      bot
        ..nextAccount = '1555010${random.nextInt(3)}'
        ..worksAtOnce = random.nextInt(4) != 0
        ..hasSentence = random.nextInt(8) != 0;
      if (random.nextInt(4) == 0) talk.accounts().ignore();
      if (random.nextInt(6) == 0) {
        talk.signOut(LoginId(bot.nextAccount)).ignore();
      }
      if (random.nextInt(8) == 0) {
        Timer(Duration(seconds: random.nextInt(60)), bot.restart);
      }
      final flow = _flows[random.nextInt(_flows.length)];
      final began = bot.time;
      final method = SignInMethod(id: flow, kind: SignInKind.other);
      final signIn = talk.signIn(method, takeOver: random.nextInt(4) == 0);
      final person = _Person(bot, random, signIn);
      var isChecked = false;
      signIn.steps.listen((step) {
        if (step is! SignInDone) return;
        isChecked = true;
        final id = step.login.id.value;
        final connected = bot.connectedAt[id];
        expect(bot.accounts[id], 'CONNECTED', reason: 'seed $seed, $flow');
        expect(
          connected != null && !connected.isBefore(began),
          isTrue,
          reason: 'seed $seed, $flow: $id was there before',
        );
      });
      pass(const Duration(minutes: 1));
      for (var i = 0; i < 60 && !person.isDone; i++) {
        pass(const Duration(minutes: 1));
      }
      final last = person.steps.last;
      expect(person.isDone, isTrue, reason: 'seed $seed, $flow has no end');
      expect(last, anyOf(isA<SignInDone>(), isA<SignInFailed>()));
      expect(isChecked, last is SignInDone);
      ends.add(switch (last) {
        SignInFailed(:final reason) => reason.name,
        _ => 'done',
      });
      if (random.nextBool()) pass(Duration(seconds: random.nextInt(300)));
    }
    if (!bot.hasForgedQuestion) {
      expect(bot.misplaced, isEmpty, reason: 'seed $seed');
    }
    // Nothing that was entered or shown stays.
    pass(const Duration(minutes: 8));
    for (final MapEntry(key: entry, value: field) in bot.meantFor.entries) {
      if (field == 'Verification method') continue;
      final left = bot.messages.values.where(
        (message) => message.isMine && message.body.contains(entry),
      );
      for (final message in left) {
        expect(message.isDeleted, isTrue, reason: 'seed $seed: $entry');
      }
    }
    // And the talk goes on when the weather is good again.
    bot.weather = Weather.calm;
    AccountList? list;
    talk.accounts().then((now) => list = now).ignore();
    pass(const Duration(minutes: 5));
    expect(
      {for (final login in list?.logins ?? const <BridgeLogin>[]) login.id},
      {...bot.accounts.keys},
      reason: 'seed $seed',
    );
    unawaited(talk.close());
    async.flushMicrotasks();
  });
  return ends;
}

void main() {
  final book = testBook();

  // A tenth of it for each test, so that a failure names its part.
  for (var part = 0; part < 10; part++) {
    test('500 orders of events, part ${part + 1}', () {
      final ends = <String, int>{};
      for (var seed = part * 500; seed < (part + 1) * 500; seed++) {
        for (final end in play(seed, book)) {
          ends[end] = (ends[end] ?? 0) + 1;
        }
      }
      printOnFailure('$ends');
      // Otherwise the test would prove nothing.
      expect(ends['done'], greaterThan(100), reason: '$ends');
      expect(ends.length, greaterThan(4), reason: '$ends');
    });
  }
}
