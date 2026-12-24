// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'message_index.dart';

/// Null [counts] if there can be older ones than the [unread] messages.
typedef _Overview = ({Message? last, List<Message> unread, _Counts? counts});
typedef _Counts = ({int messages, int mentions});

/// What the chat list shows of each chat besides its name.
///
/// The server counts every encrypted event, also an edit, and cannot know who
/// is named in one. The SDK shows an edit of the last message as a message,
/// also by somebody else. So the newest events are looked at here.
final class ChatOverviews {
  ChatOverviews(this._client, this._queue);

  /// Read again on every news of an unread chat, so not too many.
  static const _maxEvents = 100;

  final MatrixClient _client;
  final ActionQueue _queue;
  final _overviews = <String, _Overview>{};

  /// What the server counted when a chat was looked at. A sync changes its
  /// numbers a moment before its messages are looked at, and the list must not
  /// show them meanwhile: they count edits too.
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
      late final List<Event> events;
      // Not while a sync has stored only some of its events.
      await _client.store.transaction(() async {
        events = await _client.store.getEventList(room, limit: _maxEvents);
      });
      final index = MessageIndex(_client, room, _queue)..update(events);
      final (:messages, :isAll) = index.unread;
      _overviews[room.id] = (
        last: index.messages.firstOrNull,
        unread: messages,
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
    final counted = _overviews[room.id]?.counts?.messages;
    final server = (_server[room.id] ?? _serverNow(room)).messages;
    return counted == null || counted > server ? server : counted;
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
