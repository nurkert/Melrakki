// SPDX-License-Identifier: AGPL-3.0-or-later

enum Delivery {
  /// Stored here and on its way. Also while offline and after a restart.
  sending,
  sent,

  /// The server refused it, or sending was stopped. Can be sent again.
  failed,
}

sealed class MessageContent {
  const MessageContent();
}

final class TextContent extends MessageContent {
  const TextContent(this.text);

  final String text;
}

final class RedactedContent extends MessageContent {
  const RedactedContent();
}

/// The key for this message is missing or does not fit.
final class UndecryptableContent extends MessageContent {
  const UndecryptableContent();
}

/// Something this version cannot show.
final class UnsupportedContent extends MessageContent {
  const UnsupportedContent();
}

/// What is known about who wrote a message.
enum Protection {
  /// Not encrypted: anyone between could have written or read it.
  none,

  /// Encrypted, but nothing shows that the sender wrote it. It is unreadable
  /// or deleted, or its key came from somebody else or an unconfirmed device.
  unconfirmed,

  /// Encrypted, and its key came from the backup. Whoever runs the server can
  /// add keys there, so it does not show who wrote the message.
  restored,

  /// Encrypted by a device that the sender's known identity has signed.
  confirmed,
}

final class Message {
  const Message({
    required this.id,
    required this.senderId,
    required this.senderName,
    this.isNameShared = false,
    required this.time,
    required this.content,
    required this.protection,
    this.delivery,
  });

  /// Changes once when the server accepts an own message.
  final String id;
  final String senderId;
  final String senderName;

  /// Whether somebody else in the chat has the same name. Then only
  /// [senderId] tells the two apart.
  final bool isNameShared;
  final DateTime time;
  final MessageContent content;

  final Protection protection;

  /// Null for messages from others.
  final Delivery? delivery;
}
