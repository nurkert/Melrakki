// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';
import 'message_index.dart';
import 'search_notes.dart';
import 'stored_messages.dart';

/// Keeps a [SearchIndex] in step with the stored messages.
///
/// One loop does a few rows at a time: first what has changed, then the older
/// messages. The index is written first and the note taken back afterwards. If
/// the program ends in between, the same is done again, which changes nothing.
final class SearchFeed {
  SearchFeed(this._client, this._index, this._notes, this._onStatus);

  static const _step = 20;

  /// All databases share one helper isolate. Messages must not wait for this.
  static final _pause = Duration(
    milliseconds: Platform.isIOS || Platform.isAndroid ? 20 : 4,
  );

  /// Something new shortens the wait after a failure to this.
  static const _shortestRetry = Duration(seconds: 2);
  static const _firstRetry = Duration(seconds: 30);
  static const _longestRetry = Duration(minutes: 10);

  final MatrixClient _client;
  final SearchIndex _index;
  final SearchNotes _notes;
  final void Function(SearchStatus status) _onStatus;
  late final _messages = StoredMessages(_client, _notes);

  Future<void>? _running;
  var _isStopped = false;
  var _hasNews = false;
  var _isRepaired = false;
  var _isDamaged = false;
  var _failures = 0;
  var _backlog = 0;
  final _sinceStatus = Stopwatch()..start();
  void Function()? _wakeUp;

  void start() => _running ??= _run();

  /// Something was stored.
  void wake() {
    _hasNews = true;
    _wakeUp?.call();
  }

  /// A search has found the index damaged.
  void repair() {
    _isDamaged = true;
    _hasNews = true;
    _wakeUp?.call();
  }

  /// Waits for the step that is being done.
  Future<void> stop() async {
    _isStopped = true;
    _wakeUp?.call();
    await _running;
  }

  Future<void> _run() async {
    var hasBegun = false;
    var mustClear = false;
    while (!_isStopped) {
      Duration? rest = _pause;
      try {
        if (_isDamaged) {
          _isDamaged = false;
          throw const SearchIndexException(SearchIndexFailure.damaged);
        }
        _hasNews = false;
        if (!hasBegun) {
          await _begin(mustClear: mustClear);
          hasBegun = true;
          mustClear = false;
        }
        if (!await _slice()) {
          _tell(SearchReadiness.ready);
          rest = null;
        } else if (_failures > 0) {
          _tell(SearchReadiness.preparing);
        }
        _failures = 0;
      } on SearchIndexException catch (e) {
        if (e.failure == SearchIndexFailure.closed) return;
        if (e.failure == SearchIndexFailure.damaged) {
          // Not again and again.
          if (_isRepaired) return _tell(SearchReadiness.unavailable);
          _isRepaired = true;
          hasBegun = false;
          mustClear = true;
          continue;
        }
        rest = _afterFailure();
      } catch (_) {
        // A full disk, for example. What is noted stays.
        rest = _afterFailure();
      }
      if (rest != null || !_hasNews) await _rest(rest);
    }
  }

  /// Says it, because what is found is not all there is, and tells how long to
  /// wait.
  Duration _afterFailure() {
    _tell(SearchReadiness.behind);
    final wait = _firstRetry * (1 << min(_failures++, 5));
    return wait < _longestRetry ? wait : _longestRetry;
  }

  /// Until [time] is over, or without one until something was stored.
  Future<void> _rest(Duration? time) async {
    if (_isStopped) return;
    final done = Completer<void>();
    void end() {
      if (!done.isCompleted) done.complete();
    }

    final timer = time == null ? null : Timer(time, end);
    final watch = Stopwatch()..start();
    Timer? soon;
    _wakeUp = () {
      if (_isStopped || _isDamaged || time == null) return end();
      // Between two steps there is nothing to hurry for.
      if (time == _pause) return;
      soon ??= Timer(_shortestRetry - watch.elapsed, end);
    };
    // It came while the step was being done.
    if (_hasNews) _wakeUp!();
    await done.future;
    _wakeUp = null;
    timer?.cancel();
    soon?.cancel();
  }

  void _tell(SearchReadiness readiness) {
    _sinceStatus.reset();
    if (!_isStopped) _onStatus(SearchStatus(readiness, waiting: _backlog));
  }

  Future<void> _begin({required bool mustClear}) async {
    await _client.roomsLoading;
    await _notes.install();
    if (mustClear || await _notes.indexId() != _index.id) {
      // Also if the notes are lost and the index is not: it could know of
      // messages that are gone.
      await _index.clear();
      await _notes.startOver(_index.id);
    } else {
      await _notes.readAgain();
      await _notes.repeatHidden();
    }
    _backlog = await _notes.countBacklog();
    if (_backlog > 0) _tell(SearchReadiness.preparing);
  }

  /// False if there is nothing left to do.
  Future<bool> _slice() async {
    final changes = await _notes.changes(_step);
    if (changes.keys.isNotEmpty) {
      final rows = await _notes.rows(changes.keys);
      final (:done, :goneEdits, :readable, :hidden) = await _look({
        // Of several at the same moment the last one is the newest.
        for (final key in changes.keys.toList().reversed) key: rows[key],
      });
      if (done) {
        await _notes.finish(
          lastChange: changes.last,
          goneEdits: goneEdits,
          readable: readable,
          hidden: hidden,
        );
      }
      return true;
    }
    final (:position, :rows) = await _notes.backlog(_step);
    if (rows.isEmpty) {
      _backlog = 0;
      return false;
    }
    final (:done, :goneEdits, :readable, :hidden) = await _look(rows);
    if (!done) return true;
    await _notes.finish(
      backlog: position,
      goneEdits: goneEdits,
      readable: readable,
      hidden: hidden,
    );
    _backlog = max(0, _backlog - rows.length);
    if (_backlog > 0 && _sinceStatus.elapsedMilliseconds > 500) {
      _tell(SearchReadiness.preparing);
    }
    return true;
  }

  /// Brings the index up to date for [rows]. Null stands for one that is gone.
  /// Not done if it was stopped.
  Future<
    ({
      bool done,
      Set<String> goneEdits,
      Set<String> readable,
      List<String> hidden,
    })
  >
  _look(Map<String, String?> rows) async {
    final pauses = WorkPauses();
    final isDone = await _removeGoneChats(rows);
    final wasEdit = await _notes.targetsOf(rows.keys);
    pauses.restart();

    var events = <String, Event>{};
    for (final MapEntry(:key, :value) in rows.entries) {
      if (value == null) continue;
      if (_messages.parse(key, value) case final event?) events[key] = event;
      await pauses.pause();
    }
    events = await _messages.open(events, pauses);

    // The messages to look at, and what they belong to.
    final targets = <String>{};
    final edits = <StoredEdit>[];
    final goneEdits = <String>{};
    for (final key in rows.keys) {
      final event = events[key];
      if (event != null && isEdit(event)) {
        final target = editedRow(event);
        if (target == null) continue;
        targets.add(target);
        edits.add((
          target: target,
          edit: key,
          sender: event.senderId,
          time: event.originServerTs.millisecondsSinceEpoch,
        ));
      } else {
        targets.add(key);
        if (wasEdit[key] case final target?) {
          targets.add(target);
          goneEdits.add(key);
        }
      }
    }
    await _notes.addEdits(edits);
    final others = await _notes.rows(
      targets.where((key) => !rows.containsKey(key)).toList(),
    );
    pauses.restart();
    events.addAll(
      await _messages.open({
        for (final MapEntry(:key, :value) in others.entries)
          key: ?_messages.parse(key, value),
      }, pauses),
    );
    await _openLate(events, pauses);

    final present = {
      for (final key in targets)
        if (events[key] case final event? when _isFindable(event)) key: event,
    };
    final (edits: editEvents, :unclear) = await _messages.editsOf(
      present,
      pauses,
    );
    final edited = {for (final edit in editEvents.values) ?editedRow(edit)};
    final messages = await _messages.show(
      {for (final key in edited) key: ?present[key]},
      editEvents,
      pauses,
      withIgnored: true,
    );
    // Better not found than by words that somebody has replaced. They are
    // looked at again with their next change and after the next start.
    unclear.addAll([
      for (final key in edited)
        if (present[key] case final event?
            when messages[key] == null && contentOf(_client, event) != null)
          key,
    ]);

    final put = <SearchDocument>[];
    final removed = <SearchItem>[];
    for (final key in targets) {
      final parts = partsOfKey(key);
      if (parts == null) continue;
      final event = present[key];
      final content = event == null || unclear.contains(key)
          ? null
          : messages[key]?.content ?? contentOf(_client, event);
      final text = content == null ? null : searchTextOf(content);
      text == null || text.trim().isEmpty
          ? removed.add((place: parts.chatId, item: parts.eventId))
          : put.add(
              SearchDocument(
                place: parts.chatId,
                item: parts.eventId,
                senderId: event!.senderId,
                time: event.originServerTs,
                text: text,
              ),
            );
    }
    await _index.apply(put, removed);
    return (
      done: isDone,
      goneEdits: goneEdits,
      readable: {
        for (final key in rows.keys.followedBy(targets))
          if (events[key]?.type != EventTypes.Encrypted) key,
      },
      hidden: [
        for (final MapEntry(:key, :value) in messages.entries)
          if (value.edit?.hidesNewer ?? false) key,
        ...unclear,
      ],
    );
  }

  static bool _isFindable(Event event) =>
      !event.redacted && event.status.isSent && event.stateKey == null;

  /// Notes the events without a key and tries them once more: a key that came
  /// in between was stored before anybody waited for it.
  Future<void> _openLate(Map<String, Event> events, WorkPauses pauses) async {
    final locked = {
      for (final MapEntry(:key, value: event) in events.entries)
        if (event.type == EventTypes.Encrypted && !event.redacted) key: event,
    };
    if (locked.isEmpty) return;
    await _notes.addLocked({
      for (final MapEntry(:key, value: event) in locked.entries)
        key: sessionOf(event),
    });
    events.addAll(await _messages.open(locked, pauses));
  }

  /// A chat that was left goes as a whole, instead of message by message.
  /// False if it was stopped.
  Future<bool> _removeGoneChats(Map<String, String?> rows) async {
    final chats = {
      for (final MapEntry(:key, :value) in rows.entries)
        if (value == null) ?partsOfKey(key)?.chatId,
    };
    for (final chatId in chats) {
      final last = await _notes.lastChange();
      if (await _notes.hasEventsIn(chatId)) continue;
      while (await _index.removeSome(chatId)) {
        if (_isStopped) return false;
        await Future<void>.delayed(_pause);
      }
      await _notes.forgetChat(chatId, last);
    }
    return true;
  }
}
