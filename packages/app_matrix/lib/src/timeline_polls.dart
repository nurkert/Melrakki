// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'quiet.dart';
import 'untrusted.dart';

/// Asks the server for the votes of the polls that somebody looks at. They are
/// kept in memory only, as long as the conversation is open.
final class TimelinePolls implements ChatPolls {
  TimelinePolls(this._client, this._room, this._index, this._publish);

  /// More events of one poll are not read, and its result says so.
  static const mostVotes = 5000;
  static const _pageSize = 100;

  /// A server may give less on a page than it is asked for, or nothing.
  static const _mostPages = 200;

  /// For so many keys at most the backup is asked for each poll.
  static const _mostKeys = 20;

  /// How long votes are opened before others get their turn.
  static const _atOnce = Duration(milliseconds: 6);

  final MatrixClient _client;
  final Room _room;
  final MessageIndex _index;
  final void Function() _publish;

  /// In the order they are asked for. One that failed stays until it is there.
  final _wanted = <String>{};
  Timer? _pause;
  var _isLimited = false;
  var _failures = 0;
  var _isLoading = false;
  var _isClosed = false;

  /// How often events may have been left out of the sync.
  var _gaps = 0;

  @override
  void loadVotes(String pollId) {
    final id = _index.nowOf(pollId);
    if (_isClosed ||
        !isEventId(id) ||
        _index.votesOf(id) != PollVotesState.waiting ||
        _index.message(id)?.content is! PollContent) {
      return;
    }
    if (_wanted.add(id)) unawaited(_loadAll());
  }

  /// Votes can be missing that were never in the sync.
  void onGap() {
    _gaps++;
    _index.doubtVotes();
  }

  /// The server can be reached again.
  void onOnline() {
    if (_isLimited) return;
    _failures = 0;
    _endPause();
    unawaited(_loadAll());
  }

  /// The key [sessionId] has arrived.
  Future<void> onKey(String sessionId) async {
    for (final MapEntry(key: poll, value: votes)
        in _index.unreadableVotes(sessionId).entries) {
      if (votes.isEmpty) continue;
      final (:opened, missing: _) = await _open(votes);
      if (_isClosed) return;
      _index.addVotes(poll, opened);
      _publish();
    }
  }

  void close() {
    _isClosed = true;
    _endPause();
  }

  void _endPause() {
    _pause?.cancel();
    _pause = null;
    _isLimited = false;
  }

  Future<void> _loadAll() async {
    if (_isLoading || _pause != null) return;
    _isLoading = true;
    try {
      while (_wanted.isNotEmpty && !_isClosed) {
        final id = _wanted.first;
        try {
          final gaps = _gaps;
          final isAll = await quietly(() => _load(id));
          if (_isClosed) return;
          if (gaps != _gaps) continue;
          _index.setVotes(
            id,
            isAll ? PollVotesState.complete : PollVotesState.missing,
          );
          _failures = 0;
          _wanted.remove(id);
          _publish();
        } catch (e) {
          if (_isClosed) return;
          _index.setVotes(id, PollVotesState.missing);
          _publish();
          if (_isFinal(e)) {
            _wanted.remove(id);
            continue;
          }
          _pause = Timer(waitAfter(++_failures), () {
            _endPause();
            unawaited(_loadAll());
          });
          return;
        }
      }
    } finally {
      _isLoading = false;
    }
  }

  /// Whether asking again would not help.
  static bool _isFinal(Object error) => const {
    RefusalReason.notFound,
    RefusalReason.notAllowed,
    RefusalReason.notSupported,
  }.contains(reasonOf(error));

  /// Whether the server has no more than what was read.
  Future<bool> _load(String id) async {
    final path = [
      'v1/rooms',
      Uri.encodeComponent(_room.id),
      'relations',
      Uri.encodeComponent(id),
      RelationshipTypes.reference,
    ].join('/');
    final seen = <String>{};
    final unopened = <Object, Event>{};
    String? from;
    for (var page = 0; page < _mostPages; page++) {
      final answer = await _client.ask(
        path,
        query: {'limit': '$_pageSize', 'from': ?from},
      );
      final events = [
        for (final json in switch (answer['chunk']) {
          final List<Object?> all => all.take(mostVotes + 1),
          _ => const <Object?>[],
        })
          if (_eventIn(json) case final event? when seen.add(event.eventId))
            event,
      ];
      final (:opened, :missing) = await _open(
        events.take(mostVotes - seen.length + events.length).toList(),
      );
      if (_isClosed) return false;
      _index.addVotes(id, opened);
      unopened.addAll(missing);
      final next = answer['next_batch'];
      final isLast = next is! String || next.isEmpty;
      if (isLast || seen.length > mostVotes) {
        for (final event in unopened.values.take(_mostKeys)) {
          // Asks the backup, once for each key. See [onKey].
          unawaited(quietly(() async => _askForKey(event)));
        }
        return isLast && seen.length <= mostVotes;
      }
      // It would go round in a circle.
      if (next == from) return false;
      from = next;
    }
    return false;
  }

  Future<void> _askForKey(Event event) async {
    await _client.encryption?.decryptRoomEvent(event);
  }

  /// Null if it cannot be shown who wrote what, or if it was deleted. What the
  /// server adds of its own is left out.
  Event? _eventIn(Object? json) {
    if (json is! Map<String, Object?>) return null;
    if (json['room_id'] case final String room when room != _room.id) {
      return null;
    }
    if (json['unsigned'] case {'redacted_because': _?}) return null;
    if (!isEventId(json['event_id']) || !isUserId(json['sender'])) return null;
    try {
      return Event.fromMatrixEvent(
        MatrixEvent.fromJson(
          {...json, 'room_id': _room.id}..remove('unsigned'),
        ),
        _room,
      );
    } catch (_) {
      return null; // not an event
    }
  }

  /// [events] as far as the keys are here, and one for each key that is not.
  Future<({List<Event> opened, Map<Object, Event> missing})> _open(
    List<Event> events,
  ) async {
    final opened = <Event>[];
    final missing = <Object, Event>{};
    final watch = Stopwatch()..start();
    for (final event in events) {
      final session = event.content['session_id'];
      final isEncrypted = event.type == EventTypes.Encrypted;
      final read = isEncrypted && !missing.containsKey(session)
          ? await _client.readHere(event)
          : event;
      if (read.type == EventTypes.Encrypted && session is String) {
        missing[session] ??= event;
      }
      opened.add(read);
      if (watch.elapsed > _atOnce) {
        await Future<void>.delayed(Duration.zero);
        watch.reset();
      }
    }
    return (opened: opened, missing: missing);
  }
}
