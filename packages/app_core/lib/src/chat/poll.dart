// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'message.dart';

/// When the people in the chat are to see the result.
enum PollResults {
  visible,

  /// Not before the end. Only a request to the apps: the votes reach every
  /// device at once.
  hidden,
}

final class PollOption {
  const PollOption(this.id, this.text);

  /// Votes name it. Never shown.
  final String id;
  final String text;

  @override
  bool operator ==(Object other) =>
      other is PollOption && other.id == id && other.text == text;

  @override
  int get hashCode => Object.hash(id, text);
}

/// A question with answers to choose from, as its author wrote it. How people
/// voted is not in it.
final class PollContent extends MessageContent {
  PollContent({
    required this.question,
    required List<PollOption> options,
    this.maxChoices = 1,
    this.results = PollResults.hidden,
  }) : options = List.unmodifiable(options);

  /// What is read of a poll. Further options do not exist for any app, and
  /// longer texts are cut.
  static const mostOptions = 20;
  static const longestText = 340;

  /// On one line, never empty.
  final String question;

  /// One at least, each with its own ID.
  final List<PollOption> options;

  /// From 1 to the number of [options].
  final int maxChoices;
  final PollResults results;

  @override
  bool operator ==(Object other) =>
      other is PollContent &&
      other.question == question &&
      sameItems(other.options, options) &&
      other.maxChoices == maxChoices &&
      other.results == results;

  @override
  int get hashCode => Object.hash(question, options.length, maxChoices);
}

/// Somebody says that a poll is over.
final class PollEndedContent extends MessageContent {
  const PollEndedContent({
    required this.pollId,
    this.question,
    this.isConfirmed = false,
  });

  final String pollId;

  /// Null while the poll is not here.
  final String? question;

  /// Whether it is known that the sender may end this poll, and that this is as
  /// safely theirs as the poll. Otherwise it is only a claim.
  final bool isConfirmed;

  @override
  bool get isNews => false;

  @override
  bool operator ==(Object other) =>
      other is PollEndedContent &&
      other.pollId == pollId &&
      other.question == question &&
      other.isConfirmed == isConfirmed;

  @override
  int get hashCode => Object.hash(pollId, question, isConfirmed);
}
