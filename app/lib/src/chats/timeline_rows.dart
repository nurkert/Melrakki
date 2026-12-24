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

bool _isSameDay(Message a, Message b) {
  final (x, y) = (a.time.toLocal(), b.time.toLocal());
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

/// Something below the message needs its own line.
bool _isExplained(Message message) =>
    message.delivery == Delivery.failed ||
    (message.edit?.hidesNewer ?? false) ||
    message.pending.any((p) => p.delivery == Delivery.failed);

// What has to be explained about a message stands below it, so the block ends
// there. The same for a change in what is known about the sender.
bool _belong(Message older, Message newer) =>
    older.senderId == newer.senderId &&
    _isSameDay(older, newer) &&
    newer.time.difference(older.time).abs() <= _together &&
    older.protection == newer.protection &&
    older.delivery == newer.delivery &&
    !_isExplained(older);

MessageRow _row(List<Message> messages, int i) {
  final message = messages[i];
  final older = i + 1 < messages.length ? messages[i + 1] : null;
  final newer = i > 0 ? messages[i - 1] : null;
  return MessageRow(
    message,
    startsDay: older == null || !_isSameDay(older, message),
    isFirst: older == null || !_belong(older, message),
    isLast: newer == null || !_belong(message, newer),
  );
}

/// The rows for [messages]; both begin with the newest.
List<MessageRow> timelineRows(List<Message> messages) => [
  for (var i = 0; i < messages.length; i++) _row(messages, i),
];

/// The rows of a conversation and their stable names. With thousands of
/// messages only those are worked out again that have changed.
final class TimelineRows {
  TimelineRows(List<Message> messages)
    : this._(messages, timelineRows(messages), _keysOf(messages));

  TimelineRows._(this._messages, this.rows, this.keys);

  final List<Message> _messages;
  final List<MessageRow> rows;

  /// The same list as long as no message comes or goes.
  final List<String> keys;

  static List<String> _keysOf(List<Message> messages) => [
    for (final message in messages) message.key,
  ];

  /// For the state after the one these rows were made from.
  TimelineRows next(TimelineState state) {
    final messages = state.messages;
    if (identical(messages, _messages)) return this;
    final rows = <MessageRow?>[...this.rows];
    var isMoved = false;
    for (final change in state.changes) {
      final at = change.index;
      switch (change) {
        case MessageUpdated():
          break;
        case MessagesInserted(:final count) when at <= rows.length:
          rows.insertAll(at, List.filled(count, null));
          isMoved = true;
        case MessagesRemoved(:final count) when at + count <= rows.length:
          rows.removeRange(at, at + count);
          // The neighbours are new to each other.
          if (at < rows.length) rows[at] = null;
          if (at > 0) rows[at - 1] = null;
          isMoved = true;
        // It follows another state.
        default:
          return TimelineRows(messages);
      }
    }
    if (rows.length != messages.length) return TimelineRows(messages);
    final fresh = [
      for (final (i, message) in messages.indexed)
        if (!identical(rows[i]?.message, message)) i,
    ];
    for (final i in fresh) {
      for (final j in [i - 1, i, i + 1]) {
        if (j >= 0 && j < messages.length) rows[j] = _row(messages, j);
      }
    }
    if (!isMoved) isMoved = fresh.any((i) => keys[i] != messages[i].key);
    return TimelineRows._(
      messages,
      List.from(rows, growable: false),
      isMoved ? _keysOf(messages) : keys,
    );
  }
}
