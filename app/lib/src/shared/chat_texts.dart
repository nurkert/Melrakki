// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import 'failure_text.dart';

/// Chats, messages and times in words.
extension ChatTexts on AppLocalizations {
  /// The name alone on its line. Several are kept apart by marks, see
  /// [foreignName].
  String chatName(Chat? chat) {
    final name = cleanName(chat?.name ?? '');
    if (name.isNotEmpty) return name;
    final people = _people(chat);
    return switch (people) {
      [] => chatNameless,
      [final one] => one,
      _ => people.map(foreignName).join(', '),
    };
  }

  /// The members below the name of a group, or null if none is known.
  String? members(Chat chat) {
    final people = _people(chat);
    return people.isEmpty ? null : people.map(foreignName).join(', ');
  }

  static List<String> _people(Chat? chat) => [
    for (final person in chat?.people ?? const <String>[])
      if (cleanName(person) case final name when name.isNotEmpty) name,
  ];

  /// Somebody by name and ID. The name is only what they call themselves.
  String person(String? name, String userId) {
    final clean = cleanName(name ?? '');
    return clean.isEmpty || clean == userId
        ? foreignId(userId)
        : '${foreignName(clean)} (${foreignId(userId)})';
  }

  /// Who wrote a message. The ID stands there where the name does not say it.
  String sender(Message message) {
    final name = cleanName(message.senderName);
    return name.isEmpty || message.isNameShared
        ? person(name, message.senderId)
        : foreignName(name);
  }

  /// Whether a message needs the name of its sender. In a chat with one person
  /// it does not, unless somebody else wrote it, who has left since.
  bool namesSender(Chat chat, Message message) =>
      !chat.isDirect ||
      chat.contactId != null && message.senderId != chat.contactId;

  String content(MessageContent content) => switch (content) {
    TextContent(:final text) => text,
    AttachmentContent(:final name, :final caption) =>
      caption.isEmpty ? name : '$name\n$caption',
    RedactedContent() => contentDeleted,
    UndecryptableContent() => contentLocked,
    UnsupportedContent() => contentUnsupported(Brand.shortName),
  };

  /// The last message for the list, on one line.
  String preview(Chat chat) {
    final message = chat.lastMessage;
    if (message == null) return conversationEmpty;
    if (message.delivery == Delivery.failed) return sendFailed;
    final text = content(message.content).replaceAll(RegExp(r'\s+'), ' ');
    return message.delivery != null
        ? previewOwn(text)
        : namesSender(chat, message)
        ? previewFrom(sender(message), text)
        : text;
  }

  String clock(BuildContext context, DateTime time) =>
      (MediaQuery.alwaysUse24HourFormatOf(context)
              ? DateFormat.Hm(localeName)
              : DateFormat.jm(localeName))
          .format(time.toLocal());

  /// The time today, otherwise the day: short enough for the list.
  String listTime(BuildContext context, DateTime time, DateTime now) =>
      switch (_daysAgo(time, now)) {
        <= 0 => clock(context, time),
        1 => yesterday,
        < 7 => DateFormat.EEEE(localeName).format(time.toLocal()),
        _ => listDate(time, now),
      };

  /// The day within a year, before that only the month.
  @visibleForTesting
  String listDate(DateTime time, DateTime now) =>
      (_daysAgo(time, now) < 365
              ? DateFormat.MMMd(localeName)
              : DateFormat.yM(localeName))
          .format(time.toLocal());

  /// The whole date where [listTime] leaves something out. Read aloud.
  String? listTimeSpoken(DateTime time, DateTime now) => _daysAgo(time, now) < 7
      ? null
      : DateFormat.yMMMMd(localeName).format(time.toLocal());

  String day(DateTime time, DateTime now) {
    final local = time.toLocal();
    return switch (_daysAgo(time, now)) {
      0 => today,
      1 => yesterday,
      > 1 && < 7 => DateFormat.EEEE(localeName).format(local),
      _ when local.year == now.toLocal().year => DateFormat.MMMMd(
        localeName,
      ).format(local),
      _ => DateFormat.yMMMMd(localeName).format(local),
    };
  }

  /// Calendar days, also across a change of the clock.
  static int _daysAgo(DateTime time, DateTime now) {
    final (a, b) = (time.toLocal(), now.toLocal());
    return DateTime.utc(
      b.year,
      b.month,
      b.day,
    ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  }
}

class ChatAvatar extends StatelessWidget {
  const ChatAvatar({
    super.key,
    required this.chat,
    this.id = '',
    this.size = 40,
  });

  final Chat? chat;

  /// If the chat is not in the list yet.
  final String id;
  final double size;

  @override
  Widget build(BuildContext context) => AppAvatar(
    id: chat?.id ?? id,
    // Without the marks around each name, which are no initials.
    name: AppLocalizations.of(context)
        .chatName(chat)
        .replaceAll(RegExp('[\u2068\u2069]'), ''),
    size: size,
    icon: chat == null || chat!.isDirect ? null : AppIcons.group,
  );
}
