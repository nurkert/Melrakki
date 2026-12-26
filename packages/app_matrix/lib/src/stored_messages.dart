// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'poll_event.dart';
import 'search_notes.dart';
import 'untrusted.dart';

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

  /// How often more edits are read, for all messages of one call.
  static const _mostSteps = 20;

  /// The stored edits of [events] by their senders, opened: enough to know what
  /// each message says now. [unclear] are messages with so many edits that do
  /// not count that the search for one that does was given up. What they say is
  /// not known, so they may not be found by their old text.
  Future<({Map<String, Event> edits, Set<String> unclear})> editsOf(
    Map<String, Event> events,
    WorkPauses pauses,
  ) async {
    final newest = await _notes.editsOf({
      for (final MapEntry(:key, value: event) in events.entries)
        key: event.senderId,
    });
    final edits = await _openEdits([
      for (final some in newest.values) ...some,
    ], pauses);
    final unclear = <String>{};
    var steps = 0;
    for (final MapEntry(key: target, value: some) in newest.entries) {
      if (some.length < SearchNotes.editsAtOnce) continue;
      final message = events[target]!;
      bool counts(Event? edit) =>
          edit != null && isEditOf(_client, (edit: edit, message: message));
      if (some.any((key) => counts(edits[key]))) continue;
      var last = some.last;
      var isKnown = false;
      while (!isKnown && steps++ < _mostSteps) {
        final more = await _notes.editsBefore(target, message.senderId, last);
        final opened = await _openEdits(more, pauses);
        final found = more.where((key) => counts(opened[key])).firstOrNull;
        if (found != null) edits[found] = opened[found]!;
        isKnown = found != null || more.length < SearchNotes.editsAtOnce;
        if (more.isNotEmpty) last = more.last;
      }
      if (!isKnown) unclear.add(target);
    }
    return (edits: edits, unclear: unclear);
  }

  Future<Map<String, Event>> _openEdits(
    List<String> keys,
    WorkPauses pauses,
  ) async {
    final rows = await _notes.rows(keys);
    pauses.restart();
    return open({
      for (final MapEntry(:key, :value) in rows.entries)
        if (parse(key, value) case final event? when isEdit(event)) key: event,
    }, pauses);
  }

  /// How many events after a poll are looked at. Somebody who corrects a poll
  /// does it soon.
  static const _mostAfter = 200;

  /// The stored votes for the changed polls among [events] of [room]. [settled]
  /// are those polls of which it is known whether somebody had voted before
  /// they were changed.
  Future<({List<Event> votes, List<String> settled})> _votesFor(
    Room room,
    List<Event> events,
    WorkPauses pauses,
  ) async {
    final votes = <Event>[];
    final settled = <String>[];
    final edits = <String, Set<String>>{};
    for (final event in events) {
      if (!pollTypes.contains(event.type) || !isEdit(event)) continue;
      final poll = relatedTo(event, RelationshipTypes.edit)!;
      (edits[poll] ??= {}).add(event.eventId);
    }
    if (edits.isEmpty) return (votes: votes, settled: settled);
    // The newest first, without a gap.
    final ids = await _client.store.eventIds(room);
    for (final MapEntry(key: poll, value: changes) in edits.entries) {
      final at = ids.indexOf(poll);
      if (at < 0) continue;
      final after = ids.sublist(max(0, at - _mostAfter), at);
      if (!after.toSet().containsAll(changes)) continue;
      final rows = await _notes.rows([
        for (final id in after) rowKey(room.id, id),
      ]);
      for (final MapEntry(:key, :value) in rows.entries) {
        if (!value.contains(poll)) continue;
        final event = parse(key, value);
        if (event != null &&
            relatedTo(event, RelationshipTypes.reference) == poll &&
            !_client.ignored.contains(event.senderId)) {
          votes.add(event);
        }
      }
      settled.add(poll);
      await pauses.pause();
    }
    return (votes: votes, settled: settled);
  }

  /// The messages that [events] and their [edits] make, by their rows. Missing
  /// are those that show nothing, such as those of ignored people. With a
  /// [queue] a message that is being deleted shows as deleted. [withIgnored] is
  /// for the index, which does not know who is ignored.
  Future<Map<String, Message>> show(
    Map<String, Event> events,
    Map<String, Event> edits,
    WorkPauses pauses, {
    ActionQueue? queue,
    bool withNames = false,
    bool withIgnored = false,
  }) async {
    final byRoom = <Room, List<Event>>{};
    for (final event in events.values.followedBy(edits.values)) {
      (byRoom[event.room] ??= []).add(event);
    }
    final result = <String, Message>{};
    for (final MapEntry(key: room, value: list) in byRoom.entries) {
      try {
        final index = MessageIndex(_client, room, queue, withIgnored);
        final (:votes, :settled) = await _votesFor(room, list, pauses);
        list.addAll(votes);
        for (final poll in settled) {
          index.setVotes(poll, PollVotesState.complete);
        }
        index.update(list, inRow: 0);
        if (withNames && index.unknownPeople.isNotEmpty) {
          await _client.loadMembers(room, {...index.unknownPeople});
          index
            ..refreshNames()
            ..update(list, inRow: 0);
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
