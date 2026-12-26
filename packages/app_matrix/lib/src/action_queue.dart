// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';

import 'matrix_client.dart';
import 'poll_event.dart';
import 'quiet.dart';
import 'untrusted.dart';
import 'work_store.dart';

/// What holds up an action that the server did not answer.
typedef _Pause = ({int failures, int syncs, DateTime until});

/// Does what the SDK does only while the server can be reached: deleting,
/// pinning and marking as read, also after a restart. One after the other, but
/// one that fails holds up only those that must not overtake it.
///
/// Messages, edits and reactions are in the SDK's own queue.
final class ActionQueue {
  ActionQueue(
    this._store,
    this._client, {
    @visibleForTesting Duration Function(int failures) pause = waitAfter,
  }) : _actions = _store.actions,
       _pauseAfter = pause {
    _client.onArrivedAnyway = (roomId, id) => unawaited(
      add(roomId, ActionKind.takeBackReaction, target: id).onError((_, _) {}),
    );
    _client.beforeReaction = _afterTakingBack;
    _syncStatus = _client.onSyncStatus.stream
        .where((s) => s.status == SyncStatus.finished)
        .listen((_) {
          _syncs++;
          _wakeUp();
        });
  }

  static const _markedUnread = 'm.marked_unread';
  static const _requestTimeout = Duration(seconds: 35);

  /// Against a server that always has one more page.
  static const _maxPages = 20;
  static const _maxEdits = 1000;

  /// So often is something tried that the server fails to answer while it
  /// answers everything else. It takes about two minutes.
  static const _maxFailures = 8;

  final WorkStore _store;
  final MatrixClient _client;
  final List<StoredAction> _actions;
  final Duration Function(int failures) _pauseAfter;
  final _changes = StreamController<String>.broadcast();

  /// Up to where chats were read here, until the server says so itself. By
  /// chat, and then by [StoredAction.lane].
  final _readHere = <String, Map<String?, String>>{};

  /// By the IDs of the actions.
  final _pauses = <String, _Pause>{};

  /// What may have reached the server, by the same.
  final _begun = <String>{};

  /// The server has asked for less until then.
  var _quietUntil = DateTime(0);
  var _syncs = 0;
  late final StreamSubscription<void> _syncStatus;
  Completer<void> _wake = Completer();
  StoredAction? _current;
  Future<void>? _running;
  var _isStopped = false;

  /// IDs of chats in which something has begun, ended or failed.
  Stream<String> get changes => _changes.stream;

  Iterable<StoredAction> of(String chatId) =>
      _actions.where((a) => a.chatId == chatId);

  /// By [StoredAction.lane].
  Map<String?, String> readHere(String chatId) => _readHere[chatId] ?? const {};

  bool isMarkedUnread(Room room) {
    // What failed is kept for something else, see [_work].
    final last = of(room.id)
        .where((a) => _isMark(a) && !a.hasFailed)
        .lastOrNull;
    return last == null ? room.markedUnread : last.kind != ActionKind.read;
  }

  static bool _isMark(StoredAction action) =>
      action.kind == ActionKind.read || action.kind == ActionKind.markUnread;

  void start() {
    _actions.forEach(_noteRead);
    _run();
  }

  void _noteRead(StoredAction action) {
    if (action.kind != ActionKind.read || action.target.isEmpty) return;
    (_readHere[action.chatId] ??= {})[action.lane] = action.target;
  }

  /// What is not done stays stored.
  Future<void> stop() async {
    _isStopped = true;
    _client
      ..onArrivedAnyway = null
      ..beforeReaction = null;
    unawaited(_syncStatus.cancel());
    _wakeUp();
    unawaited(_changes.close());
  }

  /// Completes when it is stored. Reading everything makes needless what was
  /// to be told of single lanes and is not further, which [covers] says of an
  /// event.
  Future<void> add(
    String chatId,
    ActionKind kind, {
    String target = '',
    String? value,
    String? lane,
    bool Function(String target)? covers,
  }) async {
    // Or it would be stored for whoever signs in next.
    if (_isStopped) throw const AccountException(AccountFailure.wrongState);
    final action = StoredAction(
      id: _client.generateUniqueTransactionId(),
      chatId: chatId,
      kind: kind,
      target: target,
      value: value,
      lane: lane,
    );
    final old = [
      for (final other in of(chatId))
        if (other != _current && _replaces(action, other, covers)) other,
    ];
    await _store.replace(old.map((a) => a.id), action);
    _actions
      ..removeWhere(old.contains)
      ..add(action);
    _noteRead(action);
    _changed(chatId);
    _run();
  }

  static bool _replaces(
    StoredAction next,
    StoredAction old,
    bool Function(String target)? covers,
  ) => switch (next.kind) {
    ActionKind.read =>
      old.kind == ActionKind.markUnread ||
          old.kind == ActionKind.read && _readsMore(next, old, covers),
    // How far was read stays true.
    ActionKind.markUnread => old.kind == ActionKind.markUnread,
    ActionKind.pin || ActionKind.unpin =>
      old.target == next.target &&
          (old.kind == ActionKind.pin || old.kind == ActionKind.unpin),
    ActionKind.delete ||
    ActionKind.takeBackReaction ||
    ActionKind.vote => old.target == next.target && old.kind == next.kind,
  };

  static bool _readsMore(
    StoredAction next,
    StoredAction old,
    bool Function(String target)? covers,
  ) {
    if (old.target.isEmpty || next.target.isEmpty) return old.target.isEmpty;
    // How far others are told of may be less than how far was read. What the
    // server has refused they are never told.
    if (!old.hasFailed &&
        old.value == StoredAction.public &&
        next.value != StoredAction.public) {
      return false;
    }
    return next.lane == old.lane ||
        next.lane == null && (covers?.call(old.target) ?? false);
  }

  /// Actions of the same line must not overtake each other.
  static Object _lineOf(StoredAction action) => (
    action.chatId,
    switch (action.kind) {
      ActionKind.delete ||
      ActionKind.takeBackReaction ||
      ActionKind.vote => action.target,
      ActionKind.pin || ActionKind.unpin => ActionKind.pin,
      ActionKind.read || ActionKind.markUnread => ActionKind.read,
    },
  );

  StoredAction? get _next {
    final now = DateTime.now();
    if (now.isBefore(_quietUntil)) return null;
    final lines = <Object>{};
    for (final action in _actions) {
      if (!_isWork(action) || !lines.add(_lineOf(action))) continue;
      final pause = _pauses[action.id];
      if (pause == null || _syncs > pause.syncs && !now.isBefore(pause.until)) {
        return action;
      }
    }
    return null;
  }

  /// Whether there is something to do for it now.
  static bool _isWork(StoredAction action) =>
      !action.hasFailed && action.kind != ActionKind.vote;

  /// Remembers that somebody has chosen [optionIds] in [poll], in place of what
  /// they chose there before. The conversation sends it as [id] once they had
  /// time to choose otherwise, and says [dropVote]. If the program ends before,
  /// [sendHeldVotes] does it at the next start.
  Future<void> holdVote(
    String chatId,
    String id,
    String poll,
    List<String> optionIds,
  ) async {
    if (_isStopped) return;
    final action = StoredAction(
      id: id,
      chatId: chatId,
      kind: ActionKind.vote,
      target: poll,
      value: jsonEncode(optionIds),
    );
    final old = [
      for (final other in of(chatId))
        if (_replaces(action, other, null)) other,
    ];
    await _store.replace(old.map((a) => a.id), action);
    _actions
      ..removeWhere(old.contains)
      ..add(action);
  }

  /// The vote [id] is an event now, or was not to be one.
  Future<void> dropVote(String id) async {
    if (_find(id) == null) return;
    await _store.replace([id]);
    _actions.removeWhere((a) => a.id == id);
  }

  /// Sends the votes that somebody had chosen right before the program ended.
  Future<void> sendHeldVotes() async {
    final held = _actions.where((a) => a.kind == ActionKind.vote).toList();
    for (final StoredAction(:id, :chatId, :target, :value) in held) {
      final room = _client.getRoomById(RoomId(chatId));
      if (room != null &&
          // It had become an event, and only the note was left.
          await _client.sentIdOf(room, id) == null &&
          await _client.store.getEventById(EventId(id), room) == null &&
          // Another choice has taken its place meanwhile.
          _find(id) != null &&
          !_isStopped) {
        await _client.post(
          room,
          voteContentFor(target, [
            ...(jsonDecode(value!) as List).cast<String>(),
          ]),
          type: PollEventContent.responseType,
          id: id,
        );
      }
      await dropVote(id);
    }
  }

  /// Keeps one of the own [reactions] that are to be taken back. False if all
  /// of that may have reached the server.
  Future<bool> keepReaction(String chatId, Iterable<String> reactions) async {
    for (final action in of(chatId)) {
      if (action.kind != ActionKind.takeBackReaction ||
          !reactions.contains(action.target) ||
          _begun.contains(action.id)) {
        continue;
      }
      _actions.remove(action); // before it can begin
      await _store.replace([action.id]);
      _changed(chatId);
      return true;
    }
    return false;
  }

  /// Completes when the own reaction [symbol] on [message] is not being taken
  /// back any more. The server would refuse a second one before, and then
  /// remove the first.
  Future<void> _afterTakingBack(
    Room room,
    String message,
    String symbol,
  ) async {
    for (final action in [...of(room.id)]) {
      if (action.kind != ActionKind.takeBackReaction) continue;
      final event = await _client.store.getEventById(
        EventId(action.target),
        room,
      );
      final other = event == null ? null : symbolOf(event);
      if (other == null || sameSymbol(other) != sameSymbol(symbol)) continue;
      final target = relatedTo(event!, RelationshipTypes.reaction)!;
      if (target != message &&
          await _client.sentIdOf(room, target) != message) {
        continue;
      }
      while (!_isStopped && !(_find(action.id)?.hasFailed ?? true)) {
        await _wake.future;
      }
    }
  }

  StoredAction? _find(String id) =>
      _actions.where((a) => a.id == id).firstOrNull;

  /// False if there is no such action.
  Future<bool> retry(String id) async {
    final action = _find(id);
    if (action == null) return false;
    if (action.hasFailed) {
      _pauses.remove(id);
      await _setFailed(action, hasFailed: false);
      _run();
    }
    return true;
  }

  /// False if there is no such action.
  Future<bool> cancel(String id) async {
    final action = _find(id);
    if (action == null) return false;
    await _remove(action);
    return true;
  }

  Future<void> _remove(StoredAction action) async {
    await _store.replace([action.id]);
    _actions.removeWhere((a) => a.id == action.id);
    _pauses.remove(action.id);
    _begun.remove(action.id);
    _changed(action.chatId);
  }

  Future<void> _setFailed(
    StoredAction action, {
    required bool hasFailed,
  }) async {
    final i = _actions.indexWhere((a) => a.id == action.id);
    if (i < 0) return; // taken back
    await _store.setFailed(action.id, hasFailed: hasFailed);
    final now = _actions.indexWhere((a) => a.id == action.id);
    if (now >= 0) _actions[now] = action.withFailure(hasFailed: hasFailed);
    _changed(action.chatId);
  }

  void _changed(String chatId) {
    _wakeUp();
    if (!_changes.isClosed) _changes.add(chatId);
  }

  void _wakeUp() {
    _wake.complete();
    _wake = Completer();
  }

  void _run() {
    if (_isStopped) return;
    _running ??= quietly(_work).then(
      (_) {
        _running = null;
        // Added after the last look.
        if (_actions.any(_isWork)) _run();
      },
      // The database failed. The next action or start tries again.
      onError: (_) => _running = null,
    );
  }

  Future<void> _work() async {
    while (!_isStopped) {
      if (!_actions.any(_isWork)) return;
      final next = _next;
      if (next == null) {
        await _wait();
        continue;
      }
      _current = next;
      _begun.add(next.id);
      try {
        await _do(next);
        if (_isStopped) return;
        await _remove(next);
      } catch (e) {
        if (_isStopped) return;
        if (limitOf(e) case final wait?) {
          _quietUntil = DateTime.now().add(wait);
        } else if (failureOf(e) == AccountFailure.unreachable &&
            _pauseAfterFailure(next)) {
          continue;
        } else if (next.kind == ActionKind.read && next.lane != null) {
          // The server knows this lane otherwise, or no lanes at all. Without
          // the lane it would take the others for read too, so it is not told
          // again. Here the lane stays read, also after a restart.
          await _setFailed(next, hasFailed: true);
        } else if (_isMark(next)) {
          // Nobody could do anything about it.
          await _remove(next);
        } else {
          await _setFailed(next, hasFailed: true);
        }
      } finally {
        _current = null;
      }
    }
  }

  /// False if [action] was tried often enough. A mark is no trouble to anybody
  /// and nobody could try it again, so it stays.
  bool _pauseAfterFailure(StoredAction action) {
    final failures = (_pauses[action.id]?.failures ?? 0) + 1;
    if (failures >= _maxFailures && !_isMark(action)) return false;
    _pauses[action.id] = (
      failures: failures,
      syncs: _syncs,
      until: DateTime.now().add(_pauseAfter(failures)),
    );
    return true;
  }

  /// Until the server answers again, something changes here, or it is time for
  /// the next try.
  Future<void> _wait() async {
    final now = DateTime.now();
    final times = [
      _quietUntil,
      for (final action in _actions) ?_pauses[action.id]?.until,
    ].where((time) => time.isAfter(now)).toList()..sort();
    final timer = times.isEmpty
        ? null
        : Timer(
            times.first.difference(now) + const Duration(milliseconds: 1),
            _wakeUp,
          );
    await _wake.future;
    timer?.cancel();
  }

  Future<void> _do(StoredAction action) async {
    final room = _client.getRoomById(RoomId(action.chatId));
    // Left, so there is nobody to tell.
    if (room == null) return;
    final target = EventId(action.target);
    switch (action.kind) {
      case ActionKind.delete:
        await _delete(room, target, action);
      case ActionKind.takeBackReaction:
        await _redact(room, target, action.id);
      case ActionKind.pin:
      case ActionKind.unpin:
        await _pin(room, target, isPinned: action.kind == ActionKind.pin);
      case ActionKind.read:
        await _read(room, action);
      case ActionKind.markUnread:
        await _markUnread(room, true);
      case ActionKind.vote: // see [_isWork]
    }
  }

  Future<void> _read(Room room, StoredAction action) async {
    AsyncError? refusal;
    try {
      if (action.target.isNotEmpty) await _tellRead(room, action);
    } catch (e, stack) {
      if (action.lane == null ||
          limitOf(e) != null ||
          failureOf(e) == AccountFailure.unreachable) {
        rethrow;
      }
      refusal = AsyncError(e, stack);
    }
    // The user has seen the chat, whatever the server thinks of the lane.
    if (room.markedUnread) await _markUnread(room, false);
    if (refusal != null) {
      Error.throwWithStackTrace(refusal.error, refusal.stackTrace);
    }
  }

  Future<void> _tellRead(Room room, StoredAction action) async {
    final target = EventId(action.target);
    final isPublic = action.value == StoredAction.public;
    final lane = action.lane;
    if (lane == null) {
      // The mark for everything read never moves back: another app may have
      // moved it further, and it does so for the main lane alone.
      final ids = await _client.store.eventIds(room);
      final before = ids.indexOf(room.fullyRead);
      final now = ids.indexOf(target);
      final isFurther = before < 0 || now >= 0 && now <= before;
      await room
          .setReadMarker(
            isFurther ? target : null,
            mRead: target,
            public: isPublic,
          )
          .timeout(_requestTimeout);
      return;
    }
    if (!await _knowsLanes()) {
      throw const AccountException(AccountFailure.refused);
    }
    for (final type in [
      ReceiptType.mReadPrivate,
      if (isPublic) ReceiptType.mRead,
    ]) {
      await _client
          .postReceipt(room.id, type, target, threadId: lane)
          .timeout(_requestTimeout);
    }
  }

  static final _version = RegExp(r'^v(\d{1,4})\.(\d{1,4})$');

  /// Whether the server says that it knows receipts for a thread, as it must
  /// since version 1.4. An older one may ignore the thread and take everything
  /// for read.
  Future<bool> _knowsLanes() async {
    final answer = await _client.getVersions().timeout(_requestTimeout);
    return answer.versions.any((version) {
      final parts = _version.firstMatch(version);
      if (parts == null) return false;
      final [major, minor] = [
        for (final i in [1, 2]) int.parse(parts[i]!),
      ];
      return major > 1 || major == 1 && minor >= 4;
    });
  }

  /// First the earlier versions: the server no longer names them once the
  /// message is gone, and their texts would stay there.
  Future<void> _delete(Room room, EventId target, StoredAction action) async {
    final sender =
        (await _client.store.getEventById(target, room))?.senderId ??
        (await _client
                .getOneRoomEvent(room.id, target)
                .timeout(_requestTimeout))
            .senderId;
    final edits = {
      for (final edit
          in (await _client.store.editsOf(room, {target}))[target] ??
              const <Event>[])
        if (edit.senderId == sender && edit.status.isSent && !edit.redacted)
          edit.eventId,
    };
    String? page;
    for (var i = 0; i < _maxPages && edits.length < _maxEdits; i++) {
      final answer = await _client
          .getRelatingEventsWithRelType(
            room.id,
            target,
            RelationshipTypes.edit,
            from: page,
            limit: 50,
          )
          .timeout(_requestTimeout);
      edits.addAll([
        for (final edit in answer.chunk)
          // The server could name any other message here.
          if (edit.senderId == sender &&
              isEventId(edit.eventId) &&
              edit.eventId != target &&
              relatedTo(edit, RelationshipTypes.edit) == target)
            edit.eventId,
      ]);
      page = answer.nextBatch;
      if (page == null) break;
    }
    for (final edit in edits.take(_maxEdits)) {
      await _redact(room, edit, '${action.id}-$edit');
    }
    await _redact(room, target, action.id, reason: action.value);
  }

  Future<void> _redact(
    Room room,
    EventId target,
    String transaction, {
    String? reason,
  }) async {
    final id = await _client
        .redactEvent(room.id, target, transaction, reason: reason)
        .timeout(_requestTimeout);
    if (id == null || _isStopped) return;
    await _client.applyLocally(
      room,
      JoinedRoomUpdate(
        timeline: TimelineUpdate(
          events: [
            MatrixEvent(
              type: EventTypes.Redaction,
              content: {'reason': ?reason},
              senderId: _client.userID!,
              eventId: id,
              originServerTs: DateTime.now(),
              redacts: target,
            ),
          ],
        ),
      ),
    );
  }

  /// The server has only the whole list. Read just before, so that what others
  /// pinned meanwhile stays.
  Future<void> _pin(Room room, EventId id, {required bool isPinned}) async {
    var pinned = const <Object?>[];
    try {
      final state = await _client
          .getRoomStateWithKey(room.id, EventTypes.RoomPinnedEvents, '')
          .timeout(_requestTimeout);
      if (state['pinned'] case final List<Object?> list) pinned = list;
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
    }
    if (pinned.contains(id) == isPinned) return;
    final content = {
      'pinned': [
        for (final other in pinned)
          if (other != id) other,
        if (isPinned) id,
      ],
    };
    final event = await _client
        .setRoomStateWithKey(room.id, EventTypes.RoomPinnedEvents, '', content)
        .timeout(_requestTimeout);
    if (_isStopped) return;
    await _client.applyLocally(
      room,
      JoinedRoomUpdate(
        state: [
          MatrixEvent(
            type: EventTypes.RoomPinnedEvents,
            stateKey: '',
            content: content,
            senderId: _client.userID!,
            eventId: event,
            originServerTs: DateTime.now(),
          ),
        ],
      ),
    );
  }

  /// Not through the SDK's own function: it does nothing when it is called
  /// again after a failure.
  Future<void> _markUnread(Room room, bool isUnread) async {
    final content = {'unread': isUnread};
    await _client
        .setAccountDataPerRoom(_client.userID!, room.id, _markedUnread, content)
        .timeout(_requestTimeout);
    if (_isStopped) return;
    await _client.applyLocally(
      room,
      JoinedRoomUpdate(
        accountData: [BasicEvent(type: _markedUnread, content: content)],
      ),
    );
  }
}

/// Pinned messages as the chat says, the last ones if there are too many.
List<String> pinnedIn(Room room) {
  final list = room.getState(EventTypes.RoomPinnedEvents)?.content['pinned'];
  if (list is! List) return const [];
  final ids = {...list.whereType<String>().where(isEventId)}.toList();
  return ids.length > 100 ? ids.sublist(ids.length - 100) : ids;
}
