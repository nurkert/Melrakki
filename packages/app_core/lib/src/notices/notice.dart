// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/chat.dart';
import '../chat/message.dart';
import '../chat/values.dart';

/// What this device tells about new messages outside the app. The name of a
/// value is stored: never rename one.
enum NoticeLevel {
  off,

  /// Only that there is something.
  neutral,

  /// With names and texts, which the system then has too.
  full,
}

/// How a notice asks for attention.
enum NoticeAlert {
  loud,

  /// It is only there. After many others, or when it takes the place of one.
  quiet,

  /// Changes one that is still there. If the user has put it away, it stays
  /// away.
  update,
}

/// Something the system shows for the app. With [NoticeLevel.neutral] it holds
/// no name and no text, so that none can get out by mistake.
sealed class Notice {
  const Notice(this.count);

  /// How many messages or invitations it stands for.
  final int count;

  /// The same for a notice that takes the place of this one.
  String get key;

  bool looksLike(Notice other);
}

/// New messages in one chat.
final class ChatNotice extends Notice {
  const ChatNotice(this.chatId, super.count, {this.chat, this.message});

  final String chatId;

  /// Only with [NoticeLevel.full].
  final Chat? chat;

  /// The newest one. Only with [NoticeLevel.full], and only if its text can be
  /// shown without the warnings that stand beside it in the chat.
  final Message? message;

  @override
  String get key => chatId;

  @override
  bool looksLike(Notice other) =>
      other is ChatNotice &&
      other.chatId == chatId &&
      other.count == count &&
      other.message == message &&
      other.chat?.name == chat?.name &&
      sameItems(other.chat?.people ?? const [], chat?.people ?? const []);
}

/// Somebody wants the user in a chat.
final class InvitationNotice extends Notice {
  const InvitationNotice(super.count, {this.inviterId});

  static const only = '+invitations';

  /// The full ID, because a stranger can choose any name. Only with
  /// [NoticeLevel.full] and a single invitation.
  final String? inviterId;

  @override
  String get key => only;

  @override
  bool looksLike(Notice other) =>
      other is InvitationNotice &&
      other.count == count &&
      other.inviterId == inviterId;
}

/// One instead of many, when a lot of chats have new messages.
final class ManyNotice extends Notice {
  const ManyNotice(super.count, this.chats);

  static const only = '+many';

  final int chats;

  @override
  String get key => only;

  @override
  bool looksLike(Notice other) =>
      other is ManyNotice && other.count == count && other.chats == chats;
}
