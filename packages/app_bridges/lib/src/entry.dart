// SPDX-License-Identifier: AGPL-3.0-or-later

/// Why an entry was not sent. The app has a sentence of its own for each.
enum EntryProblem {
  /// The question is not open any more.
  questionClosed,
  missing,

  /// Several lines, something invisible, or too long.
  notALine,

  /// The bot would run it as a command, or take it for "leave this empty". It
  /// would stay in the chat.
  isCommand,

  /// The chat is not encrypted, and the user has not agreed to that for this
  /// answer, see `SignInAnswer.mayBeReadable`.
  needsConsent,

  /// It has the form of a key of the app or of the Matrix account, which no
  /// service ever needs.
  isOwnKey,
  notAnOption,
  wrongForm,
}

/// Nothing was sent. Never holds the entry.
final class EntryException implements Exception {
  const EntryException(this.problem, [this.field]);

  final EntryProblem problem;

  /// The ID of the field it is about.
  final String? field;

  @override
  String toString() => 'EntryException(${problem.name})';
}
