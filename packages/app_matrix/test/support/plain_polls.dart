// SPDX-License-Identifier: AGPL-3.0-or-later

/// A second count of polls, written from the text of MSC3381 and the build
/// plan before the code of the app was read. It is slow, works on plain
/// Matrix events and shares nothing with the app.
library;

typedef Json = Map<String, Object?>;

/// What a poll has to look like after all [events] have arrived, in any order.
final class Expected {
  Expected({
    required this.question,
    required this.votes,
    required this.voters,
    required this.winners,
    required this.endedAt,
    required this.changedLate,
  });

  final String question;

  /// Who chose what, by the ID of the answer.
  final Map<String, Set<String>> votes;
  final int voters;
  final Set<String> winners;
  final int? endedAt;
  final bool changedLate;
}

final class SeenEvent {
  SeenEvent(
    this.id,
    this.sender,
    this.type,
    this.time,
    this.content, {
    this.isClear = false,
  });
  final String id;
  final String sender;
  final String type;
  final int time;
  final Json content;

  /// Whether it came without encryption.
  final bool isClear;
}

bool _is(SeenEvent event, String kind) =>
    event.type == 'm.poll.$kind' ||
    event.type == 'org.matrix.msc3381.poll.$kind';

String? _target(SeenEvent event, String relation) {
  final relates = event.content['m.relates_to'];
  if (relates is! Map || relates['rel_type'] != relation) return null;
  final id = relates['event_id'];
  return id is String ? id : null;
}

/// By time, then by ID.
bool _isBefore(SeenEvent a, SeenEvent b) =>
    a.time < b.time || a.time == b.time && a.id.compareTo(b.id) < 0;

Json _start(Json content) =>
    (content['org.matrix.msc3381.poll.start'] ?? content['m.poll']) as Json;

String _text(Object? block) {
  block as Map;
  final old = block['org.matrix.msc1767.text'];
  if (old is String) return old;
  return ((block['m.text'] as List).first as Map)['body'] as String;
}

Expected expected(
  SeenEvent poll,
  Iterable<SeenEvent> events, {
  required Set<String> deleted,
  required Set<String> ignored,
  required Set<String> moderators,
}) {
  final there = {
    for (final event in events)
      if (!deleted.contains(event.id) && !ignored.contains(event.sender))
        event.id: event,
  }.values;
  final isCountable = {
    for (final event in there)
      if (poll.isClear || !event.isClear) event,
  };

  SeenEvent? end;
  for (final event in isCountable) {
    if (!_is(event, 'end') || _target(event, 'm.reference') != poll.id) {
      continue;
    }
    if (event.sender != poll.sender && !moderators.contains(event.sender)) {
      continue;
    }
    if (end == null || _isBefore(event, end)) end = event;
  }

  final cast = [
    for (final event in isCountable)
      if (_is(event, 'response') && _target(event, 'm.reference') == poll.id)
        if (end == null || event.time <= end.time) event,
  ];

  // The version: the newest change that is older than every vote and the end.
  var shown = poll;
  var changedLate = false;
  final changes = [
    for (final event in isCountable)
      if (_is(event, 'start') &&
          _target(event, 'm.replace') == poll.id &&
          // An edit has the type of what it changes.
          event.type == poll.type &&
          event.sender == poll.sender)
        event,
  ];
  for (final change in changes) {
    final isLate =
        cast.any((vote) => vote.time <= change.time) ||
        end != null && end.time <= change.time;
    if (isLate) {
      changedLate = true;
    } else if (shown == poll || _isBefore(shown, change)) {
      shown = change;
    }
  }

  final start = _start(
    shown == poll ? poll.content : shown.content['m.new_content']! as Json,
  );
  final answers = [
    for (final answer in (start['answers']! as List).take(20))
      ((answer as Map)['id'] ?? answer['m.id']) as String,
  ];
  final most = start['max_selections'] as int? ?? 1;

  final people = {for (final vote in cast) vote.sender};
  final votes = {for (final answer in answers) answer: <String>{}};
  final voters = <String>{};
  for (final person in people) {
    SeenEvent? last;
    for (final vote in cast) {
      if (vote.sender != person) continue;
      // Newest first; of one moment the smaller ID.
      if (last == null ||
          vote.time > last.time ||
          vote.time == last.time && vote.id.compareTo(last.id) < 0) {
        last = vote;
      }
    }
    final old = last!.content['org.matrix.msc3381.poll.response'];
    final list = old is Map ? old['answers'] : last.content['m.selections'];
    if (list is! List) continue;
    final chosen = list.take(most).toList();
    if (chosen.any((answer) => !answers.contains(answer))) continue;
    for (final answer in chosen) {
      votes[answer]!.add(person);
      voters.add(person);
    }
  }
  final highest = votes.values.fold(0, (a, b) => b.length > a ? b.length : a);
  return Expected(
    question: _text(start['question']),
    votes: votes,
    voters: voters.length,
    winners: {
      for (final MapEntry(:key, :value) in votes.entries)
        if (highest > 0 && value.length == highest) key,
    },
    endedAt: end?.time,
    changedLate: changedLate,
  );
}
