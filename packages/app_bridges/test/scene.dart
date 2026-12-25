// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'support.dart';

/// One talk in invented time.
final class Scene {
  Scene(this.async, this.bot, this.talk);

  final FakeAsync async;
  final InventedBot bot;
  final BotTalk talk;
  final steps = <SignInStep>[];
  late SignIn signIn;

  SignInStep get step => steps.last;
  void pass([Duration time = const Duration(seconds: 1)]) => async.elapse(time);

  void start(String flow, {LoginId? renew, bool takeOver = false}) {
    steps.clear();
    signIn = talk.signIn(
      SignInMethod(id: flow, kind: SignInKind.other),
      renew: renew,
      takeOver: takeOver,
    );
    signIn.steps.listen(steps.add);
    pass();
  }

  /// The problem if it was refused.
  Object? answer(
    String value, {
    String? field,
    StepId? step,
    bool mayBeReadable = false,
  }) {
    final asked = this.step;
    final id = field ?? (asked is AskStep ? asked.fields.single.id : 'x');
    return answerAll({id: value}, step: step, mayBeReadable: mayBeReadable);
  }

  Object? answerAll(
    Map<String, String> values, {
    StepId? step,
    bool mayBeReadable = false,
  }) {
    Object? problem;
    signIn
        .answer(
          step ?? this.step.id,
          SignInAnswer({
            for (final MapEntry(:key, :value) in values.entries)
              key: Secret(value),
          }, mayBeReadable: mayBeReadable),
        )
        .then<void>(
          (_) {},
          onError: (Object error) {
            problem = error;
          },
        )
        .ignore();
    pass();
    return problem is EntryException
        ? (problem! as EntryException).problem
        : problem is BridgeFailure
        ? (problem! as BridgeFailure).reason
        : problem;
  }

  /// What [work] yields within [time], or why it failed.
  Object? result(
    Future<Object?> work, [
    Duration time = const Duration(minutes: 5),
  ]) {
    Object? result = 'nothing';
    work
        .then(
          (value) => result = value,
          onError: (Object error) =>
              result = error is BridgeFailure ? error.reason : error,
        )
        .ignore();
    pass(time);
    return result;
  }

  FailReason? get failure => switch (step) {
    SignInFailed(:final reason) => reason,
    _ => null,
  };

  /// What the bot still shows although it should be gone.
  Iterable<String> visible(String text) => bot.messages.values
      .where((message) => !message.isDeleted && message.body.contains(text))
      .map((message) => message.body);

  /// The label of the open question.
  String? get question => switch (step) {
    AskStep(:final fields) => fields.single.label.value,
    _ => null,
  };

  /// Whether the last message with [text] is deleted.
  bool isGone(String text) => bot.messages.values
      .lastWhere((message) => message.body.contains(text))
      .isDeleted;

  int count(String text) => bot.sent.where((line) => line == text).length;
}

final exampleBook = testBook();

/// A test with a talk of its own.
void scene(
  String name,
  void Function(Scene scene) body, {
  Map<String, String> accounts = const {},
  String? prefix,
}) => test(name, () {
  fakeAsync((async) {
    final bot = InventedBot(accounts: accounts);
    final talk = talkWith(bot, exampleBook, prefix: prefix);
    body(Scene(async, bot, talk));
    unawaited(talk.close());
    async.flushMicrotasks();
  });
});
