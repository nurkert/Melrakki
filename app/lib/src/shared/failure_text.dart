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
    AccountFailure.keysNotBackedUp => failureKeys,
    AccountFailure.identityChanged => failureIdentity,
    AccountFailure.refused => failureRefused,
    AccountFailure.wrongRecoveryKey => failureRecoveryKey,
    AccountFailure.identityMismatch => failureMismatch,
    AccountFailure.identityExists => failureExists,
    AccountFailure.cancelled => failureCancelled,
    AccountFailure.wrongState || AccountFailure.unexpected => failureUnexpected,
  };
}

/// A name or ID that somebody else chose, for use inside a sentence.
///
/// See [cleanName]. Enclosed as well, so that right-to-left letters in it
/// cannot turn the words around it. Unicode offers these marks for this.
String foreignName(String name) => '\u2068${cleanName(name)}\u2069';

/// The same for a Matrix ID, which is never cut: its end says whose it is.
String foreignId(String id) => '\u2068${cleanName(id, longest: 255)}\u2069';
