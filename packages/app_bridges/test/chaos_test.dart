// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'support.dart';

const _flows = ['qr', 'phone', 'code', 'cookies', 'select', 'approve', 'late'];

final _named = RegExp(r'\* `|Successfully logged in as');
final _code = RegExp(r'^`ABCD|/link#');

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
  var isForged = false;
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
        slow: share(0.3),
        unsure: share(0.2),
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
        ..sendTime = Duration(milliseconds: 20 + random.nextInt(3000))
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
      if (random.nextInt(12) == 0) {
        // The app ends in the middle.
        pass(Duration(seconds: random.nextInt(90)));
        final isGuarded = bot.guardedFrom != null;
        unawaited(talk.close());
        async.flushMicrotasks();
        expect(person.isDone, isTrue, reason: 'seed $seed');
        int lines() => bot.messages.values.where((m) => m.isMine).length;
        final sent = lines();
        pass(const Duration(seconds: 65));
        expect(lines(), sent, reason: 'seed $seed');
        for (final message in bot.messages.values) {
          final isEntry = bot.meantFor.keys.any(message.body.endsWith);
          if (!message.isMine || !isEntry) continue;
          expect(message.isDeleted, isTrue, reason: 'seed $seed: closed');
        }
        // The chat looks after the rest.
        expect(bot.guardedFrom != null, isGuarded, reason: 'seed $seed');
        ends.add('closed');
        return;
      }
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
    expect(bot.entries, lessThanOrEqualTo(bot.asked), reason: 'seed $seed');
    // Without a forged question, each entry is what the bot waited for.
    if (!bot.hasForgedQuestion) {
      expect(bot.misplaced, isEmpty, reason: 'seed $seed');
    }
    isForged = bot.hasForgedQuestion;
    // Nothing that was entered or shown stays: the last confirmation can take
    // a minute, everything else goes at once.
    pass(const Duration(seconds: 65));
    for (final MapEntry(key: entry, value: field) in bot.meantFor.entries) {
      if (field == 'Verification method') continue;
      final sinceThen = bot.messages.values.skipWhile(
        (message) => !(message.isMine && message.body.contains(entry)),
      );
      for (final message in sinceThen) {
        // These name an account whether its number was entered or not.
        if (!message.body.contains(entry) || message.body.startsWith(_named)) {
          continue;
        }
        final isGone =
            message.isDeleted || !message.isMine && !message.isDelivered;
        expect(isGone, isTrue, reason: 'seed $seed: ${message.body}');
      }
    }
    for (final message in bot.messages.values) {
      // Any other can be that of another device.
      if (!message.isGuarded || !message.body.contains(_code)) continue;
      expect(message.isDeleted, isTrue, reason: 'seed $seed: ${message.body}');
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
  if (!isForged) ends.add('without a forged question');
  return ends;
}

void main() {
  final book = testBook();

  // A tenth of it for each test, so that a failure names its part.
  const parts = int.fromEnvironment('parts', defaultValue: 10);
  for (var part = 0; part < parts; part++) {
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
      expect(ends['without a forged question'], greaterThan(200));
      expect(ends.length, greaterThan(4), reason: '$ends');
    });
  }
}
