// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'safe_pattern.dart';
import 'web_page.dart';

/// One running sign-in, from its first step to [SignInDone] or [SignInFailed].
abstract interface class SignIn {
  /// The current step first, so that a closed screen can come back.
  Stream<SignInStep> get steps;

  /// Fails without sending anything if [step] is not the current one.
  Future<void> answer(StepId step, SignInAnswer answer);

  /// Ends it here at once, and at the bridge as far as that is possible.
  Future<CancelResult> cancel();
}

enum CancelResult { cancelled, mayRunOutLater }

/// Unique within one [SignIn], so that a repeated answer does no harm.
extension type const StepId(int value) {}

/// Fields or values of a page, by their IDs.
final class SignInAnswer {
  const SignInAnswer(this.values, {this.mayBeReadable = false});

  final Map<String, Secret> values;

  /// Whether the user has agreed, for this very answer, that the server can
  /// read it. Without that nothing goes into a chat that is not encrypted. The
  /// app never remembers it for the next one.
  final bool mayBeReadable;
}

sealed class SignInStep {
  const SignInStep({required this.id, this.instructions, this.expiresAt});

  final StepId id;
  final BridgeText? instructions;

  /// From the bridge, or the limit of the app where a bot can fall silent.
  final DateTime? expiresAt;
}

/// Phone number, password, code, a choice and the like.
final class AskStep extends SignInStep {
  const AskStep({
    required super.id,
    required this.fields,
    this.problem,
    super.instructions,
    super.expiresAt,
  });

  final List<SignInField> fields;

  /// Set if the last answer was refused and the question is still open.
  final SignInProblem? problem;
}

final class SignInProblem {
  const SignInProblem(this.reason, [this.text]);

  final FailReason reason;
  final BridgeText? text;
}

enum ShowKind { qr, code, emoji }

/// Something to scan, type or compare on another device.
final class ShowStep extends SignInStep {
  const ShowStep({
    required super.id,
    required this.kind,
    required this.data,
    required this.revision,
    super.instructions,
    super.expiresAt,
  });

  final ShowKind kind;
  final Secret data;

  /// A new code is the same step with a higher number, so nothing jumps.
  final int revision;
}

/// The page of the service, in a window of its own.
final class WebStep extends SignInStep {
  const WebStep({
    required super.id,
    required this.page,
    this.problem,
    super.instructions,
    super.expiresAt,
  });

  final WebPage page;
  final SignInProblem? problem;
}

/// Waiting for the bridge, the service or another device.
final class WaitStep extends SignInStep {
  const WaitStep({required super.id, super.instructions, super.expiresAt});
}

final class SignInDone extends SignInStep {
  const SignInDone({required super.id, required this.login});

  /// From the bridge's list of accounts, never from a sentence.
  final BridgeLogin login;
}

final class SignInFailed extends SignInStep {
  const SignInFailed({required super.id, required this.reason, this.text});

  final FailReason reason;
  final BridgeText? text;
}

/// Chooses keyboard, autofill and wording of a field.
enum FieldKind {
  phone,
  email,
  username,
  password,
  code,
  token,
  choice,
  text,

  /// Nothing is known about it, so it is treated like a password.
  unknown;

  bool get isHidden => switch (this) {
    password || token || unknown => true,
    phone || email || username || code || choice || text => false,
  };
}

final class FieldOption {
  const FieldOption(this.value, this.label);

  /// Goes back to the bridge unchanged.
  final String value;
  final BridgeText label;
}

final class SignInField {
  const SignInField({
    required this.id,
    required this.kind,
    required this.label,
    this.hint,
    this.isOptional = false,
    this.options = const [],
    this.initial,
    this.pattern,
  });

  final String id;
  final FieldKind kind;
  final BridgeText label;
  final BridgeText? hint;
  final bool isOptional;
  final List<FieldOption> options;

  /// What the bridge suggests, to be changed or confirmed.
  final BridgeText? initial;

  /// What an entry has to look like. The bridge checks it as well.
  final SafePattern? pattern;
}
