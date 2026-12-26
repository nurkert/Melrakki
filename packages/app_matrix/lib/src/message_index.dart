// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'attachment_event.dart';
import 'delayed_events.dart' show delayIdOf;
import 'link_preview_event.dart';
import 'matrix_client.dart';
import 'place_event.dart';
import 'poll_event.dart';
import 'sticker_event.dart';
import 'untrusted.dart';
import 'work_store.dart';

/// What can be the last message of a chat. Of calls only that there is
/// something: servers tell the user about them, so they must not be missing.
const newsTypes = {
  EventTypes.Message,
  EventTypes.Encrypted,
  EventTypes.Sticker,
  EventTypes.CallInvite,
  ...pollTypes,
  'm.rtc.notification',
  'org.matrix.msc4075.rtc.notification',
};

/// What is a message to the user. Votes are none: they belong to their poll.
const shownTypes = {...newsTypes, ...pollEndTypes};
const _textTypes = {MessageTypes.Text, MessageTypes.Notice, MessageTypes.Emote};

/// How much text of an answered or pinned message is passed on.
const _maxReferenceText = 500;

/// Different symbols on one message. Further ones are left out.
const _maxSymbols = 50;

/// The name a member chose, or the first part of the ID. Whatever the other
/// server sent, it is one short line.
String nameOf(Room room, String userId) => nameFrom(
  room.getState(EventTypes.RoomMember, userId)?.content['displayname'],
  userId,
);

/// [chosen] if it can be shown, or the first part of the ID.
String nameFrom(Object? chosen, String userId) {
  for (final name in [chosen, UserId(userId).localpart, userId]) {
    final clean = name is String ? cleanName(name) : '';
    if (clean.isNotEmpty) return clean;
  }
  return '?';
}

/// The names in one chat at one moment. Members the server has not told about
/// yet are missing.
final class RoomNames {
  RoomNames(this._room);

  final Room _room;
  final _known = <String, String>{};
  final _shared = <String, bool>{};

  /// How many members have a name that looks the same.
  late final _counts = () {
    final counts = <String, int>{};
    for (final id in _room.states[EventTypes.RoomMember]?.keys ?? <String>[]) {
      counts.update(
        comparableName(nameOf(_room, id)),
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }
    return counts;
  }();

  String of(String userId) => _known[userId] ??= nameOf(_room, userId);

  /// Whether the name does not say who [userId] is: somebody else has it too,
  /// or it poses as an ID.
  bool isShared(String userId) => _shared[userId] ??= () {
    final name = of(userId);
    return (_counts[comparableName(name)] ?? 0) > 1 ||
        posesAsId(name, userId: userId);
  }();

  /// Whether nothing that was asked of these names is different in [other].
  bool isSameIn(RoomNames other) =>
      _known.entries.every((e) => other.of(e.key) == e.value) &&
      _shared.entries.every((e) => other.isShared(e.key) == e.value);
}

enum _Kind { message, edit, reaction, other }

_Kind _kindOf(Event event) {
  if (event.type == EventTypes.Reaction) return _Kind.reaction;
  if (event.unsigned?[deletedNoMessage] == true) return _Kind.other;
  // The first step of a comparison comes as a message.
  if (event.messageType == EventTypes.KeyVerificationRequest) {
    return _Kind.other;
  }
  if (isLivePlace(event)) return _Kind.message;
  if (!shownTypes.contains(event.type) || event.stateKey != null) {
    return _Kind.other;
  }
  final isUnreadable = event.type == EventTypes.Encrypted;
  if (relatedTo(event, RelationshipTypes.edit) != null &&
      // The relation is not encrypted. Without new content the sender did not
      // mean an edit, and the server wants to hide a message.
      (isUnreadable || _newContent(event) != null)) {
    return _Kind.edit;
  }
  // Something about another message. Only votes and the steps of a comparison
  // name one by reference, and a poll must not become a row for each vote.
  return isUnreadable &&
          (relatedTo(event, RelationshipTypes.reaction) != null ||
              relatedTo(event, RelationshipTypes.reference) != null)
      ? _Kind.other
      : _Kind.message;
}

/// The poll that [event] says is over.
String? _endedBy(Event event) =>
    pollEndTypes.contains(event.type) && !event.redacted
    ? switch (relatedTo(event, RelationshipTypes.reference)) {
        final id? when id.length <= 255 && id != event.eventId => id,
        _ => null,
      }
    : null;

/// The poll to which [event] adds a vote or an end. What cannot be opened may be
/// either of them: the relation is not encrypted.
String? _polledBy(Event event) =>
    event.stateKey == null &&
        !event.redacted &&
        (voteTypes.contains(event.type) ||
            pollEndTypes.contains(event.type) ||
            event.type == EventTypes.Encrypted)
    ? switch (relatedTo(event, RelationshipTypes.reference)) {
        final id? when id.length <= 255 && id != event.eventId => id,
        _ => null,
      }
    : null;

/// Whether [event] gives another message a new text.
bool isEdit(Event event) => _kindOf(event) == _Kind.edit;

/// Whether [event] would look like a message once it is deleted, but is none.
bool isHiddenMessage(Event event) =>
    shownTypes.contains(event.type) && _kindOf(event) != _Kind.message;

Map<String, Object?>? _newContent(Event event) =>
    event.content.tryGetMap<String, Object?>('m.new_content');

/// Our own note in the database at an event that was deleted and was no message
/// before: an edit, or something about another message that could not be opened.
/// The server cannot set it: the client removes everything it does not know. The
/// name is from when it was for edits only.
const deletedNoMessage = 'deleted_edit';

/// An event as it was when it was looked at last. The SDK changes some in
/// place.
final class _Entry {
  _Entry(this.event, {_Kind? kind, String? wasIn})
    : status = event.status,
      isRedacted = event.redacted,
      kind = kind ?? _kindOf(event),
      target =
          relatedTo(event, RelationshipTypes.edit) ??
          relatedTo(event, RelationshipTypes.reaction),
      answers = answeredBy(event),
      ends = _endedBy(event),
      poll = _polledBy(event),
      thread = threadOf(event) ?? wasIn,
      about = aboutWhat(event),
      symbol = event.type == EventTypes.Reaction ? symbolOf(event) : null;

  final Event event;
  final EventStatus status;
  final bool isRedacted;
  final _Kind kind;

  /// The message an edit or a reaction belongs to.
  final String? target;
  final String? answers;

  /// The poll that it ends.
  final String? ends;

  /// The poll that it is a vote for, or an end, or perhaps one of them.
  final String? poll;
  late final List<String>? choice = event.type == EventTypes.Encrypted
      ? null
      : voteIn(event.content);

  /// Whether everything that came after it is here too, up to the newest event.
  bool isInRow = false;

  /// The first message of its thread. Edits and reactions name none that
  /// counts: they are where their message is.
  final String? thread;

  /// The event it says something about and stands beside, see
  /// [MessageIndex._laneOf].
  final String? about;
  final String? symbol;

  int position = 0;
  int round = 0;
  Protection? protection;
  _Shown? shown;
  Message? message;
  List<ReadReceipt> readBy = const [];
  List<PendingChange> actions = const [];

  bool isStill(Event other) =>
      identical(event, other) &&
      status == other.status &&
      isRedacted == other.redacted;
}

/// What an event and its edits make of a message.
typedef _Shown = ({
  MessageContent content,
  Protection protection,
  MessageEdit? edit,
  bool mentionsMe,
});

/// What is known of the votes for a poll. After [closedAt] its author cannot
/// change it any more.
typedef _Ballot = ({
  List<PollVote> votes,
  List<PollEnd> ends,
  DateTime? closedAt,
});

/// A lane of a chat, by the first message of its thread. Null in the main lane.
typedef _Lane = ({String? root});

/// Who has read how far, by the place among the events.
typedef _Read = ({int position, DateTime time});

/// How far the user has read each lane, as far as the events go.
///
/// A message is read at or before a position for everything, or one for its own
/// lane. Whoever writes in a lane has read what is above in it, but nothing in
/// the others.
final class Reading {
  Reading._();

  /// The unread messages of others, newest first.
  final unread = <Message>[];

  /// How many unread events of others are no messages, such as votes, and cannot
  /// be told from messages by a server. Edits are not among them: their
  /// relation is not encrypted, and the usual rules leave them out. Nor is what
  /// was deleted: a server takes it off its number, but Synapse only until it
  /// sums up, after half a minute at most. So the number can stay too high until
  /// the lane is read, and is never too low.
  int others = 0;

  /// Whether the events go down to where everything is read.
  bool isAll = false;

  /// The lanes in which nothing older is unread, by the first message of the
  /// thread, null for the main lane. True if the server knows it: it goes on
  /// counting what is above an own message, and knows no lane of the mark for
  /// everything read.
  final ended = <String?, bool>{};

  /// By lane the last message that the user has read by answering below it on
  /// this device, without a receipt that says so.
  final answered = <String?, String>{};

  /// The newest message of which, and of all older ones, none is unread in any
  /// lane. Null if it is not among the events.
  String? upTo;

  /// The same for each lane that was read further on its own.
  final upToOf = <String?, String>{};
}

/// Turns the events of a chat into messages, and only those again of which
/// something has changed.
final class MessageIndex {
  MessageIndex(
    this._client,
    this._room, [
    this._queue,
    this._withIgnored = false,
  ]) : _countsVotes = false;

  /// For an open conversation: its polls come with their result.
  MessageIndex.counting(this._client, this._room, this._queue)
    : _withIgnored = false,
      _countsVotes = true;

  final MatrixClient _client;
  final Room _room;
  final ActionQueue? _queue;

  /// Also what people wrote who are ignored. Never for something to be shown.
  final bool _withIgnored;
  final bool _countsVotes;

  final _entries = <String, _Entry>{};
  final _edits = <String, Set<String>>{};
  final _reactions = <String, Set<String>>{};

  /// What shows something of a message: its answers, and the ends of a poll.
  final _answers = <String, Set<String>>{};
  final _threads = <String, Set<String>>{};

  /// The votes for each poll among the events, with its ends.
  final _polled = <String, Set<String>>{};

  /// The same from [addVotes], which are not among the events or were not.
  final _fetchedVotes = <String, Map<String, _Entry>>{};
  final _pollOfFetched = <String, String>{};

  /// What the user chooses at this moment, see [choose].
  final _chosen = <String, PollVote>{};
  final _voteStates = <String, PollVotesState>{};

  /// Edits of polls that were in time when all votes were here. A gap does not
  /// take them back; one that comes after it has to wait for the votes.
  final _inTime = <String>{};

  /// Polls with an edit that came with a sync that is not read to its end.
  final _undecided = <String>{};
  final _dirtyPolls = <String>{};
  final _ballots = <String, _Ballot>{};

  /// The symbols of each message in the order they are shown.
  final _symbols = <String, List<String>>{};
  late var _names = RoomNames(_room);

  /// Of how many members the SDK had the names when they were read.
  late var _memberCount = _membersHere;

  /// Own events under the ID they had before the server accepted them.
  final _sentIds = <String, String>{};

  /// The other way round. The SDK forgets it when an event is deleted.
  final _firstIds = <String, String>{};
  final _fetched = <String, FetchedMessage?>{};
  final _deleted = <String, Event>{};

  /// Without its content a deleted edit looks like a deleted message, and so
  /// does a vote that could not be opened.
  final _deletedOthers = <String>{};
  final _fetchedProtection = <String, Protection>{};

  /// Fetched polls that were changed. Only their votes tell whether in time.
  final doubtedPolls = <String>{};
  final _dirty = <String>{};
  var _round = 0;
  var _events = const <Event>[];

  /// The events of people who are ignored, each with the place of the next
  /// older one among [_events]. The user, or somebody else, can have read up to
  /// one of them.
  final _hidden = <String, int>{};

  /// Newest first. A new list if something has changed.
  List<Message> messages = const [];

  /// Messages that are answered or pinned and neither among the events nor
  /// passed to [addFetched].
  final wanted = <String>{};

  /// People whose membership the SDK has not loaded.
  final unknownPeople = <String>{};

  String get _me => _client.userID!;

  String _now(String id) => _sentIds[id] ?? id;

  String _name(String userId) {
    if (_room.getState(EventTypes.RoomMember, userId) == null) {
      unknownPeople.add(userId);
    }
    return _names.of(userId);
  }

  /// Nobody has to be told apart from the user, whose own messages stand on
  /// the other side.
  bool _isNameShared(String userId) => userId != _me && _names.isShared(userId);

  Person person(String userId) => Person(userId, _name(userId));

  int get _membersHere => _room.states[EventTypes.RoomMember]?.length ?? 0;

  /// Reads the names again.
  void refreshNames() {
    final old = _names;
    _names = RoomNames(_room);
    _memberCount = _membersHere;
    // Somebody ignored may be known to be here now.
    if (_client.ignored.isNotEmpty) _dirtyPolls.addAll(_polled.keys);
    if (old.isSameIn(_names)) return;
    _dirty.addAll(_entries.keys);
    _hasNewReceipts = true;
  }

  /// Other people may delete messages now, and with that end polls.
  void refreshRights() {
    for (final MapEntry(key: id, value: entry) in _entries.entries) {
      if (entry.ends != null) _touch(id, entry);
    }
    for (final MapEntry(key: poll, value: votes) in _fetchedVotes.entries) {
      if (votes.values.any((e) => e.ends != null)) _dirtyPolls.add(poll);
    }
    for (final MapEntry(key: id, value: fetched) in _fetched.entries) {
      if (fetched != null && _endedBy(fetched.event) != null) _touchShowing(id);
    }
  }

  /// Looks again at messages of which nothing showed who wrote them. Their key
  /// can still come from the device of the sender.
  void refreshProtection() {
    const open = {Protection.unconfirmed, Protection.restored};
    final seen = <(Object?, String), Protection>{};
    for (final MapEntry(key: id, value: entry) in <MapEntry<String, _Entry>>[
      ..._entries.entries,
      for (final votes in _fetchedVotes.values) ...votes.entries,
    ]) {
      final source = entry.event.originalSource;
      if (!open.contains(entry.protection) || source == null) {
        continue;
      }
      final key = (source.content['session_id'], entry.event.senderId);
      if ((seen[key] ??= _client.protectionOf(entry.event)) !=
          entry.protection) {
        entry.protection = null;
        _touch(id, entry);
      }
    }
    for (final MapEntry(key: id, value: fetched) in _fetched.entries) {
      final before = _fetchedProtection[id];
      if (open.contains(before) &&
          fetched != null &&
          _client.protectionOf(fetched.event) != before) {
        _touchShowing(id);
      }
    }
  }

  void addFetched(String id, FetchedMessage? message) {
    _fetched[id] = message;
    wanted.remove(id);
    // An end that is only quoted changes with its poll too.
    if (message != null) {
      if (_endedBy(message.event) case final poll?) {
        (_answers[_now(poll)] ??= {}).add(id);
      }
    }
    _touchShowing(id);
  }

  /// Takes in votes and ends of the poll [id] that the server has named.
  void addVotes(String id, Iterable<Event> events) {
    final votes = _fetchedVotes[id] ??= {};
    for (final event in events) {
      final entry = _Entry(event);
      if (entry.poll != id) {
        // Once it was opened it turned out to be something else.
        votes.remove(event.eventId);
        continue;
      }
      // Here, where they come in parts, and not all in one frame at the end.
      entry
        ..protection = _client.protectionOf(event)
        ..choice;
      votes[event.eventId] = entry;
      _pollOfFetched[event.eventId] = id;
    }
    _dirtyPolls.add(id);
  }

  /// The server has named all votes for the poll [id], and only [named]. Others
  /// that it had named before were deleted meanwhile.
  void keepVotes(String id, Set<String> named) =>
      _fetchedVotes[id]?.removeWhere((vote, _) => !named.contains(vote));

  /// Fetched votes that the key [sessionId] may open, by their poll.
  Map<String, List<Event>> unreadableVotes(String sessionId) => {
    for (final MapEntry(key: poll, value: votes) in _fetchedVotes.entries)
      poll: [
        for (final entry in votes.values)
          if (entry.event.type == EventTypes.Encrypted &&
              entry.event.content['session_id'] == sessionId)
            entry.event,
      ],
  };

  /// Whether all votes for the poll [id] are here. One that is not sent has
  /// none.
  PollVotesState votesOf(String id) =>
      _voteStates[_now(id)] ??
      (isEventId(_now(id)) ? PollVotesState.waiting : PollVotesState.complete);

  void setVotes(String id, PollVotesState state) {
    if (votesOf(id) == state) return;
    _voteStates[id] = state;
    _dirtyPolls.add(id);
  }

  /// The user has chosen [optionIds] in the poll [id], and that is no event yet.
  /// Until it is null again it counts as their newest vote.
  void choose(String id, List<String>? optionIds) {
    final poll = _now(id);
    optionIds == null
        ? _chosen.remove(poll)
        : _chosen[poll] = PollVote(
            id: '',
            senderId: _me,
            time: DateTime.now(),
            optionIds: optionIds,
            isSent: false,
          );
    _dirtyPolls.add(poll);
  }

  /// Own votes for the poll [id] that the server has not accepted.
  List<Event> unsentVotes(String id) => [
    for (final entry in _ownRelations(_polled[_now(id)]))
      if (!entry.status.isSent && entry.ends == null) entry.event,
  ];

  /// The own word that the poll [id] is over, if the server has not accepted it.
  Event? unsentEnd(String id) =>
      _ownRelations(_polled[_now(id)])
          .where((e) => !e.status.isSent && e.ends != null)
          .firstOrNull
          ?.event;

  /// What the own votes say that the server has. Null if nobody here can tell:
  /// newer ones can be missing, or the newest one does not count.
  Set<String>? sentChoice(String id) {
    final (event, poll) = _pollAt(id);
    if (event == null || poll == null || !_knowsVotes(id)) return null;
    final protection = _entries[_now(id)]!.shown!.protection;
    final (:votes, :ends, closedAt: _) = _ballotOf(event, protection);
    final tally = countPoll(
      poll,
      ownId: _me,
      ofPoll: protection,
      votes: votes.where((v) => v.isSent && v.senderId == _me),
      ends: ends,
    );
    return tally.ownProblem == null ? tally.ownOptionIds : null;
  }

  /// What stands against another version of the poll [id].
  PollBarrier? changeBarrier(String id) {
    final (event, poll) = _pollAt(id);
    if (event == null || poll == null) return PollBarrier.unknown;
    final protection = _entries[_now(id)]!.shown!.protection;
    final (:votes, :ends, :closedAt) = _ballotOf(event, protection);
    if (ends.any((end) => end.counts(protection))) return PollBarrier.ended;
    // An own one that waits will be there before the change.
    if (closedAt != null || votes.any((vote) => !vote.isSent)) {
      return PollBarrier.voted;
    }
    return _knowsVotes(id) ? null : PollBarrier.unknown;
  }

  (Event?, PollContent?) _pollAt(String id) {
    final entry = _entries[_now(id)];
    return switch (entry?.message?.content) {
      final PollContent poll => (entry!.event, poll),
      _ => (null, null),
    };
  }

  /// Whether no vote is known to be missing: everything is here that came after
  /// the poll [id], or the server has named all. While a sync is read there can
  /// be a gap that nobody knows of yet; a vote can come before a change at any
  /// moment anyway.
  bool _knowsVotes(String id) =>
      (_entries[_now(id)]?.isInRow ?? false) ||
      votesOf(id) == PollVotesState.complete;

  /// Votes may have been left out since they were asked for.
  void doubtVotes() {
    _dirtyPolls.addAll(_voteStates.keys);
    _voteStates.clear();
  }

  /// Keys have arrived that may open fetched messages.
  void forgetUnreadable() {
    _fetched.removeWhere((id, message) {
      final isUnreadable =
          message?.event.type == EventTypes.Encrypted && !_isDeleted(id);
      if (isUnreadable) _touchShowing(id);
      return isUnreadable;
    });
  }

  /// Takes in [events], newest first, and what is stored to be done. Between
  /// the first [inRow] of them none is missing, which are all without it.
  void update(List<Event> events, {int? inRow}) {
    if (!_client.isReadingSync) {
      _dirtyPolls.addAll(_undecided);
      _undecided.clear();
    }
    // The SDK also loads members without a word, and one of them can have the
    // name of somebody who is shown.
    if (_memberCount != _membersHere) refreshNames();
    final hasNewOrder = _read(events, inRow ?? events.length);
    if (hasNewOrder || _hasNewReceipts) _readReceipts();
    _readActions();
    // Once for all votes that came together.
    for (final poll in _dirtyPolls) {
      _dirty.add(poll);
      _touchShowing(poll);
    }
    _dirtyPolls.clear();
    if (_dirty.isEmpty && !hasNewOrder) return;
    _ballots.clear();
    // Both steps for all of them, because messages show each other.
    for (final id in _dirty) {
      _entries[id]?.shown = null;
    }
    var hasChanged = hasNewOrder;
    for (final id in _dirty) {
      final entry = _entries[id];
      if (entry == null || entry.kind != _Kind.message) continue;
      final next = _build(id, entry);
      if (next == entry.message) continue;
      entry.message = next;
      hasChanged = true;
    }
    _dirty.clear();
    if (!hasChanged) return;
    messages = [for (final event in _events) ?_entries[event.eventId]?.message];
  }

  /// What an ignored moderator deletes stays deleted.
  bool _isIgnored(Event event) =>
      !_withIgnored &&
      _client.ignored.contains(event.senderId) &&
      (event.stateKey == null || livePlaceTypes.contains(event.type)) &&
      event.type != EventTypes.Redaction;

  /// The user ignores other people than before.
  void refreshIgnored() {
    _dirty.addAll(_entries.keys);
    _hasNewReceipts = true;
  }

  bool _read(List<Event> events, int inRow) {
    _round++;
    final before = _events;
    _hidden.clear();
    _events = <Event>[];
    var shownInRow = 0;
    for (final (i, event) in events.indexed) {
      if (i == inRow) shownInRow = _events.length;
      if (_client.isCancelled(event)) continue;
      if (_isIgnored(event)) {
        _hidden[event.eventId] = _events.length;
      } else {
        _events.add(event);
      }
    }
    if (inRow >= events.length) shownInRow = _events.length;
    var hasNewOrder = before.length != _events.length;
    for (final (i, event) in _events.indexed) {
      hasNewOrder = hasNewOrder || before[i].eventId != event.eventId;
      var entry = _entries[event.eventId];
      if (entry == null || !entry.isStill(event)) {
        final old = entry;
        if (old != null) _unlink(old);
        if (const {_Kind.edit, _Kind.other}.contains(old?.kind) &&
            event.redacted) {
          _deletedOthers.add(event.eventId);
        }
        entry = _entries[event.eventId] = _Entry(
          event,
          kind: _deletedOthers.contains(event.eventId) ? _Kind.other : null,
          wasIn: event.redacted ? old?.thread ?? _threadOfDeleted(event) : null,
        );
        if (old != null) {
          entry
            ..readBy = old.readBy
            ..actions = old.actions
            // Kept, so that an equal one is not a new object.
            ..message = entry.kind == _Kind.message ? old.message : null;
          hasNewOrder = hasNewOrder || old.kind != entry.kind;
        }
        _link(entry);
      }
      entry
        ..position = i
        ..isInRow = i < shownInRow
        ..round = _round;
    }
    if (_entries.length > _events.length) {
      _entries.removeWhere((id, entry) {
        if (entry.round == _round) return false;
        _unlink(entry);
        return true;
      });
    }
    return hasNewOrder;
  }

  void _link(_Entry entry) {
    final event = entry.event;
    final id = event.eventId as String;
    final transaction = event.transactionId;
    if (transaction != null &&
        transaction != id &&
        event.senderId == _me &&
        // The server could give the same one to several.
        (_sentIds[transaction] == id ||
            !_entries.containsKey(_sentIds[transaction]))) {
      _sentIds[transaction] = id;
      _firstIds[id] = transaction;
      for (final relations in [
        _edits,
        _reactions,
        _answers,
        _threads,
        _polled,
      ]) {
        final early = relations.remove(transaction);
        if (early != null) (relations[id] ??= {}).addAll(early);
      }
      if (_chosen.remove(transaction) case final vote?) _chosen[id] = vote;
      for (final other in _threads[id] ?? const <String>{}) {
        _dirty.add(other);
        _touchShowing(other);
      }
      if (_symbols.remove(transaction) case final order?) _symbols[id] = order;
    }
    if (event.type == EventTypes.Redaction && event.redacts != null) {
      _deleted[event.redacts!] = event;
      _touchShowing(event.redacts!);
      if (_pollOfFetched[event.redacts] case final poll?) _dirtyPolls.add(poll);
    }
    _relations(entry)?.add(id);
    if (entry.poll case final poll?) (_polled[_now(poll)] ??= {}).add(id);
    for (final other in _shownIn(entry)) {
      (_answers[_now(other)] ??= {}).add(id);
    }
    if (entry.thread case final root?) (_threads[_now(root)] ??= {}).add(id);
    _touch(id, entry);
  }

  void _unlink(_Entry entry) {
    final id = entry.event.eventId as String;
    _relations(entry)?.remove(id);
    if (entry.poll case final poll?) _polled[_now(poll)]?.remove(id);
    for (final other in _shownIn(entry)) {
      _answers[_now(other)]?.remove(id);
    }
    if (entry.thread case final root?) _threads[_now(root)]?.remove(id);
    _touch(id, entry);
  }

  /// The messages of which [entry] shows something, or their lane.
  Set<String> _shownIn(_Entry entry) => {
    ?entry.answers,
    ?entry.ends,
    if (entry.kind == _Kind.message) ?entry.about,
  };

  /// The lane of an event. What is about another one stands beside it, at most
  /// three steps away, as on the server. Null if nobody here can tell.
  _Lane? _laneOf(String id) {
    var next = id;
    for (var steps = 0; steps < 4; steps++) {
      final entry = _entries[next];
      if (entry == null) return null;
      if (entry.thread case final root?) return (root: _now(root));
      final about = entry.about;
      if (about == null) {
        // What was no message says nothing any more once it is deleted.
        final isForgotten = entry.isRedacted && entry.kind != _Kind.message;
        return isForgotten ? null : (root: null);
      }
      next = _now(about);
    }
    return null;
  }

  /// Where the event [id] is or, if it is not shown, the next older one. Null
  /// if it is not here.
  int? _placeOf(String id) => _entries[id]?.position ?? _hidden[id];

  /// Whether the sender of [entry] has read what is above it in its lane. Only
  /// who writes there has: old messages are changed, deleted and reacted to
  /// anywhere, polls ended, and a scheduled one goes out when nobody is there.
  /// Without its content nobody can tell in which lane it was.
  static bool _showsReading(_Entry entry) =>
      entry.kind == _Kind.message &&
      entry.ends == null &&
      entry.status.isSent &&
      !entry.isRedacted &&
      delayIdOf(entry.event) == null;

  Set<String>? _relations(_Entry entry) => entry.target == null
      ? null
      : switch (entry.kind) {
          _Kind.edit => _edits[_now(entry.target!)] ??= {},
          _Kind.reaction => _reactions[_now(entry.target!)] ??= {},
          _ => null,
        };

  /// Everything that shows [entry] has to be built again.
  void _touch(String id, _Entry entry) {
    if (entry.poll case final poll?) _dirtyPolls.add(_now(poll));
    final shownBy = switch (entry.kind) {
      _Kind.edit || _Kind.reaction => _now(entry.target ?? id),
      _ => id,
    };
    _dirty.add(shownBy);
    _touchShowing(shownBy);
  }

  /// What shows something of the message [id] has to be built again: its
  /// answers, and the ends of a poll with the answers to them. Nothing goes
  /// further than that.
  void _touchShowing(String id) {
    for (final other in _answers[id] ?? const <String>{}) {
      _dirty.add(other);
      final fetched = _fetched[other]?.event;
      final ends =
          _entries[other]?.ends ?? (fetched == null ? null : _endedBy(fetched));
      if (ends != null) _dirty.addAll(_answers[other] ?? const {});
    }
  }

  String? _threadOfDeleted(Event event) =>
      _client.store.threads.ofDeleted(_room.id, event.eventId);

  bool _isDeleted(String id) => _deleted.containsKey(id);

  Protection _protectionOf(_Entry entry) =>
      entry.protection = _client.protectionOf(entry.event);

  _Shown _shownOf(String id, _Entry entry) {
    final deletion = entry.actions
        .where((a) => a.kind == ChangeKind.delete)
        .where((a) => a.delivery == Delivery.sending)
        .firstOrNull;
    return entry.shown ??= deletion != null && !entry.isRedacted
        ? _deletedBy(_me, deletion.text)
        : _show(entry.event, _protectionOf(entry), [
            for (final edit in _edits[id] ?? const <String>{}) ?_entries[edit],
          ]);
  }

  /// The votes for the poll [event], from the events and from the server.
  _Ballot _ballotOf(Event event, Protection ofPoll) =>
      _ballots[event.eventId] ??= () {
        final id = event.eventId as String;
        final entries = {
          ...?_fetchedVotes[id],
          for (final vote in _polled[id] ?? const <String>{})
            vote: ?_entries[vote],
        };
        final votes = <PollVote>[];
        final ends = <PollEnd>[];
        for (final MapEntry(key: id, value: entry) in entries.entries) {
          final vote = entry.event;
          if (_isDeleted(id) || entry.status.isError || _isIgnored(vote)) {
            continue;
          }
          // What is being chosen takes the place of what waits.
          if (_chosen.containsKey(event.eventId) &&
              !entry.status.isSent &&
              entry.ends == null) {
            continue;
          }
          final protection = entry.protection ??= _client.protectionOf(vote);
          if (!pollEndTypes.contains(vote.type)) {
            votes.add(
              PollVote(
                id: id,
                senderId: vote.senderId,
                time: vote.originServerTs,
                optionIds: entry.choice,
                protection: protection,
                isSent: entry.status.isSent,
              ),
            );
          } else if (entry.status.isSent) {
            ends.add(
              PollEnd(
                id: id,
                time: vote.originServerTs,
                isAllowed: _mayEnd(vote.senderId, event.senderId),
                protection: protection,
              ),
            );
          }
        }
        if (_chosen[id] case final vote?) votes.add(vote);
        return (
          votes: votes,
          ends: ends,
          closedAt: lastChangeOfPoll(ofPoll: ofPoll, votes: votes, ends: ends),
        );
      }();

  /// Whether the author may still have changed the [poll] with [edit]. Null if
  /// that is not known, because votes can be missing: then the first version
  /// stays.
  ///
  /// Where all is here that came after the poll, no vote is missing. The server
  /// is asked all the same once somebody looks at it.
  bool? _isInTime(Event edit, Event poll, Protection ofPoll) {
    final id = poll.eventId as String;
    final closedAt = _ballotOf(poll, ofPoll).closedAt;
    if (closedAt != null && !edit.originServerTs.isBefore(closedAt)) {
      return false;
    }
    if (_inTime.contains(edit.eventId)) return true;
    // The events of a sync come before the word that there is a gap.
    if (_countsVotes && _client.isReadingSync) {
      _undecided.add(id);
      return null;
    }
    final entry = _entries[id];
    if (entry != null && entry.isInRow ||
        votesOf(id) == PollVotesState.complete) {
      _inTime.add(edit.eventId as String);
      return true;
    }
    if (_fetched.containsKey(id)) doubtedPolls.add(id);
    return null;
  }

  /// Somebody ignored was here and may have voted. Their membership is asked
  /// for if it is not loaded.
  bool get _hasIgnored {
    var result = false;
    for (final id in _client.ignored) {
      final member = _room.getState(EventTypes.RoomMember, id);
      if (member == null) {
        unknownPeople.add(id);
      } else if (member.content['membership'] != 'invite') {
        result = true;
      }
    }
    return result;
  }

  MessageContent _withResult(Event event, _Shown shown) {
    final poll = shown.content;
    if (!_countsVotes || poll is! PollContent) return poll;
    final (:votes, :ends, closedAt: _) = _ballotOf(event, shown.protection);
    final tally = countPoll(
      poll,
      ownId: _me,
      ofPoll: shown.protection,
      votes: votes,
      ends: ends,
      leavesOutIgnored: _hasIgnored,
      isEnding: switch (unsentEnd(event.eventId)) {
        final end? => !end.status.isError,
        null => false,
      },
      state: votesOf(event.eventId),
    );
    return poll.withVotes(tally, wasChangedLate: poll.wasChangedLate);
  }

  _Shown _deletedBy(String userId, Object? reason) => (
    content: _redacted({
      'sender': userId,
      'content': {'reason': reason},
    }),
    protection: Protection.unconfirmed,
    edit: null,
    mentionsMe: false,
  );

  /// Only the sender can change a message, and only as safely as it was
  /// written. Otherwise the server could replace the words of a confirmed
  /// message by its own.
  _Shown _show(Event event, Protection protection, List<_Entry> edits) {
    if (event.redacted) {
      return (
        content: _redacted(event.unsigned?['redacted_because']),
        protection: protection,
        edit: null,
        mentionsMe: false,
      );
    }
    _Entry? newest;
    _Entry? hidden;
    var wasChangedLate = false;
    final isPoll = pollTypes.contains(event.type);
    if (shownTypes.contains(event.type) && event.type != EventTypes.Encrypted) {
      for (final edit in edits) {
        final isReadable = edit.event.type != EventTypes.Encrypted;
        if (edit.event.senderId != event.senderId ||
            edit.isRedacted ||
            edit.status.isError ||
            isReadable && edit.event.type != event.type) {
          continue;
        }
        final isAllowed =
            isReadable &&
            _protectionOf(edit).index >= protection.index &&
            _keepsKind(edit.event, event);
        final isInTime = isPoll && isAllowed
            ? _isInTime(edit.event, event, protection)
            : isAllowed;
        if (isAllowed && isInTime == false) {
          wasChangedLate = true;
        } else if (isInTime ?? false) {
          if (newest == null || _isNewer(edit, newest)) newest = edit;
        } else if (hidden == null || _isNewer(edit, hidden)) {
          hidden = edit;
        }
      }
    }
    final hidesNewer =
        hidden != null && (newest == null || _isNewer(hidden, newest));
    final last = hidesNewer ? hidden : newest;
    final content = newest == null ? event.content : _newContent(newest.event)!;
    final isAnswer = answeredBy(event) != null;
    return (
      content: event.type == EventTypes.Encrypted
          ? const UndecryptableContent()
          : switch (_contentOf(
              event,
              isAnswer: isAnswer,
              edited: newest == null ? null : content,
              source: newest?.event ?? event,
            )) {
              final PollContent poll when wasChangedLate => poll.withVotes(
                null,
                wasChangedLate: true,
              ),
              final other => other,
            },
      protection: protection,
      edit: last == null
          ? null
          : MessageEdit(last.event.originServerTs, hidesNewer: hidesNewer),
      mentionsMe: _mentionsMe(event, content),
    );
  }

  /// By the server's clock, which orders edits for every app. One that is not
  /// sent yet is the newest.
  static bool _isNewer(_Entry a, _Entry b) {
    if (a.status.isSent != b.status.isSent) return !a.status.isSent;
    final order = a.event.originServerTs.compareTo(b.event.originServerTs);
    return order > 0 ||
        order == 0 && a.event.eventId.compareTo(b.event.eventId) > 0;
  }

  /// Whether [edit] gives [event] a new text, by the same rules as [_show].
  static bool _counts(
    Event edit,
    Event event,
    Protection Function() ofEdit,
    Protection ofEvent,
  ) =>
      edit.senderId == event.senderId &&
      !edit.redacted &&
      edit.type == event.type &&
      !edit.status.isError &&
      ofEdit().index >= ofEvent.index &&
      _keepsKind(edit, event);

  /// Whether an edit leaves what the message is: a poll stays one, and the same
  /// file. An own message has its file under another name until it comes back
  /// from the server.
  static bool _keepsKind(Event edit, Event event) {
    if (!edit.status.isSynced || !event.status.isSynced) return true;
    final (before, after) = (event.content, _newContent(edit)!);
    if (pollTypes.contains(event.type)) return pollIn(after) != null;
    if (event.type != EventTypes.Message) return false;
    return hasSameFile(before, after) &&
        isPlace(before) == isPlace(after) &&
        (!isPlace(after) || placeIn(after) != null);
  }

  /// Somebody who may end the poll of [author]: they, or whoever may delete the
  /// messages of others. Only the rights of now are known.
  bool _mayEnd(String userId, String author) =>
      userId == author ||
      _room.getPowerLevelByUserId(UserId(userId)) >=
          PowerLevel(
            _room
                    .getState(EventTypes.RoomPowerLevels)
                    ?.content
                    .tryGet<int>('redact') ??
                PowerLevel.defaultModeratorLevel,
          );

  /// The server cannot end an encrypted poll, and no bystander any. The text
  /// that comes with an end is not shown: it names a winner.
  MessageContent _endOf(Event event) {
    final pollId = _endedBy(event);
    if (pollId == null) return const UnsupportedContent();
    final id = _now(pollId);
    // Only a poll is built. Ends can name each other, also in a circle.
    final known = _entries[id]?.event ?? _fetched[id]?.event;
    if (known != null && !pollTypes.contains(known.type)) {
      return PollEndedContent(pollId: id);
    }
    final poll = reference(pollId);
    return switch (poll.message) {
      Message(
        content: PollContent(:final question),
        :final senderId,
        :final protection,
      ) =>
        PollEndedContent(
          pollId: poll.id,
          question: question,
          isConfirmed:
              _mayEnd(event.senderId, senderId) &&
              _client.protectionOf(event).index >= protection.index,
        ),
      _ => PollEndedContent(pollId: poll.id),
    };
  }

  /// Of an attachment only the caption can be [edited]. A preview of a link is
  /// looked for only with the [source] of these words, the message or an edit.
  MessageContent _contentOf(
    Event event, {
    required bool isAnswer,
    Map<String, Object?>? edited,
    Event? source,
  }) {
    final eventType = event.type;
    var content = event.content;
    if (isLivePlace(event)) return const LivePlaceContent();
    if (pollEndTypes.contains(eventType)) return _endOf(event);
    if (pollTypes.contains(eventType)) {
      return pollIn(edited ?? content) ?? const UnsupportedContent();
    }
    if (eventType == EventTypes.Sticker) {
      return stickerIn(content, isChatEncrypted: _client.isEncrypted(_room)) ??
          const UnsupportedContent();
    }
    if (eventType == EventTypes.Message) {
      final attachment = attachmentIn(
        content,
        isChatEncrypted: _client.isEncrypted(_room),
        isAnswer: isAnswer,
      );
      if (attachment != null) {
        return edited == null
            ? attachment
            : attachment.withCaption(captionIn(edited));
      }
    }
    content = edited ?? content;
    if (placeIn(content) case final place?) return place;
    final type = content['msgtype'];
    if (eventType != EventTypes.Message ||
        type is String && !_textTypes.contains(type)) {
      return const UnsupportedContent();
    }
    final all = cleanText(content['body']);
    final text = isAnswer ? withoutQuote(all) : all;
    final found = source == null
        ? null
        : _previewIn(event, content, text, source);
    return TextContent(text, preview: found?.preview);
  }

  /// None on a workplace device. If the message or the edit was encrypted, so
  /// has to be the picture.
  FoundPreview? _previewIn(
    Event event,
    Map<String, Object?> content,
    String text,
    Event source,
  ) => _client.limits != null
      ? null
      : linkPreviewIn(
          content,
          text,
          source: source.eventId,
          isChatEncrypted:
              event.originalSource != null ||
              source.originalSource != null ||
              _client.isEncrypted(_room),
        );

  /// The preview that is shown now and came with [source], looked at again:
  /// the chat can be encrypted by now.
  FoundPreview? previewFrom(String source) {
    final entry = _entries[_now(source)];
    if (entry == null) return null;
    final isEdit = entry.kind == _Kind.edit;
    final id = isEdit ? entry.target! : source;
    final event = messageEvent(id);
    final shown = message(id)?.content;
    if (event == null ||
        shown is! TextContent ||
        shown.preview?.source != entry.event.eventId) {
      return null;
    }
    final content = isEdit ? _newContent(entry.event)! : entry.event.content;
    return _previewIn(event, content, shown.text, entry.event);
  }

  RedactedContent _redacted(Object? because) {
    if (because is! Map) return const RedactedContent();
    final by = because['sender'];
    final content = because['content'];
    // On one line: it stands beside our own words.
    final reason = cleanLines(
      content is Map ? content['reason'] : null,
      maxReason,
    )?.replaceAll('\n', ' ');
    final byId = by is String && by.isNotEmpty ? by : null;
    return RedactedContent(
      byId: byId,
      byName: byId == null ? null : _name(byId),
      reason: reason,
    );
  }

  bool _mentionsMe(Event event, Map<String, Object?> content) {
    if (event.senderId == _me) return false;
    final mentions = content['m.mentions'];
    if (mentions is! Map) return false;
    final people = mentions['user_ids'];
    return people is List && people.contains(_me) ||
        mentions['room'] == true && _room.canSendNotification(event.senderId);
  }

  Message _build(String id, _Entry entry) {
    final event = entry.event;
    final shown = _shownOf(id, entry);
    final isDeleted = shown.content is RedactedContent;
    final answered = entry.answers;
    return Message(
      id: id,
      key: _keyOf(event),
      senderId: event.senderId,
      senderName: _name(event.senderId),
      isNameShared: _isNameShared(event.senderId),
      time: event.originServerTs,
      content: _withResult(event, shown),
      protection: shown.protection,
      delivery: event.senderId != _me ? null : _deliveryOf(entry.status),
      edit: shown.edit,
      mentionsMe: shown.mentionsMe,
      replyTo: isDeleted || answered == null || _now(answered) == id
          ? null
          : reference(answered),
      threadId: _laneOf(id)?.root,
      reactions: isDeleted ? const [] : _reactionsOn(id),
      readBy: entry.readBy,
      pending: isDeleted ? entry.actions : _pendingOn(id, entry),
    );
  }

  String? _nowThread(String? root) => root == null ? null : _now(root);

  /// The first ID of an own message, unless another one has it.
  String _keyOf(Event event) => _firstIds[event.eventId] ?? event.eventId;

  static Delivery _deliveryOf(EventStatus status) => status.isError
      ? Delivery.failed
      : status.isSending
      ? Delivery.sending
      : Delivery.sent;

  /// The message [id] for one that answers it, or as a pinned one. It names no
  /// answered message itself, and an end looks only at a poll, see [_endOf]. So
  /// there is no circle. With [isWanted] it is fetched if it is not here.
  MessageReference reference(String id, {bool isWanted = true}) {
    final now = _now(id);
    final entry = _entries[now];
    if (entry != null) {
      return entry.kind != _Kind.message
          ? MessageReference(now, ReferenceState.missing)
          : _found(now, entry.event, _shownOf(now, entry), _laneOf(now)?.root);
    }
    if (!isEventId(now)) return MessageReference(now, ReferenceState.missing);
    if (!_fetched.containsKey(now)) {
      if (isWanted) wanted.add(now);
      return MessageReference(now, ReferenceState.notLoaded);
    }
    final fetched = _fetched[now];
    if (fetched == null ||
        _isIgnored(fetched.event) ||
        _kindOf(fetched.event) != _Kind.message) {
      return MessageReference(now, ReferenceState.missing);
    }
    final event = fetched.event;
    final protection = _fetchedProtection[now] = _client.protectionOf(event);
    final deletion = _deleted[now];
    return _found(
      now,
      event,
      deletion != null && !event.redacted
          ? _deletedBy(deletion.senderId, deletion.content['reason'])
          : _show(event, protection, [
              for (final edit in fetched.edits)
                if (relatedTo(edit, RelationshipTypes.edit) == now &&
                    _kindOf(edit) == _Kind.edit &&
                    !_isDeleted(edit.eventId))
                  _Entry(edit),
              for (final edit in _edits[now] ?? const <String>{})
                ?_entries[edit],
            ]),
      threadOf(event) ?? (event.redacted ? _threadOfDeleted(event) : null),
    );
  }

  MessageReference _found(
    String id,
    Event event,
    _Shown shown,
    String? thread,
  ) => MessageReference(
    id,
    ReferenceState.found,
    Message(
      id: id,
      key: _keyOf(event),
      senderId: event.senderId,
      senderName: _name(event.senderId),
      isNameShared: _isNameShared(event.senderId),
      time: event.originServerTs,
      content: switch (shown.content) {
        TextContent(:final text) => TextContent(
          cleanText(text, _maxReferenceText),
        ),
        final AttachmentContent file => file.withCaption(
          cleanText(file.caption, _maxReferenceText),
        ),
        final other => other,
      },
      protection: shown.protection,
      delivery: event.senderId != _me ? null : _deliveryOf(event.status),
      edit: shown.edit,
      mentionsMe: shown.mentionsMe,
      threadId: _nowThread(thread),
    ),
  );

  List<Reaction> _reactionsOn(String id) {
    final entries = [
      for (final reaction in _reactions[id] ?? const <String>{})
        ?_entries[reaction],
    ]..sort((a, b) => b.position.compareTo(a.position));
    final groups = <String, (String, Map<String, Person>)>{};
    for (final entry in entries) {
      final symbol = entry.symbol;
      if (symbol == null || entry.isRedacted || entry.status.isError) continue;
      if (_isTakenBack(entry)) continue;
      final (_, people) = groups[sameSymbol(symbol)] ??= (symbol, {});
      final sender = entry.event.senderId as String;
      people[sender] ??= person(sender);
    }
    final order = _symbols[id] ??= []
      ..removeWhere((symbol) => !groups.containsKey(symbol));
    for (final symbol in groups.keys) {
      if (order.length >= _maxSymbols) break;
      if (!order.contains(symbol)) order.add(symbol);
    }
    return List.unmodifiable([
      for (final symbol in order)
        if (groups[symbol] case (final shown, final people))
          Reaction(shown, [...people.values], isMine: people.containsKey(_me)),
    ]);
  }

  bool _isTakenBack(_Entry reaction) =>
      reaction.event.senderId == _me &&
      (_queue?.of(_room.id) ?? const []).any(
        (a) =>
            a.kind == ActionKind.takeBackReaction &&
            !a.hasFailed &&
            a.target == reaction.event.eventId,
      );

  List<PendingChange> _pendingOn(String id, _Entry entry) => List.unmodifiable([
    for (final (kind, ids) in [
      (ChangeKind.edit, _edits[id]),
      (ChangeKind.reaction, _reactions[id]),
      // Another choice takes the place of one that failed.
      if (!_chosen.containsKey(id)) (ChangeKind.vote, _polled[id]),
    ])
      for (final own in ids ?? const <String>{})
        if (_entries[own] case final change?
            when change.event.senderId == _me &&
                // An end is a message of its own and says it itself.
                change.kind != _Kind.message &&
                !change.isRedacted &&
                !change.status.isSent)
          PendingChange(
            id: own,
            kind: kind,
            delivery: _deliveryOf(change.status),
            text: kind == ChangeKind.vote
                ? null
                : change.symbol ?? _wordsOf(_newContent(change.event) ?? {}),
          ),
    ...entry.actions,
  ]);

  static String _wordsOf(Map<String, Object?> content) => hasAttachment(content)
      ? captionIn(content)
      : pollIn(content)?.question ?? cleanText(content['body']);

  void _readActions() {
    final actions = <String, List<PendingChange>>{};
    for (final action in _queue?.of(_room.id) ?? const <StoredAction>[]) {
      final kind = switch (action.kind) {
        ActionKind.delete => ChangeKind.delete,
        ActionKind.takeBackReaction => ChangeKind.takeBackReaction,
        ActionKind.pin => ChangeKind.pin,
        ActionKind.unpin => ChangeKind.unpin,
        ActionKind.read || ActionKind.markUnread || ActionKind.vote => null,
      };
      if (kind == null) continue;
      final entry = _entries[action.target];
      final message = entry?.kind == _Kind.message
          ? action.target
          : entry?.target;
      if (message == null) continue;
      (actions[_now(message)] ??= []).add(
        PendingChange(
          id: action.id,
          kind: kind,
          delivery: action.hasFailed ? Delivery.failed : Delivery.sending,
          text: entry?.symbol ?? action.value,
        ),
      );
    }
    for (final id in {..._withActions, ...actions.keys}) {
      final entry = _entries[id];
      final next = actions[id] ?? const <PendingChange>[];
      if (entry == null || sameItems(entry.actions, next)) continue;
      entry.actions = List.unmodifiable(next);
      _touch(id, entry);
    }
    _withActions = {...actions.keys};
  }

  var _withActions = <String>{};

  var _withReceipts = <String>{};
  var _hasNewReceipts = true;

  /// The server has said how far somebody has read.
  void refreshReceipts() => _hasNewReceipts = true;

  /// Each person stands at the last message they have seen. A receipt for one
  /// lane says nothing about the others, so somebody who reads them one by one
  /// stands in each.
  void _readReceipts() {
    _hasNewReceipts = false;
    final read = <String, List<ReadReceipt>>{};
    final users = _readByOthers();
    if (users.isNotEmpty) {
      final shown = _shownAt({
        for (final lanes in users.values)
          for (final MapEntry(key: lane, value: at) in lanes.entries)
            (at.position, lane),
      });
      users.forEach((user, lanes) {
        final all = lanes.remove(null);
        var last = all == null ? null : shown[(all.position, null)];
        var time = all?.time;
        lanes.forEach((lane, at) {
          final id = shown[(at.position, lane)];
          if (id == null) return;
          if (last != null && _laneOf(last!) == lane) {
            // Further in the lane where the other one stands.
            last = id;
            time = at.time;
            return;
          }
          if (all != null && _entries[id]!.position >= all.position) return;
          (read[id] ??= []).add(ReadReceipt(person(user), at.time));
        });
        if (last case final id?) {
          (read[id] ??= []).add(ReadReceipt(person(user), time!));
        }
      });
    }
    for (final id in {..._withReceipts, ...read.keys}) {
      final next = read[id] ?? const <ReadReceipt>[];
      next.length < 2
          ? null
          : next.sort((a, b) {
              final order = a.time.compareTo(b.time);
              return order != 0 ? order : a.person.id.compareTo(b.person.id);
            });
      final entry = _entries[id];
      if (entry == null || sameItems(entry.readBy, next)) continue;
      entry.readBy = List.unmodifiable(next);
      _dirty.add(id);
    }
    _withReceipts = {...read.keys};
  }

  /// How far others have read, by person and lane. Null is for all lanes. Those
  /// of single lanes that say no more than the one for all are left out.
  Map<String, Map<_Lane?, _Read>> _readByOthers() {
    final state = _room.receiptState;
    final users = <String, Map<_Lane?, _Read>>{};
    for (final (lane, receipts) in <(_Lane?, LatestReceiptStateForTimeline)>[
      (null, state.global),
      if (state.mainThread case final main?) ((root: null), main),
      for (final MapEntry(:key, :value) in state.byThread.entries)
        ((root: _now(key)), value),
    ]) {
      for (final MapEntry(key: user, value: receipt)
          in receipts.otherUsers.entries) {
        final position = _placeOf(receipt.eventId);
        if (position == null || user == _me) continue;
        if (_client.ignored.contains(user)) continue;
        final before = users[user]?[lane];
        if (before == null || position < before.position) {
          (users[user] ??= {})[lane] = (
            position: position,
            time: receipt.timestamp,
          );
        }
      }
    }
    if (users.isEmpty) return users;
    // Whoever writes has read what is above in that lane, but their app may not
    // say so.
    final last = [
      for (final lanes in users.values) lanes[null]?.position ?? _events.length,
    ].reduce(max);
    for (final (i, event) in _events.take(last).indexed) {
      final lanes = users[event.senderId];
      if (lanes == null || !_showsReading(_entries[event.eventId]!)) continue;
      final lane = _laneOf(event.eventId);
      if (lane != null && i < (lanes[lane]?.position ?? _events.length)) {
        lanes[lane] = (position: i, time: event.originServerTs);
      }
    }
    for (final lanes in users.values) {
      final all = lanes[null];
      if (all == null) continue;
      lanes.removeWhere(
        (lane, at) => lane != null && at.position >= all.position,
      );
    }
    return users;
  }

  /// For each of [places] the message that somebody has seen last who has read
  /// up to there, in that lane or in all of them.
  Map<(int, _Lane?), String> _shownAt(Set<(int, _Lane?)> places) {
    final byPosition = <int, List<_Lane?>>{};
    for (final (position, lane) in places) {
      (byPosition[position] ??= []).add(lane);
    }
    final result = <(int, _Lane?), String>{};
    final last = <_Lane?, String>{};
    for (var i = _events.length - 1; i >= 0; i--) {
      final id = _events[i].eventId as String;
      if (_entries[id]?.kind == _Kind.message) {
        last[null] = id;
        last[_laneOf(id) ?? (root: null)] = id;
      }
      for (final lane in byPosition[i] ?? const <_Lane?>[]) {
        if (last[lane] case final id?) result[(i, lane)] = id;
      }
    }
    return result;
  }

  static Set<String> _ownIn(LatestReceiptStateForTimeline? receipts) => {
    ?receipts?.ownPrivate?.eventId,
    ?receipts?.ownPublic?.eventId,
  };

  /// The events up to which the own account has read everything, on any device.
  Set<String> get ownPositions => {
    ..._ownIn(_room.receiptState.global),
    ?_queue?.readHere(_room.id)[null],
  };

  /// The same for each lane on its own, by the first message of its thread. The
  /// mark for everything read knows no threads: other apps move it when only the
  /// main lane was read.
  Map<String?, Set<String>> get ownPositionsOf {
    final state = _room.receiptState;
    final result = <String?, Set<String>>{
      null: {..._ownIn(state.mainThread), _room.fullyRead},
    };
    for (final MapEntry(:key, :value) in state.byThread.entries) {
      final own = _ownIn(value);
      if (own.isNotEmpty) (result[_now(key)] ??= {}).addAll(own);
    }
    final here = _queue?.readHere(_room.id) ?? const <String?, String>{};
    for (final MapEntry(key: lane, value: id) in here.entries) {
      if (lane == null) continue;
      final root = lane == StoredAction.mainLane ? null : _now(lane);
      (result[root] ??= {}).add(id);
    }
    return result;
  }

  /// How far the user has read, on any device.
  Reading get reading {
    final result = Reading._();
    final all = ownPositions
        .map(_placeOf)
        .nonNulls
        .fold<int?>(
          null,
          (first, place) => first == null ? place : min(first, place),
        );
    final state = _room.receiptState;
    final known = <String?, Set<String>>{
      null: _ownIn(state.mainThread),
      for (final MapEntry(:key, :value) in state.byThread.entries)
        _now(key): _ownIn(value),
    };
    // Whether the server knows it, by lane.
    final lanesAt = <int, Map<String?, bool>>{};
    ownPositionsOf.forEach((root, ids) {
      for (final id in ids) {
        final place = _placeOf(id);
        if (place == null) continue;
        final isKnown = known[root]?.contains(id) ?? false;
        (lanesAt[place] ??= {}).update(
          root,
          (other) => other || isKnown,
          ifAbsent: () => isKnown,
        );
      }
    });
    final reached = <String?>{};
    final searched = <String?>{};
    int? first;
    var oldestUnread = -1;
    // One further, because everything that was read can be hidden.
    for (var i = 0; i <= _events.length; i++) {
      result.isAll = i == all;
      final here = lanesAt[i] ?? const <String?, bool>{};
      if (result.isAll || here.isNotEmpty) first ??= i;
      if (result.isAll) break;
      for (final MapEntry(key: root, value: isKnown) in here.entries) {
        reached.add(root);
        searched.remove(root);
        result.ended[root] ??= isKnown;
      }
      if (i == _events.length) break;
      final event = _events[i];
      final id = event.eventId as String;
      final lane = _laneOf(id);
      final message = _entries[id]?.message;
      if (lane != null && message != null && reached.contains(lane.root)) {
        result.upToOf[lane.root] ??= id;
      }
      final isNews =
          message != null &&
          !message.isMine &&
          message.content is! RedactedContent &&
          message.content.isNews;
      if (lane != null && result.ended.containsKey(lane.root)) {
        if (isNews && searched.remove(lane.root)) {
          result.answered[lane.root] = id;
        }
        continue;
      }
      if (event.senderId == _me) {
        if (lane != null && _showsReading(_entries[id]!)) {
          result.ended[lane.root] = false;
          if (event.transactionId != null) searched.add(lane.root);
        }
        continue;
      }
      if (isNews) {
        result.unread.add(message);
        oldestUnread = i;
      }
      if (_onlyLooksLikeNews(event)) result.others++;
    }
    if (first != null) {
      result.upTo = _events
          .skip(max(first, oldestUnread + 1))
          .map((e) => _entries[e.eventId])
          .where((e) => e?.kind == _Kind.message)
          .firstOrNull
          ?.event
          .eventId;
    }
    return result;
  }

  /// Whether the event [id] is among the events.
  bool has(String id) => _entries.containsKey(_now(id));

  /// The ID that the server gave to an own message, which has had another one
  /// before.
  String nowOf(String id) => _now(id);

  bool _onlyLooksLikeNews(Event event) =>
      event.senderId != _me &&
      !event.redacted &&
      (event.type == EventTypes.Encrypted || event.originalSource != null) &&
      relatedTo(event, RelationshipTypes.edit) == null &&
      !(_entries[event.eventId]?.message?.content.isNews ?? false);

  /// The event to name to the server when the user has read up to [messageId]:
  /// also the edits and reactions that follow it.
  String readTarget(String messageId) {
    final entry = _entries[_now(messageId)];
    if (entry == null) return messageId;
    var i = entry.position;
    while (i > 0 &&
        _events[i - 1].status.isSent &&
        _entries[_events[i - 1].eventId]?.kind != _Kind.message) {
      i--;
    }
    // An own one that is not sent has no place on the server.
    while (i < _events.length && !_events[i].status.isSent) {
      i++;
    }
    return i < _events.length ? _events[i].eventId : messageId;
  }

  /// The event to name to the server when only the lane [root] was read, up to
  /// [messageId]: the last message that is not deleted, or an edit or a reaction
  /// that follows it. The server refuses everything of another lane, and so
  /// deleted messages: it has forgotten their thread. Null if there is none.
  ///
  /// Fails if the message stands in another lane.
  String? readTargetIn(String? root, String messageId) {
    final entry = _entries[_now(messageId)]!;
    bool isHere(String id) => _laneOf(id) == (root: root);
    final lane = _laneOf(entry.event.eventId);
    if (entry.kind != _Kind.message || lane != null && lane.root != root) {
      throw const AccountException(AccountFailure.refused);
    }
    bool isUsable(_Entry other) =>
        other.status.isSent &&
        !other.isRedacted &&
        !_isDeleted(other.event.eventId) &&
        other.event.type != EventTypes.Redaction &&
        isHere(other.event.eventId);
    var i = entry.position;
    while (i < _events.length) {
      final other = _entries[_events[i].eventId]!;
      if (other.kind == _Kind.message && isUsable(other)) break;
      i++;
    }
    if (i == _events.length) return null;
    for (var next = i - 1; next >= 0; next--) {
      final other = _entries[_events[next].eventId]!;
      if (other.kind == _Kind.message) {
        // Those between were seen and are deleted, or of another lane.
        if (next < entry.position && isHere(other.event.eventId)) break;
      } else if (isUsable(other)) {
        i = next;
      }
    }
    return _events[i].eventId;
  }

  String? get newestSent =>
      _events.where((e) => e.status.isSent).firstOrNull?.eventId;

  /// The event of a message that is here.
  Event? messageEvent(String id) {
    final entry = _entries[_now(id)];
    return entry?.kind == _Kind.message ? entry!.event : null;
  }

  Message? message(String id) => _entries[_now(id)]?.message;

  /// The event of a message that can be answered, also a pinned one that is
  /// not among the events.
  Event? answerable(String id) {
    final now = _now(id);
    final event = messageEvent(now) ?? _fetched[now]?.event;
    return event == null || event.redacted || _isDeleted(now) ? null : event;
  }

  /// Whether [event], which can be answered, stands in the thread [root] or
  /// begins it.
  bool isInThread(Event event, String root) =>
      event.eventId == root ||
      _nowThread(threadOf(event)) == root ||
      _laneOf(event.eventId)?.root == root;

  /// The ID that a new message in the thread of [id] names. Null if no thread
  /// can begin there: the server refuses one below an edit, a reaction or a
  /// message that is in a thread itself. One that is not here can be right.
  String? threadRoot(String id) {
    final now = _now(id);
    final entry = _entries[now];
    if (entry == null) {
      final known = _fetched[now]?.event;
      final isWrong =
          known != null &&
          (_kindOf(known) != _Kind.message ||
              threadOf(known) != null ||
              aboutWhat(known) != null);
      return isEventId(now) && !isWrong ? now : null;
    }
    return entry.kind == _Kind.message &&
            entry.thread == null &&
            entry.about == null
        ? now
        : null;
  }

  /// Own reactions with [symbol] on a message, sent or not. Those that are
  /// being taken back only with [takenBack].
  List<Event> ownReactions(
    String id,
    String symbol, {
    bool takenBack = false,
  }) => [
    for (final entry in _ownRelations(_reactions[_now(id)]))
      if (entry.symbol case final other?
          when sameSymbol(other) == sameSymbol(symbol) &&
              _isTakenBack(entry) == takenBack)
        entry.event,
  ];

  /// Own changes of a message that the server has not accepted, and what was
  /// said about a poll.
  List<Event> unsentRelations(String id, {bool onlyEdits = false}) => [
    for (final ids in [
      _edits[_now(id)],
      if (!onlyEdits) ...[_reactions[_now(id)], _polled[_now(id)]],
    ])
      for (final entry in _ownRelations(ids))
        if (!entry.status.isSent) entry.event,
  ];

  /// Own messages in the thread that [id] begins which the server has not
  /// accepted, oldest first, each with its own changes.
  List<Event> unsentInThread(String id) {
    final waiting = [
      for (final entry in _ownRelations(_threads[_now(id)]))
        if (!entry.status.isSent) entry,
    ]..sort((a, b) => b.position.compareTo(a.position));
    return [
      for (final entry in waiting) ...[
        entry.event,
        ...unsentRelations(entry.event.eventId),
      ],
    ];
  }

  Iterable<_Entry> _ownRelations(Set<String>? ids) => (ids ?? const {})
      .map((id) => _entries[id])
      .nonNulls
      .where((e) => e.event.senderId == _me && !e.isRedacted);

  List<MessageVersion> versionsOf(String id) {
    final now = _now(id);
    final entry = _entries[now];
    if (entry == null || entry.kind != _Kind.message || entry.isRedacted) {
      return const [];
    }
    final protection = _protectionOf(entry);
    final edits = [
      for (final edit in _edits[now] ?? const <String>{})
        if (_entries[edit] case final edit?
            when _counts(
                  edit.event,
                  entry.event,
                  () => _protectionOf(edit),
                  protection,
                ) &&
                (!pollTypes.contains(entry.event.type) ||
                    (_isInTime(edit.event, entry.event, protection) ?? false)))
          edit,
    ]..sort((a, b) => _isNewer(a, b) ? 1 : -1);
    return [
      MessageVersion(
        _show(entry.event, protection, const []).content,
        entry.event.originServerTs,
        protection,
      ),
      for (final edit in edits)
        MessageVersion(
          _contentOf(
            entry.event,
            isAnswer: false,
            edited: _newContent(edit.event),
          ),
          edit.event.originServerTs,
          _protectionOf(edit),
        ),
    ];
  }
}

/// A single event without the others around it. Null if it is not a message.
Message? messageOf(MatrixClient client, Event event) =>
    (MessageIndex(client, event.room)..update([event])).messages.firstOrNull;

/// Whether [edit] gives the message [event] a new text. Both are opened. Of a
/// poll it cannot be told here, as only its votes say until when it can change.
bool isEditOf(MatrixClient client, Edited pair) =>
    !pollTypes.contains(pair.message.type) &&
    MessageIndex._counts(
      pair.edit,
      pair.message,
      () => client.protectionOf(pair.edit),
      client.protectionOf(pair.message),
    );

typedef Edited = ({Event edit, Event message});

/// What the message [event] says without its edits. Null if it is none.
MessageContent? contentOf(MatrixClient client, Event event) =>
    _kindOf(event) != _Kind.message || event.redacted
    ? null
    : event.type == EventTypes.Encrypted
    ? const UndecryptableContent()
    : MessageIndex(
        client,
        event.room,
      )._contentOf(event, isAnswer: answeredBy(event) != null);

/// Whether the last message of a chat can only be told with those before
/// [event].
bool needsOthers(Event event) =>
    event.redacted ||
    !newsTypes.contains(event.type) ||
    _kindOf(event) != _Kind.message;
