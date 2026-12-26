// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'work_store.dart';

/// Null [counts] if there can be older ones than the [unread] messages. Then
/// [others] is how many events the server counts that are no messages.
typedef _Overview = ({
  Message? last,
  List<Message> unread,
  int others,
  _Counts? counts,
});
typedef _Counts = ({int messages, int mentions});
typedef _Look = ({Message? last, Reading reading, bool isAll});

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

  /// Chats that are [open] show how much is unread in each lane, whatever the
  /// server counts.
  Future<void> refresh(
    Iterable<Room> rooms, {
    Set<String> open = const {},
  }) async {
    for (final room in rooms) {
      final server = _serverNow(room);
      final last = room.lastEvent;
      if (last == null || !open.contains(room.id) && !_needsLook(room, last)) {
        _overviews.remove(room.id);
        _server[room.id] = server;
        continue;
      }
      await room.postLoad(); // who may name everybody
      final index = MessageIndex(_client, room, _queue);
      // Not while a sync has stored only some of its events.
      late final _Look look;
      await _client.store.transaction(
        () async => look = await _look(room, index, server),
      );
      final (last: newest, :reading, :isAll) = look;
      final messages = reading.unread;
      _overviews[room.id] = (
        last: newest,
        unread: messages,
        others: reading.others,
        counts: isAll
            ? (
                messages: messages.length,
                mentions: messages.where((m) => m.mentionsMe).length,
              )
            : null,
      );
      _server[room.id] = server;
      await _tellAnswered(room, reading);
    }
  }

  static Message? _lastIn(MessageIndex index) =>
      index.messages.where((m) => m.content.isNews).firstOrNull;

  /// For the server nobody has read a message by answering below it. So it is
  /// told, for that lane alone, or other apps would go on counting. Not while
  /// the user has marked the chat as unread, which reading would end.
  Future<void> _tellAnswered(Room room, Reading reading) async {
    if (_queue.isMarkedUnread(room)) return;
    for (final MapEntry(key: root, value: id) in reading.answered.entries) {
      await _queue.add(
        room.id,
        ActionKind.read,
        target: id,
        lane: root ?? StoredAction.mainLane,
      );
    }
  }

  /// Reads the newest events of [room], and more of them only while they are
  /// mostly no messages and leave something open.
  Future<_Look> _look(Room room, MessageIndex index, _Counts server) async {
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
      if (older.length < _maxEvents || events.length >= _mostEvents) break;
      final Reading(:unread, :others, :isAll, :ended) = index.reading;
      final isCounted =
          isAll ||
          ended.containsKey(null) ||
          others < unread.length ||
          server.messages <= unread.length + others;
      if (isCounted && _lastIn(index) != null) break;
    }
    final last = _lastIn(index);
    final reading = index.reading;
    if (reading.isAll) return (last: last, reading: reading, isAll: true);
    final isAll = await _addOlderInThreads(room, index, events, reading);
    return (last: last, reading: index.reading, isAll: isAll);
  }

  /// Where only the main lane was read, or a thread, older messages of threads
  /// can be unread. The notes say which there are, so that not everything in
  /// between has to be read. Returns whether none is missing.
  Future<bool> _addOlderInThreads(
    Room room,
    MessageIndex index,
    List<Event> events,
    Reading reading,
  ) async {
    final store = _client.store;
    final stored = await store.eventIds(room);
    final threads = await store.threads.allIn(room.id);
    final (all, single) = (index.ownPositions, index.ownPositionsOf);
    final ended = {...reading.ended.keys};
    final older = <String>[];
    var isAllRead = false;
    for (final id in stored.skip(events.where((e) => e.status.isSent).length)) {
      isAllRead = all.contains(id);
      if (isAllRead || older.length > _maxEvents) break;
      for (final MapEntry(key: root, value: ids) in single.entries) {
        if (ids.contains(id)) ended.add(root);
      }
      final root = threads[id];
      if (root != null && !ended.contains(index.nowOf(root))) older.add(id);
    }
    final isCut = older.length > _maxEvents;
    if (older.isNotEmpty) {
      index.update([
        ...events,
        for (final id in older.take(_maxEvents))
          ?await store.getEventById(EventId(id), room),
      ], inRow: events.length);
    }
    if (isCut) return false;
    final mainEnd = reading.ended[null];
    final isStoredWhole = room.prev_batch == null;
    if (mainEnd == null) {
      return isStoredWhole &&
          events.where((e) => e.status.isSent).length >= stored.length;
    }
    // Before what is stored there can be more. The server knows how much, if it
    // knows how far the main lane was read.
    return isAllRead || isStoredWhole || !mainEnd;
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
  List<Message> unreadMessages(Room room) => unreadIn(room.id);

  List<Message> unreadIn(String chatId) =>
      _overviews[chatId]?.unread ?? const [];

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
