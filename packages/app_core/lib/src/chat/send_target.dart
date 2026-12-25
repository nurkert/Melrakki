// SPDX-License-Identifier: AGPL-3.0-or-later

/// What a new message answers and in which thread it stands.
final class SendTarget {
  const SendTarget({this.replyTo, this.threadId});

  /// The main lane, answering nothing.
  static const main = SendTarget();

  final String? replyTo;

  /// The first message of the thread. Null in the main lane.
  final String? threadId;

  /// The same lane, answering nothing: for the files after the first one.
  SendTarget get withoutAnswer => SendTarget(threadId: threadId);

  @override
  bool operator ==(Object other) =>
      other is SendTarget &&
      other.replyTo == replyTo &&
      other.threadId == threadId;

  @override
  int get hashCode => Object.hash(replyTo, threadId);
}
