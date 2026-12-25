// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'message_index.dart';

/// Null [counts] if there can be older ones than the [unread] messages. Then
/// [others] is how many events the server counts that are no messages.
typedef _Overview = ({
  Message? last,
  List<Message> unread,
  int others,
  _Counts? counts,
});
typedef _Counts = ({int messages, int mentions});

/// What the chat list shows of each chat besides its name.
///
/// The server counts every encrypted event but edits, also a vote, and cannot
/// know who is named in one. The SDK shows an edit of the last message as a
/// message, also by somebody else. So the newest events are looked at here.
final class ChatOverviews {
  ChatOverviews(this._client, this._queue);

  /// Read again on every news of an unread chat, so not too many.
  static const _maxEvents = 100;

  /// How far it goes on behind votes, which the server of an encrypted chat
  /// counts like messages, and behind edits, which it does not count.
  static const _mostEvents = 2000;

  final MatrixClient _client;
  final ActionQueue _queue;
  final _overviews = <String, _Overview>{};

  /// What the server counted when a chat was looked at. A sync changes its
  /// numbers a moment before its messages are looked at, and the list must not
  /// show them meanwhile: they count votes too.
  final _server = <String, _Counts>{};

  Future<void> refresh(Iterable<Room> rooms) async {
    for (final room in rooms) {
      final server = _serverNow(room);
      final last = room.lastEvent;
      if (last == null || !_needsLook(room, last)) {
        _overviews.remove(room.id);
        _server[room.id] = server;
        continue;
      }
      await room.postLoad(); // who may name everybody
      final index = MessageIndex(_client, room, _queue);
      // Not while a sync has stored only some of its events.
      await _client.store.transaction(() => _look(room, index, server));
      final (:messages, :isAll, :others) = index.unread;
      _overviews[room.id] = (
        last: _lastIn(index),
        unread: messages,
        others: others,
        counts: isAll
            ? (
                messages: messages.length,
                mentions: messages.where((m) => m.mentionsMe).length,
              )
            : null,
      );
      _server[room.id] = server;
    }
  }

  static Message? _lastIn(MessageIndex index) =>
      index.messages.where((m) => m.content.isNews).firstOrNull;

  /// Reads the newest events of [room], and more of them only while they are
  /// mostly no messages and leave something open.
  Future<void> _look(Room room, MessageIndex index, _Counts server) async {
    final store = _client.store;
    final events = <Event>[];
    while (true) {
      final older = await store.getEventList(
        room,
        start: events.where((e) => e.status.isSent).length,
        limit: _maxEvents,
      );
      events.addAll(older);
      index.update(events);
      if (older.length < _maxEvents || events.length >= _mostEvents) return;
      final (:messages, :isAll, :others) = index.unread;
      final isCounted =
          isAll ||
          others < messages.length ||
          server.messages <= messages.length + others;
      if (isCounted && _lastIn(index) != null) return;
    }
  }

  static _Counts _serverNow(Room room) =>
      (messages: room.notificationCount, mentions: room.highlightCount);

  bool _needsLook(Room room, Event last) =>
      needsOthers(last) ||
      _client.ignored.contains(last.senderId) ||
      room.notificationCount > 0 ||
      room.highlightCount > 0 ||
      _queue.of(room.id).isNotEmpty ||
      // Named in a chat that is muted.
      _client.isEncrypted(room) && last.senderId != _client.userID;

  Message? lastMessage(Room room) {
    final last = room.lastEvent;
    if (last == null) return null;
    return _overviews[room.id]?.last ??
        (needsOthers(last) && !last.redacted ? null : messageOf(_client, last));
  }

  /// Those of others among the newest events, newest first.
  List<Message> unreadMessages(Room room) =>
      _overviews[room.id]?.unread ?? const [];

  int unread(Room room) {
    final overview = _overviews[room.id];
    final server = (_server[room.id] ?? _serverNow(room)).messages;
    if (overview == null) return server;
    final counted =
        overview.counts?.messages ??
        max(overview.unread.length, server - overview.others);
    return min(counted, server);
  }

  int mentions(Room room) {
    final counted = _overviews[room.id]?.counts;
    final server = (_server[room.id] ?? _serverNow(room)).mentions;
    if (counted == null) return server;
    // In a chat that is not encrypted the server knows better: it also has the
    // words the user wants to be told about.
    return _client.isEncrypted(room)
        ? counted.mentions
        : server.clamp(0, counted.messages);
  }
}
