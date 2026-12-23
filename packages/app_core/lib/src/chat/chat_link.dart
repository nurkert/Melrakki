// SPDX-License-Identifier: AGPL-3.0-or-later
import 'values.dart';

/// What a link or a typed address names. Only read, nothing was asked for.
sealed class ChatLink {
  const ChatLink();
}

final class PersonLink extends ChatLink {
  const PersonLink(this.userId);

  final String userId;

  @override
  bool operator ==(Object other) =>
      other is PersonLink && other.userId == userId;

  @override
  int get hashCode => userId.hashCode;

  @override
  String toString() => 'PersonLink';
}

/// A chat, or one message in it.
final class RoomLink extends ChatLink {
  RoomLink(this.address, {List<String> servers = const [], this.messageId})
    : servers = List.unmodifiable(servers);

  /// The ID of the chat, or an address that somebody gave it.
  final String address;

  /// Servers that know the chat, as whoever wrote the link says.
  final List<String> servers;
  final String? messageId;

  @override
  bool operator ==(Object other) =>
      other is RoomLink &&
      other.address == address &&
      other.messageId == messageId &&
      sameItems(other.servers, servers);

  @override
  int get hashCode => Object.hash(address, messageId);

  @override
  String toString() => 'RoomLink';
}

enum LinkForm {
  /// Works in every app that knows Matrix links, and in a browser. Opening it
  /// there asks a website, which learns nothing of the address.
  web,

  /// Opens an app and never a website.
  app,
}
