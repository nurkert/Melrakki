// SPDX-License-Identifier: AGPL-3.0-or-later
import 'message.dart';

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
  }) : people = List.unmodifiable(people);

  final String id;

  /// The name somebody gave the chat. Otherwise [people] name it.
  final String? name;

  /// Names of a few other members.
  final List<String> people;
  final bool isDirect;
  final bool isEncrypted;
  final int unread;
  final Message? lastMessage;
}
