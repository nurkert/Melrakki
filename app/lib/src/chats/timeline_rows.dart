// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// One message, or the pictures of an album, with its place among its
/// neighbours.
final class MessageRow {
  const MessageRow(
    this.message, {
    this.album = const [],
    required this.startsDay,
    required this.isFirst,
    required this.isLast,
  });

  /// Of an album the oldest one: it has the caption, and its key stays while
  /// more pictures arrive.
  final Message message;

  /// All messages of an album, the oldest first. Empty for one alone.
  final List<Message> album;

  List<Message> get messages => album.isEmpty ? [message] : album;
  Message get newest => album.isEmpty ? message : album.last;

  bool contains(String? key) =>
      message.key == key || album.any((m) => m.key == key);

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

/// Its file came without encryption into a chat that has it.
bool _isOpenSticker(MessageContent content) => switch (content) {
  StickerContent(:final picture) => picture.cameUnencrypted,
  _ => false,
};

/// Something below the message needs its own line.
bool _isExplained(Message message) =>
    message.delivery == Delivery.failed ||
    (message.edit?.hidesNewer ?? false) ||
    // A file says it on itself.
    _isOpenSticker(message.content) ||
    message.pending.any((p) => p.delivery == Delivery.failed);

// What has to be explained about a message stands below it, so the block ends
// there. The same for a change in what is known about the sender. Two messages
// of different lanes never share one: the first of a block says its thread.
bool _belong(Message older, Message newer) =>
    older.senderId == newer.senderId &&
    older.threadId == newer.threadId &&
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

/// The most pictures in one album.
const _mostInAlbum = 10;

/// See [continuesAlbum]. Whatever is said about a message is said about the
/// whole album, so nothing may differ in what is known about the sender.
bool _joins(Message older, Message newer) =>
    continuesAlbum(older, newer) &&
    older.protection == newer.protection &&
    _isSameDay(older, newer);

/// The rows of a conversation and their stable names. With thousands of
/// messages only those are worked out again that have changed.
final class TimelineRows {
  factory TimelineRows(List<Message> messages) =>
      TimelineRows._(messages, timelineRows(messages), null);

  factory TimelineRows._(
    List<Message> messages,
    List<MessageRow> single,
    TimelineRows? before,
  ) {
    final albums = <String, MessageRow>{};
    final cuts = <String>{};
    final rows = _grouped(messages, single, before, albums, cuts);
    final isSame =
        before != null &&
        before.rows.length == rows.length &&
        !rows.indexed.any((r) => before.keys[r.$1] != r.$2.message.key);
    return TimelineRows._made(
      messages,
      single,
      rows,
      isSame ? before.keys : [for (final row in rows) row.message.key],
      albums,
      cuts,
    );
  }

  TimelineRows._made(
    this._messages,
    this._single,
    this.rows,
    this.keys,
    this._albums,
    this._cuts,
  );

  final List<Message> _messages;

  /// Every message on its own.
  final List<MessageRow> _single;
  final List<MessageRow> rows;

  /// The same list as long as no row comes or goes.
  final List<String> keys;

  /// The row of each message in an album.
  final Map<String, MessageRow> _albums;

  /// Messages at which an album begins although the one before would fit in.
  final Set<String> _cuts;

  /// The key of the row in which a message stands.
  String rowOf(String messageKey) =>
      _albums[messageKey]?.message.key ?? messageKey;

  /// Puts the pictures of albums together. They are counted from the oldest
  /// one, so that a new picture never moves the others into another album.
  /// Older ones that are loaded later join the first album if all of it fits,
  /// and otherwise stay apart: what is on the screen keeps its place.
  static List<MessageRow> _grouped(
    List<Message> messages,
    List<MessageRow> single,
    TimelineRows? before,
    Map<String, MessageRow> albums,
    Set<String> cuts,
  ) {
    final oldest = before?._messages.lastOrNull?.key;
    List<MessageRow>? rows;
    var i = messages.length - 1;
    while (i >= 0) {
      var end = i;
      while (end > 0 &&
          i - end + 1 < _mostInAlbum &&
          _joins(messages[end], messages[end - 1])) {
        final next = messages[end - 1].key;
        final known = next == oldest ? before!._albums[next] : null;
        if (before != null &&
            (before._cuts.contains(next) ||
                next == oldest &&
                    i - end + 1 + (known?.album.length ?? 1) > _mostInAlbum)) {
          cuts.add(next);
          break;
        }
        end--;
      }
      if (end < i) {
        // From the oldest on, turned round at the end.
        rows ??= [for (var j = messages.length - 1; j > i; j--) single[j]];
        final album = [for (var j = i; j >= end; j--) messages[j]];
        final made = MessageRow(
          album.first,
          album: List.unmodifiable(album),
          startsDay: single[i].startsDay,
          isFirst: single[i].isFirst,
          isLast: single[end].isLast,
        );
        final row = before?._known(made) ?? made;
        rows.add(row);
        for (final message in album) {
          albums[message.key] = row;
        }
      } else {
        rows?.add(single[i]);
      }
      i = end - 1;
    }
    return rows == null ? single : List.unmodifiable(rows.reversed);
  }

  /// The same row from before, if there is one.
  MessageRow? _known(MessageRow row) {
    final known = _albums[row.message.key];
    return known != null &&
            identical(known.message, row.message) &&
            known.startsDay == row.startsDay &&
            known.isFirst == row.isFirst &&
            known.isLast == row.isLast &&
            sameItems(known.album, row.album)
        ? known
        : null;
  }

  /// For the state after the one these rows were made from.
  TimelineRows next(TimelineState state) {
    final messages = state.messages;
    if (identical(messages, _messages)) return this;
    final rows = <MessageRow?>[..._single];
    for (final change in state.changes) {
      final at = change.index;
      switch (change) {
        case MessageUpdated():
          break;
        case MessagesInserted(:final count) when at <= rows.length:
          rows.insertAll(at, List.filled(count, null));
        case MessagesRemoved(:final count) when at + count <= rows.length:
          rows.removeRange(at, at + count);
          // The neighbours are new to each other.
          if (at < rows.length) rows[at] = null;
          if (at > 0) rows[at - 1] = null;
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
    return TimelineRows._(messages, List.from(rows, growable: false), this);
  }
}
