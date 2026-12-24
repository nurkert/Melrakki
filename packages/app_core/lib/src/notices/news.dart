// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/chat.dart';
import '../chat/message.dart';

/// How something came to this device.
enum Arrival {
  /// With the first answer of the server after the account was opened: what
  /// has happened while the app was closed or locked.
  first,

  /// With the first answer after the connection was lost.
  late,

  /// As it happened.
  live,
}

/// What has just happened in the chats. Comes after `ChatAccount.chatUpdates`
/// shows it.
final class AccountNews {
  AccountNews(
    this.arrival, {
    List<ChatNews> chats = const [],
    Set<String> invitations = const {},
  }) : chats = List.unmodifiable(chats),
       invitations = Set.unmodifiable(invitations);

  final Arrival arrival;

  /// Chats in which something is different now, whatever it is.
  final List<ChatNews> chats;

  /// IDs of the chats to which the user has just been invited.
  final Set<String> invitations;
}

final class ChatNews {
  ChatNews(
    this.chat, {
    List<Message> unread = const [],
    Set<String> arrived = const {},
  }) : unread = List.unmodifiable(unread),
       arrived = Set.unmodifiable(arrived);

  final Chat chat;

  /// The messages of others that nobody has read on any device of the user,
  /// newest first. Without deleted ones and those of ignored people, and only
  /// from the newest part of the chat.
  final List<Message> unread;

  /// IDs of what the server has just delivered, also of what is no message.
  final Set<String> arrived;
}
