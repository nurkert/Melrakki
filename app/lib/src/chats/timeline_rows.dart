// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// One message with its place among its neighbours.
final class MessageRow {
  const MessageRow(
    this.message, {
    required this.startsDay,
    required this.isFirst,
    required this.isLast,
  });

  final Message message;

  /// The day is shown above.
  final bool startsDay;

  /// Whether a block of messages from one person begins or ends here.
  final bool isFirst;
  final bool isLast;
}

/// Messages of one person within this time belong together.
const _together = Duration(minutes: 5);

/// The rows for [messages]; both begin with the newest.
List<MessageRow> timelineRows(List<Message> messages) {
  bool isSameDay(Message a, Message b) {
    final (x, y) = (a.time.toLocal(), b.time.toLocal());
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  // What has to be explained about a message stands below it, so the block
  // ends there. The same for a change in what is known about the sender.
  bool belong(Message older, Message newer) =>
      older.senderId == newer.senderId &&
      isSameDay(older, newer) &&
      newer.time.difference(older.time).abs() <= _together &&
      older.protection == newer.protection &&
      older.delivery != Delivery.failed &&
      older.delivery == newer.delivery;

  return [
    for (final (i, message) in messages.indexed)
      () {
        final older = i + 1 < messages.length ? messages[i + 1] : null;
        final newer = i > 0 ? messages[i - 1] : null;
        return MessageRow(
          message,
          startsDay: older == null || !isSameDay(older, message),
          isFirst: older == null || !belong(older, message),
          isLast: newer == null || !belong(message, newer),
        );
      }(),
  ];
}
