// SPDX-License-Identifier: AGPL-3.0-or-later
import 'message.dart';

/// About which messages of a chat the user is told.
enum ChatNotices { all, mentions, none }

/// One line of the chat list.
final class Chat {
  Chat({
    required this.id,
    required this.name,
    required List<String> people,
    required this.isDirect,
    required this.isEncrypted,
    required this.unread,
    required this.lastMessage,
    this.mentions = 0,
    this.isMarkedUnread = false,
    this.notices = ChatNotices.all,
    this.contactId,
  }) : people = List.unmodifiable(people);

  final String id;

  /// The name somebody gave the chat. Otherwise [people] name it.
  final String? name;

  /// Names of a few other members.
  final List<String> people;

  /// A chat with one person, and nobody else is in it now.
  final bool isDirect;

  /// The ID of that person. Somebody else can have written there before, so a
  /// message by neither of the two needs the name of its sender.
  final String? contactId;
  final bool isEncrypted;

  /// Unread messages, without those of a muted chat.
  final int unread;

  /// Unread messages that name the user, also in a muted chat.
  final int mentions;

  /// Set by hand, until the chat is read again.
  final bool isMarkedUnread;
  final ChatNotices notices;
  final Message? lastMessage;
}
