// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'action_queue.dart';
import 'attachment_event.dart';
import 'link_preview_event.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'new_content.dart';
import 'place_event.dart';
import 'quiet.dart';
import 'room_threads.dart';
import 'timeline_attachments.dart';
import 'timeline_polls.dart';
import 'untrusted.dart';
import 'work_store.dart';

final class MatrixTimeline implements ChatTimeline {
  MatrixTimeline._(this._client, this._room, this._queue, this._onClosed)
    : _index = MessageIndex.counting(_client, _room, _queue);

  /// The server is told again this often while somebody goes on writing.
  static const _typingRepeat = Duration(seconds: 20);
  static const _typingEnd = Duration(seconds: 30);

  final MatrixClient _client;
  final Room _room;
  final ActionQueue _queue;
  final MessageIndex _index;
  final void Function(MatrixTimeline) _onClosed;
  late final Timeline _timeline;
  final _subscriptions = <StreamSubscription<void>>[];
  @override
  late final TimelineAttachments attachments = TimelineAttachments(
    _client,
    _room,
    _index,
    _prepareSending,
  );
  @override
  late final TimelinePolls polls = TimelinePolls(
    _client,
    _room,
    _index,
    _publish,
    queue: _queue,
    state: () => state,
    requireSendable: _requireKnownIdentities,
  );
  Timer? _update;
  Future<void>? _loading;

  List<RecipientIssue> _issues = const [];
  List<String> _typing = const [];
  Stopwatch? _ownTyping;
  Future<void> _typingSent = Future.value();

  var _isOpen = false;

  /// The list of the index that [state] was made of.
  List<Message>? _published;
  var _loadsPins = false;
  var _isFetching = false;

  /// Messages that could not be fetched, until [_fetchPause] ends.
  final _notFetched = <String>{};
  Timer? _fetchPause;
  var _fetchFailures = 0;
  var _isOffline = false;
  final _askedPeople = <String>{};

  /// Unread messages that may be further up than the timeline has loaded.
  List<Message> _unread = const [];

  /// Whether the database can have older messages than the timeline.
  var _hasStored = true;
  final _states = StreamController<TimelineState>.broadcast();

  @override
  TimelineState state = TimelineState(
    messages: const [],
    hasOlder: false,
    issues: const [],
  );

  static Future<MatrixTimeline> open(
    MatrixClient client,
    Room room, {
    required ActionQueue queue,
    required void Function(MatrixTimeline) onClosed,
  }) async {
    final result = MatrixTimeline._(client, room, queue, onClosed);
    var ready = false;
    // In a transaction, so that no message is sent while the list is read. It
    // would be missing, as its ID changes.
    await client.store.transaction(() async {
      result._timeline = await room.getTimeline(
        // Once for all events that arrive together.
        onUpdate: () => ready
            ? result._update ??= Timer(Duration.zero, result._onTimer)
            : null,
      );
    });
    ready = true;
    result._subscriptions
      // The lists of devices are current once a sync is finished.
      ..add(
        client.onSyncStatus.stream
            .where((s) => s.status == SyncStatus.finished)
            .listen((_) => result._onInStep()),
      )
      ..add(
        client.onSyncStatus.stream
            .where((s) => s.status == SyncStatus.error)
            .listen((_) => result._onOffline()),
      )
      // After the SDK, which began to listen in `getTimeline`.
      ..add(
        client.onSync.stream
            .where((s) => s.rooms?.join?[room.id]?.timeline?.limited ?? false)
            .listen((_) {
              result.polls.onGap();
              unawaited(result._restoreUnsent());
            }),
      )
      ..add(
        client.onSync.stream
            .map((s) => s.rooms?.join?[room.id])
            .where((update) => update != null)
            .listen((update) => result._onUpdate(update!)),
      )
      ..add(
        room.onSessionKeyReceived.stream.listen((sessionId) {
          unawaited(result.polls.onKey(sessionId));
          result._index.forgetUnreadable();
          result._publish();
        }),
      )
      ..add(
        queue.changes
            .where((id) => id == room.id)
            .listen((_) => result._publish()),
      );
    result
      .._issues = result._findIssues()
      .._index.update(result._timeline.events);
    await result._loadPeople();
    await result.attachments.lookWhoIsHere();
    result
      .._isOpen = true
      .._publish();
    if (room.encrypted) unawaited(result._loadRecipients());
    return result;
  }

  /// Members come late, and their devices only with the first message.
  Future<void> _loadRecipients() async {
    await _room.getUserDeviceKeys();
    _issues = _findIssues();
    _index.refreshNames();
    _publish();
  }

  String get chatId => _room.id;

  /// The user ignores other people than before.
  void refreshIgnored() {
    _typing = [
      for (final id in _typing)
        if (!_client.ignored.contains(id)) id,
    ];
    _index.refreshIgnored();
    _publish();
  }

  /// Whether what is loaded ends before what is read.
  bool get canHaveOlderUnread => !_index.reading.isAll;

  /// Takes over what the list of chats has found: it looks further up, where a
  /// thread can have unread messages of its own.
  void showUnread(List<Message> messages) {
    if (identical(messages, _unread)) return;
    _unread = messages;
    _publish();
  }

  Map<String?, int> _unreadOf(Reading reading) {
    final result = <String?, int>{};
    for (final message in [
      ...reading.unread,
      if (!reading.isAll)
        for (final other in _unread)
          if (!_index.has(other.id) &&
              !reading.ended.containsKey(other.threadId))
            other,
    ]) {
      result.update(message.threadId, (n) => n + 1, ifAbsent: () => 1);
    }
    return result;
  }

  void _onInStep() {
    _issues = _findIssues();
    _index.refreshProtection();
    if (_isOffline) {
      _isOffline = false;
      _fetchFailures = 0;
      // Unless the server has asked for it.
      if (!_isLimited) _endFetchPause();
      polls.onOnline();
    }
    _publish();
  }

  void _onOffline() {
    _isOffline = true;
    // The server says only when the writing begins and ends, and the end would
    // be missed.
    _typing = const [];
    _publish();
  }

  void _onUpdate(JoinedRoomUpdate update) {
    final events = [...?update.state, ...?update.timeline?.events];
    if (events.any((e) => e.type == EventTypes.RoomMember)) {
      _index.refreshNames();
    }
    if (events.any((e) => e.type == EventTypes.RoomPowerLevels)) {
      _index.refreshRights();
    }
    for (final ephemeral in update.ephemeral ?? const <BasicEvent>[]) {
      if (ephemeral.type == 'm.receipt') _index.refreshReceipts();
      if (ephemeral.type == 'm.typing') {
        final ids = ephemeral.content['user_ids'];
        _typing = [
          if (ids is List)
            for (final id in {...ids.whereType<String>()}.take(20))
              if (id != _client.userID &&
                  !_client.ignored.contains(id) &&
                  id.isValidMatrixIdStrict())
                id,
        ];
      }
    }
    _publish();
  }

  /// After a gap the SDK drops all messages that are not in the sync, also the
  /// own ones that wait or have failed.
  Future<void> _restoreUnsent() async {
    final store = _client.store;
    final events = _timeline.events;
    await store.transaction(() async {
      final unsent = await store.getEventList(_room, onlySending: true);
      events.insertAll(0, [
        for (final event in unsent)
          if (!events.any((e) => e.matchesEventOrTransactionId(event.eventId)))
            event,
      ]);
    });
    _publish();
  }

  void _publish() {
    if (_states.isClosed || !_isOpen) return;
    final before = state;
    _index.update(_timeline.events);
    attachments.refresh();
    final hasNewMessages = !identical(_published, _index.messages);
    _published = _index.messages;
    final reading = _index.reading;
    final next = before.next(
      messages: hasNewMessages ? _index.messages : null,
      hasOlder:
          (_hasStored || _room.prev_batch != null) &&
          _timeline.events.lastOrNull?.type != EventTypes.RoomCreate,
      issues: _issues,
      typing: [for (final id in _typing) _index.person(id)],
      pins: _pins(),
      rights: _rights,
      readUpTo: reading.upTo,
      readUpToOf: reading.upToOf,
      unreadOf: _unreadOf(reading),
      isMember: _isMember,
    );
    unawaited(_fetchWanted());
    polls.loadDoubted();
    unawaited(_loadPeople());
    if (!hasNewMessages &&
        next.hasOlder == before.hasOlder &&
        sameItems(next.issues, before.issues) &&
        sameItems(next.typing, before.typing) &&
        sameItems(next.pins, before.pins) &&
        next.rights == before.rights &&
        next.isMember == before.isMember &&
        next.readUpTo == before.readUpTo &&
        sameEntries(next.readUpToOf, before.readUpToOf) &&
        sameEntries(next.unreadOf, before.unreadOf)) {
      return;
    }
    state = next;
    _states.add(next);
  }

  /// The SDK does not tell the room when it is left, which goes on saying that
  /// the user is in it.
  bool get _isMember => identical(_client.getRoomById(_room.id), _room);

  ChatRights get _rights {
    if (!_isMember) return const ChatRights();
    final canDelete = _room.canSendEvent(EventTypes.Redaction);
    final canSend = _room.canSendDefaultMessages;
    final hasThreads = canSend && takesThreads(_room);
    // Of an encrypted event the server does not see what it is. In the others
    // people can be allowed to vote who may not write.
    final isEncrypted = _client.isEncrypted(_room);
    bool canPoll(String type) =>
        !_room.isExtinct && (isEncrypted ? canSend : _room.canSendEvent(type));
    return ChatRights(
      canSend: canSend,
      canSendStickers: canSend && canSendStickers(_room),
      canStartThread: hasThreads,
      sendsThreads: hasThreads,
      canStartPoll: canSend && canPoll(PollEventContent.startType),
      canVote: canPoll(PollEventContent.responseType),
      canEndPoll: canPoll(PollEventContent.endType),
      canReact: _room.canSendEvent(EventTypes.Reaction),
      canDeleteOwn: canDelete,
      canDeleteOthers: canDelete && _room.canRedact,
      canPin: _room.canChangeStateEvent(EventTypes.RoomPinnedEvents),
    );
  }

  List<Pin> _pins() {
    final pinned = <String, PendingChange?>{
      for (final id in pinnedIn(_room)) id: null,
    };
    for (final action in _queue.of(_room.id)) {
      final isPin = action.kind == ActionKind.pin;
      if (!isPin && action.kind != ActionKind.unpin) continue;
      if (!isPin && !action.hasFailed) {
        pinned.remove(action.target);
        continue;
      }
      pinned[action.target] = PendingChange(
        id: action.id,
        kind: isPin ? ChangeKind.pin : ChangeKind.unpin,
        delivery: action.hasFailed ? Delivery.failed : Delivery.sending,
      );
    }
    return [
      for (final (i, MapEntry(:key, :value)) in pinned.entries.indexed)
        Pin(
          _index.reference(key, isWanted: _loadsPins || i == pinned.length - 1),
          pending: value,
        ),
    ];
  }

  /// One after the other, from the server of the account. Anybody can name
  /// any number of messages that are nowhere, so a server that is in trouble
  /// is asked less and less.
  Future<void> _fetchWanted() async {
    if (_isFetching || _fetchPause != null) return;
    _isFetching = true;
    Duration? limit;
    try {
      while (limit == null && !_states.isClosed) {
        final ids = _index.wanted.difference(_notFetched);
        if (ids.isEmpty) break;
        // Together, as this reads all of the chat that is stored.
        final edits = await _client.store.editsOf(_room, ids);
        for (final id in ids) {
          if (_states.isClosed) return;
          try {
            final message = await _client
                .fetchMessage(_room, EventId(id), edits[id] ?? const [])
                .timeout(const Duration(seconds: 35));
            _index.addFetched(id, message);
            _fetchFailures = 0;
          } catch (e) {
            _notFetched.add(id);
            limit = limitOf(e);
            if (limit != null) break;
            // The others would fare no better.
            if (failureOf(e) == AccountFailure.unreachable) {
              _notFetched.addAll(ids);
              break;
            }
            continue;
          }
          _update ??= Timer(Duration.zero, _onTimer);
        }
      }
    } catch (_) {
      return; // closed meanwhile
    } finally {
      _isFetching = false;
    }
    if (_states.isClosed || limit == null && _notFetched.isEmpty) return;
    _isLimited = limit != null;
    _fetchPause = Timer(limit ?? waitAfter(++_fetchFailures), () {
      _endFetchPause();
      _publish();
    });
  }

  var _isLimited = false;

  void _endFetchPause() {
    _fetchPause?.cancel();
    _fetchPause = null;
    _notFetched.clear();
    _isLimited = false;
  }

  void _onTimer() {
    _update = null;
    _publish();
  }

  Future<void> _loadPeople() async {
    final unknown = _index.unknownPeople.difference(_askedPeople);
    if (unknown.isEmpty) return;
    _askedPeople.addAll(unknown);
    try {
      await _client.loadMembers(_room, unknown);
    } catch (_) {
      return; // closed meanwhile
    }
    _index.refreshNames();
    _publish();
  }

  List<RecipientIssue> _findIssues() => [
    if (_client.isEncrypted(_room)) ..._findIssuesOfPeople(),
  ];

  List<RecipientIssue> _findIssuesOfPeople() => [
    if (_client.changedIdentityOf(_client.userID!) case final key?)
      RecipientIssue(
        _client.userID!,
        RecipientProblem.identityChanged,
        identity: key,
      ),
    for (final user in _room.getParticipants([
      Membership.join,
      Membership.invite,
    ]))
      if (user.id != _client.userID) ?_issueWith(user.id),
  ];

  RecipientIssue? _issueWith(String userId) {
    final changed = _client.changedIdentityOf(userId);
    if (changed != null) {
      return RecipientIssue(
        userId,
        RecipientProblem.identityChanged,
        name: nameOf(_room, userId),
        identity: changed,
      );
    }
    final keys = _client.userDeviceKeys[userId];
    if (keys == null || keys.outdated && keys.deviceKeys.isEmpty) {
      return null; // not known yet
    }
    if (keys.deviceKeys.isEmpty) {
      return RecipientIssue(
        userId,
        RecipientProblem.noKeys,
        name: nameOf(_room, userId),
      );
    }
    return keys.deviceKeys.values.every(_client.isConfirmed)
        ? null
        : RecipientIssue(
            userId,
            RecipientProblem.unconfirmedDevices,
            name: nameOf(_room, userId),
          );
  }

  @override
  Stream<TimelineState> get states => _states.stream;

  @override
  Future<void> loadOlder() => quietly(
    () => _loading ??= _loadOlder().whenComplete(() => _loading = null),
  );

  /// The SDK's own function counts unsent messages as stored ones and skips as
  /// many of those.
  Future<void> _loadOlder() async {
    final store = _client.store;
    final events = _timeline.events;
    // No sync comes in between, so both lists stay in step.
    await store.transaction(() async {
      final older = await store.getEventList(
        _room,
        start: events.where((e) => e.status.isSent).length,
        limit: Room.defaultHistoryCount,
      );
      await _client.loadMembers(_room, {
        for (final event in older) event.senderId,
      });
      _hasStored = older.isNotEmpty;
      events.addAll(older);
    });
    if (!_hasStored) await _client.loadHistory(_room);
    _index.refreshNames();
    _publish();
  }

  /// Events of one step of [loadUntil].
  static const _step = 200;

  @override
  Future<bool> loadUntil(String messageId, {bool Function()? isStopped}) =>
      quietly(() async {
        while (_loading != null) {
          await _loading!.onError((_, _) {});
        }
        final loading = _loadUntil(messageId, isStopped ?? () => false);
        _loading = loading.then<void>((_) {});
        // Whoever loads older ones meanwhile hears of a failure, too.
        _loading!.ignore();
        try {
          return await loading;
        } finally {
          _loading = null;
        }
      });

  Future<bool> _loadUntil(String id, bool Function() isStopped) async {
    final store = _client.store;
    final events = _timeline.events;
    bool isHere() => _index.messageEvent(id) != null;
    try {
      while (!isHere()) {
        if (_states.isClosed || isStopped()) return false;
        var hasMore = false;
        await store.transaction(() async {
          final start = events.where((e) => e.status.isSent).length;
          final place = (await store.eventIds(_room)).indexOf(id);
          if (place < start) return;
          hasMore = true;
          final older = await store.getEventList(
            _room,
            start: start,
            limit: min(_step, place + 1 - start),
          );
          await _client.loadMembers(_room, {
            for (final event in older) event.senderId,
          });
          events.addAll(older);
        });
        if (!hasMore) return false;
        // A part of the work after each step, instead of all at the end.
        _index.update(events);
        await Future<void>.delayed(Duration.zero);
      }
      return true;
    } finally {
      _index.refreshNames();
      _publish();
    }
  }

  @override
  Future<void> send(String text, {SendTarget target = SendTarget.main}) =>
      quietly(() async {
        await _client.post(_room, {
          'msgtype': MessageTypes.Text,
          'body': text,
          ...await _prepareSending(target),
        });
      });

  @override
  Future<void> sendNew(
    NewContent content, {
    SendTarget target = SendTarget.main,
  }) => quietly(() async {
    if (content is NewPoll) {
      if (content.problem != null) throw _refused;
      if (!_rights.canStartPoll) {
        throw const AccountException.refused(RefusalReason.notAllowed);
      }
    }
    if (content is NewSticker) return attachments.sendSticker(content, target);
    final event = eventFor(content);
    await _client.post(_room, {
      ...event.content,
      ...await _prepareSending(target),
    }, type: event.type);
  });

  /// What every new message says besides its content. Fails if none can be sent.
  /// The only place that says what a new message answers and where it stands.
  Future<Map<String, Object?>> _prepareSending(SendTarget target) async {
    final SendTarget(:replyTo) = target;
    var threadId = target.threadId;
    if (threadId != null &&
        !isEventId(threadId) &&
        _index.message(threadId) == null) {
      // A draft can still name an own message by the ID that it had before it
      // was sent, and that message is far up now.
      _requireOpen();
      threadId = await _client.sentIdOf(_room, threadId) ?? threadId;
    }
    _requireKnownIdentities();
    // A text for a thread never goes to the main lane instead.
    if (!_rights.canSend || threadId != null && !_rights.sendsThreads) {
      throw const AccountException.refused(RefusalReason.notAllowed);
    }
    final answered = replyTo == null ? null : _index.answerable(replyTo);
    if (replyTo != null && answered == null) throw _refused;
    final root = threadId == null ? null : _index.threadRoot(threadId);
    if (threadId != null && root == null) throw _refused;
    // It would stand in one lane and speak to another.
    if (root != null &&
        answered != null &&
        !_index.isInThread(answered, root)) {
      throw _refused;
    }
    unawaited(setTyping(false));
    // Without the quote of the answered message that older apps expect: it
    // would go on when that message is deleted.
    return {
      // Always: without it everybody whose name is in the text is called.
      'm.mentions': {
        if (answered != null && answered.senderId != _client.userID)
          'user_ids': [answered.senderId],
      },
      if (root != null || answered != null)
        'm.relates_to': {
          if (root != null) ...{
            'rel_type': RelationshipTypes.thread,
            'event_id': root,
            // Without a real answer the client puts the last message of the
            // thread here when this one leaves. It calls nobody.
            'is_falling_back': answered == null,
          },
          'm.in_reply_to': {'event_id': answered?.eventId ?? root!},
        },
    };
  }

  static const _refused = AccountException(AccountFailure.refused);

  /// The event of a message that something can be done with.
  Event _present(String messageId) {
    _requireOpen();
    final message = _index.message(messageId);
    final event = _index.messageEvent(messageId);
    if (event == null || message?.content is RedactedContent) throw _refused;
    return event;
  }

  @override
  Future<void> edit(String messageId, String text) => quietly(() async {
    final event = _present(messageId);
    final message = _index.message(messageId)!;
    _requireKnownIdentities();
    final isFile = message.content is AttachmentContent;
    if (!state.canEdit(message) || !isFile && text.trim().isEmpty) {
      throw _refused;
    }
    final preview = switch (message.content) {
      TextContent(:final preview?) => _index.previewFrom(preview.source),
      _ => null,
    };
    // Without the relations and mentions of the message.
    final edited = isFile
        ? withCaption({
            for (final MapEntry(:key, :value) in withoutPreviews(
              event.content,
            ).entries)
              if ((!key.startsWith('m.') || key == 'm.voice') &&
                  (key != waitingFiles || !event.status.isSynced))
                key: value,
          }, text)
        : {
            'msgtype': event.messageType,
            'body': text,
            ...keptPreview(preview, text),
          };
    final unsent = _index.unsentRelations(messageId, onlyEdits: true);
    if (event.status.isError) {
      final below = _index.unsentInThread(messageId);
      // Nobody has the first text.
      await _client.postAgain(
        event,
        content: {
          for (final key in ['m.mentions', 'm.relates_to'])
            key: ?event.content[key],
          ...edited,
        },
      );
      await _cancelAll(unsent);
      return _postFailedAgain(below);
    }
    final isSame = switch (message.content) {
      AttachmentContent(:final caption) => caption == text,
      final TextContent content => content.text == text,
      _ => false,
    };
    if (unsent.isEmpty && isSame) return;
    // The new one first: nothing is lost if the program ends in between.
    await _client.post(_room, {
      ...edited,
      'body': '* ${edited['body']}',
      // Whoever was named by the message is not called again.
      'm.mentions': <String, Object?>{},
      'm.new_content': {...edited, 'm.mentions': ?event.content['m.mentions']},
      'm.relates_to': {
        'rel_type': RelationshipTypes.edit,
        'event_id': event.eventId,
      },
    });
    await _cancelAll(unsent);
  });

  @override
  List<MessageVersion> versionsOf(String messageId) =>
      _index.versionsOf(messageId);

  @override
  Future<void> delete(String messageId, {String? reason}) => quietly(() async {
    final event = await _deletable(messageId);
    await _cancelAll(_index.unsentRelations(messageId));
    if (!event.status.isSent) return _cancelAll([event]);
    final words = cleanText(reason, maxReason).trim();
    await _queue.add(
      _room.id,
      ActionKind.delete,
      target: event.eventId,
      value: words.isEmpty ? null : words,
    );
    // The message is not shown any more. If the server refuses to delete it,
    // the files can be loaded again.
    await _client.files.forget(_room.id, event.eventId);
  });

  /// One that was chosen before the app was closed can be far up now.
  Future<Event> _deletable(String messageId) async {
    _requireOpen();
    if (_index.messageEvent(messageId) != null) {
      final event = _present(messageId);
      if (!state.canDelete(_index.message(messageId)!)) throw _refused;
      return event;
    }
    final event = isEventId(messageId)
        ? await _client.store.getEventById(EventId(messageId), _room)
        : null;
    final isAllowed = event?.senderId == _client.userID
        ? _rights.canDeleteOwn
        : _rights.canDeleteOthers;
    if (event == null ||
        event.redacted ||
        !event.status.isSent ||
        !shownTypes.contains(event.type) && !isLivePlace(event) ||
        !isAllowed) {
      throw _refused;
    }
    return event;
  }

  @override
  Future<void> react(String messageId, String symbol) => quietly(() async {
    final event = _present(messageId);
    _requireKnownIdentities();
    if (!state.rights.canReact || !isSingleSymbol(symbol)) throw _refused;
    final own = _index.ownReactions(messageId, symbol);
    if (own.isNotEmpty) {
      return _postFailedAgain(own);
    }
    final gone = _index.ownReactions(messageId, symbol, takenBack: true);
    if (await _queue.keepReaction(_room.id, gone.map((e) => e.eventId))) {
      return;
    }
    await _client.post(_room, {
      'm.relates_to': {
        'rel_type': RelationshipTypes.reaction,
        'event_id': event.eventId,
        'key': symbol,
      },
    }, type: EventTypes.Reaction);
  });

  @override
  Future<void> takeBackReaction(String messageId, String symbol) =>
      quietly(() async {
        _present(messageId);
        for (final event in _index.ownReactions(messageId, symbol)) {
          event.status.isSent
              ? await _queue.add(
                  _room.id,
                  ActionKind.takeBackReaction,
                  target: event.eventId,
                )
              : await _cancelAll([event]);
        }
      });

  @override
  Future<void> pin(String messageId) => quietly(() async {
    final event = _present(messageId);
    if (!state.canPin(_index.message(messageId)!)) throw _refused;
    await _queue.add(_room.id, ActionKind.pin, target: event.eventId);
  });

  @override
  Future<void> unpin(String messageId) => quietly(() async {
    _requireOpen();
    final id = _index.messageEvent(messageId)?.eventId ?? messageId;
    if (!state.rights.canPin || !isEventId(id)) throw _refused;
    await _queue.add(_room.id, ActionKind.unpin, target: id);
  });

  @override
  Future<void> report(String messageId, {String? reason}) => quietly(() async {
    _requireOpen();
    final event = _index.messageEvent(messageId);
    if (event == null || !state.canReport(_index.message(messageId)!)) {
      throw _refused;
    }
    await _client
        .reportEvent(
          _room.id,
          event.eventId,
          reason: cleanLines(reason, maxReason) ?? '',
        )
        .timeout(const Duration(seconds: 35));
  });

  @override
  Future<void> loadPins() => quietly(() async {
    _requireOpen();
    _loadsPins = true;
    _publish();
  });

  @override
  Future<void> setTyping(bool isTyping) => quietly(() async {
    if (_states.isClosed) return;
    final since = _ownTyping?.elapsed;
    if (isTyping ? since != null && since < _typingRepeat : since == null) {
      return;
    }
    _ownTyping = isTyping ? (Stopwatch()..start()) : null;
    // In order, or a late "is writing" would stay.
    _typingSent = _typingSent
        .then(
          (_) => _room.setTyping(isTyping, timeout: _typingEnd.inMilliseconds),
        )
        .onError((_, _) {});
  });

  @override
  Future<void> retry(String id) => quietly(() async {
    if (await _queue.retry(id)) return;
    _requireKnownIdentities();
    final event = await _unsent(id);
    if (event == null || !event.status.isError) return;
    final others = [
      ..._index.unsentRelations(id),
      ..._index.unsentInThread(id),
    ];
    await _client.postAgain(event);
    // They failed because of the message.
    await _postFailedAgain(others);
  });

  Future<void> _postFailedAgain(List<Event> events) async {
    for (final event in events) {
      if (event.status.isError) await _client.postAgain(event);
    }
  }

  @override
  Future<void> cancel(String id) => quietly(() async {
    if (await _queue.cancel(id)) return;
    final event = await _unsent(id);
    if (event == null) return;
    await _cancelAll([..._index.unsentRelations(id), event]);
  });

  Future<void> _cancelAll(List<Event> events) async {
    for (final event in events) {
      await _client.cancel(_room, event.eventId);
    }
    _publish();
  }

  /// From the database, because the SDK's list has holes at times.
  Future<Event?> _unsent(String messageId) async {
    final event = await _client.store.getEventById(EventId(messageId), _room);
    return event == null || event.status.isSent || _client.isCancelled(event)
        ? null
        : event;
  }

  void _requireOpen() {
    if (_states.isClosed) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  void _requireKnownIdentities() {
    _requireOpen();
    if (_client.hasChangedIdentity(_room)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
  }

  @override
  Future<void> close() async {
    if (_states.isClosed) return;
    if (_ownTyping != null) unawaited(setTyping(false));
    _timeline.cancelSubscriptions();
    _update?.cancel();
    _fetchPause?.cancel();
    // At once, so that no further page is asked for.
    final pollsClosed = polls.close();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    attachments.close();
    await pollsClosed;
    unawaited(_states.close());
    _onClosed(this);
  }
}
