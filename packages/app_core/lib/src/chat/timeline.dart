// SPDX-License-Identifier: AGPL-3.0-or-later
import 'message.dart';

enum RecipientProblem {
  /// The identity is not the known one. Nothing is sent to the chat until it
  /// is confirmed.
  identityChanged,

  /// No device with keys: this person cannot read encrypted messages.
  noKeys,

  /// Devices this person has not confirmed. These get no message keys.
  unconfirmedDevices,
}

/// Why somebody in an encrypted chat cannot read what is sent now.
final class RecipientIssue {
  const RecipientIssue(this.userId, this.problem, {this.name, this.identity});

  final String userId;

  /// What this person calls themselves.
  final String? name;
  final RecipientProblem problem;

  /// The new identity key with [RecipientProblem.identityChanged].
  final String? identity;
}

final class TimelineState {
  TimelineState({
    required List<Message> messages,
    required this.hasOlder,
    required List<RecipientIssue> issues,
  }) : messages = List.unmodifiable(messages),
       issues = List.unmodifiable(issues);

  /// Newest first.
  final List<Message> messages;
  final bool hasOlder;
  final List<RecipientIssue> issues;
}

/// The open messages of one chat.
abstract interface class ChatTimeline {
  TimelineState get state;

  /// Ends when the timeline or its account is closed.
  Stream<TimelineState> get states;

  Future<void> loadOlder();

  /// Completes once [text] is stored; its delivery shows in [states].
  Future<void> send(String text);

  /// Sends a failed message again.
  Future<void> retry(String messageId);

  /// Takes back a message that is not sent. If the server got it in the same
  /// moment, it stays and shows as sent.
  Future<void> cancel(String messageId);

  Future<void> close();
}
