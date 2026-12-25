// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../../l10n/generated/app_localizations.dart';

/// What went wrong and what helps, without a word from the server.
extension FailureTexts on AppLocalizations {
  String failure(AccountFailure failure) => switch (failure) {
    AccountFailure.invalidServer => failureInvalidServer,
    AccountFailure.insecureConnection => failureInsecure,
    AccountFailure.unreachable => failureUnreachable,
    AccountFailure.wrongCredentials => failureCredentials,
    AccountFailure.tooManyAttempts => failureTooMany,
    AccountFailure.encryptionUnavailable => failureEncryption,
    AccountFailure.startFailed => failureStart,
    AccountFailure.clockDoubtful => failureClock,
    AccountFailure.keysNotBackedUp => failureKeys,
    AccountFailure.identityChanged => failureIdentity,
    AccountFailure.refused => failureRefused,
    AccountFailure.wrongRecoveryKey => failureRecoveryKey,
    AccountFailure.identityMismatch => failureMismatch,
    AccountFailure.identityExists => failureExists,
    AccountFailure.cancelled => failureCancelled,
    AccountFailure.unsentMessages => failureUnsent,
    AccountFailure.signInExpired => failureSignInExpired,
    AccountFailure.wrongState || AccountFailure.unexpected => failureUnexpected,
  };

  /// The same, more exactly where the reason is known.
  String problem(AccountException problem) => switch (problem.reason) {
    RefusalReason.notFound => refusedNotFound,
    RefusalReason.notAllowed => refusedNotAllowed,
    RefusalReason.invalidInput => refusedInvalid,
    RefusalReason.tooLong => refusedTooLong,
    RefusalReason.timePassed => refusedTimePassed,
    RefusalReason.addressTaken => refusedAddressTaken,
    RefusalReason.notEncrypted => refusedNotEncrypted,
    RefusalReason.notSupported => refusedNotSupported,
    null => failure(problem.failure),
  };
}

/// A name or ID that somebody else chose, for use inside a sentence.
///
/// See [cleanName]. Enclosed as well, so that right-to-left letters in it
/// cannot turn the words around it. Unicode offers these marks for this.
String foreignName(String name) => '\u2068${cleanName(name)}\u2069';

/// The same for a card that a stranger must not blow up. Both ends of a very
/// long ID stay, and the middle says that something is missing there.
String shortId(String id) {
  final colon = id.indexOf(':');
  String shorten(String part, {required int head, required int tail}) {
    final signs = part.runes.toList();
    if (signs.length <= head + tail + 1) return part;
    final end = String.fromCharCodes(signs.skip(signs.length - tail));
    return '${String.fromCharCodes(signs.take(head))}…$end';
  }

  final clean = cleanName(id, longest: 255);
  if (colon < 0) return foreignId(shorten(clean, head: 24, tail: 8));
  final at = clean.indexOf(':');
  if (at < 0) return foreignId(clean);
  final local = shorten(clean.substring(0, at), head: 20, tail: 8);
  final server = shorten(clean.substring(at + 1), head: 8, tail: 32);
  return '\u2068$local:$server\u2069';
}

/// The same for a Matrix ID, which is never cut: its end says whose it is.
String foreignId(String id) => '\u2068${cleanName(id, longest: 255)}\u2069';
