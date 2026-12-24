// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'search_notes.dart';
import 'untrusted.dart';

/// What can be found of a message. A new kind of content does not compile
/// without an answer here.
String? searchTextOf(MessageContent content) => switch (content) {
  TextContent(:final text) => text,
  RedactedContent() || UndecryptableContent() || UnsupportedContent() => null,
};

/// Reads messages of any chat past the SDK, which would keep all of them in
/// memory, and shows them by the same rules as an open chat.
final class StoredMessages {
  StoredMessages(this._client, this._notes);

  final MatrixClient _client;
  final SearchNotes _notes;

  /// The event in a row, null if it is odd. Others choose much of what is in
  /// it, so nothing here may stop the work on the next one.
  Event? parse(String key, String row) {
    try {
      final json = jsonDecode(row) as Map<String, Object?>;
      final chatId = json['room_id']! as String;
      // A chat with an odd ID must not pass for another one.
      if (rowKey(chatId, json['event_id']! as String) != key) return null;
      final id = RoomId(chatId);
      return Event.fromJson(
        json,
        _client.getRoomById(id) ?? Room(id: id, client: _client),
      );
    } catch (_) {
      return null;
    }
  }

  /// [events] opened with the keys that are here, which also tell who wrote
  /// them.
  Future<Map<String, Event>> open(
    Map<String, Event> events,
    WorkPauses pauses,
  ) async {
    final result = <String, Event>{};
    for (final MapEntry(:key, value: event) in events.entries) {
      result[key] = event;
      try {
        result[key] = await _client.readHere(event);
      } on AccountException {
        rethrow; // closed meanwhile
      } catch (_) {
        // It stays unreadable.
      }
      await pauses.pause();
    }
    return result;
  }

  /// The stored edits of [events] by their senders, opened.
  Future<Map<String, Event>> editsOf(
    Map<String, Event> events,
    WorkPauses pauses,
  ) async {
    final keys = await _notes.editsOf({
      for (final MapEntry(:key, value: event) in events.entries)
        key: event.senderId,
    });
    final rows = await _notes.rows(keys);
    pauses.restart();
    return open({
      for (final MapEntry(:key, :value) in rows.entries)
        if (parse(key, value) case final event? when isEdit(event)) key: event,
    }, pauses);
  }

  /// The messages that [events] and their [edits] make, by their rows. Missing
  /// are those that show nothing, such as those of ignored people. With a
  /// [queue] a message that is being deleted shows as deleted.
  Future<Map<String, Message>> show(
    Map<String, Event> events,
    Map<String, Event> edits,
    WorkPauses pauses, {
    ActionQueue? queue,
    bool withNames = false,
  }) async {
    final byRoom = <Room, List<Event>>{};
    for (final event in events.values.followedBy(edits.values)) {
      (byRoom[event.room] ??= []).add(event);
    }
    final result = <String, Message>{};
    for (final MapEntry(key: room, value: list) in byRoom.entries) {
      try {
        final index = MessageIndex(_client, room, queue)..update(list);
        if (withNames && index.unknownPeople.isNotEmpty) {
          await _client.loadMembers(room, {...index.unknownPeople});
          index
            ..refreshNames()
            ..update(list);
        }
        for (final message in index.messages) {
          final key = rowKey(room.id, message.id);
          if (events.containsKey(key)) result[key] = message;
        }
      } on AccountException {
        rethrow;
      } catch (_) {
        // Something odd in one chat must not hide the others.
      }
      await pauses.pause();
    }
    return result;
  }
}

/// The key that an unreadable [event] needs. Nothing for one that names none.
String sessionOf(Event event) {
  final id = event.content['session_id'];
  return id is String && id.isNotEmpty && id.length <= 255 ? id : '-';
}

/// The row of the message that the edit [event] in [chatId] belongs to.
String? editedRow(Event event) {
  final id = relatedTo(event, RelationshipTypes.edit);
  return id == null || id.length > 255 ? null : rowKey(event.room.id, id);
}
