// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'matrix_client.dart';
import 'quiet.dart';

const _shownTypes = {EventTypes.Message, EventTypes.Encrypted};
const _textTypes = {MessageTypes.Text, MessageTypes.Notice, MessageTypes.Emote};

/// The name a member chose, without what could hide something.
String nameOf(Room room, String userId) {
  final member = room.getState(EventTypes.RoomMember, userId);
  final name = member?.content['displayname'];
  final clean = name is String ? cleanName(name) : '';
  return clean.isEmpty ? UserId(userId).localpart : clean;
}

/// The names in one chat at one moment. Members the server has not told about
/// yet are missing.
final class RoomNames {
  RoomNames(this._room);

  final Room _room;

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

  final _known = <String, (String, bool)>{};

  /// The name of [userId], and whether it does not say who that is: somebody
  /// else has it too, or it poses as an ID.
  (String, bool) of(String userId) => _known.putIfAbsent(userId, () {
    final name = nameOf(_room, userId);
    final isShared =
        (_counts[comparableName(name)] ?? 0) > 1 ||
        name.contains(_idLike) && name != userId;
    return (name, isShared);
  });

  static final _idLike = RegExp(r'@\S+:\S');
}

/// Null for events that are not messages.
Message? toMessage(MatrixClient client, Event event, [RoomNames? names]) {
  if (!_shownTypes.contains(event.type) || _isComparison(event)) return null;
  final (name, isShared) = event.senderId == client.userID
      ? (nameOf(event.room, event.senderId), false)
      : (names ?? RoomNames(event.room)).of(event.senderId);
  return Message(
    id: event.eventId,
    senderId: event.senderId,
    senderName: name,
    isNameShared: isShared,
    time: event.originServerTs,
    content: event.redacted
        ? const RedactedContent()
        : event.type == EventTypes.Encrypted
        ? const UndecryptableContent()
        : _textTypes.contains(event.messageType)
        ? TextContent(event.text)
        : const UnsupportedContent(),
    protection: client.protectionOf(event),
    delivery: event.senderId != client.userID
        ? null
        : event.status.isError
        ? Delivery.failed
        : event.status.isSending
        ? Delivery.sending
        : Delivery.sent,
  );
}

/// The first step of a comparison comes as a message.
bool _isComparison(Event event) =>
    event.messageType == EventTypes.KeyVerificationRequest;

final class MatrixTimeline implements ChatTimeline {
  MatrixTimeline._(this._client, this._room, this._onClosed);

  final MatrixClient _client;
  final Room _room;
  final void Function(MatrixTimeline) _onClosed;
  late final Timeline _timeline;
  final _subscriptions = <StreamSubscription<void>>[];
  Timer? _update;
  Future<void>? _loading;

  /// Whether the database can have older messages than the timeline.
  var _hasStored = true;
  final _states = StreamController<TimelineState>.broadcast();

  @override
  late TimelineState state;

  static Future<MatrixTimeline> open(
    MatrixClient client,
    Room room, {
    required void Function(MatrixTimeline) onClosed,
  }) async {
    final result = MatrixTimeline._(client, room, onClosed);
    var ready = false;
    // In a transaction, so that no message is sent while the list is read. It
    // would be missing, as its ID changes.
    await client.store.transaction(() async {
      result._timeline = await room.getTimeline(
        // Once for all events that arrive together.
        onUpdate: () => ready && !(result._update?.isActive ?? false)
            ? result._update = Timer(Duration.zero, result._publish)
            : null,
      );
    });
    ready = true;
    result._subscriptions
      // The lists of devices are current once a sync is finished.
      ..add(
        client.onSyncStatus.stream
            .where((s) => s.status == SyncStatus.finished)
            .listen((_) => result._publish()),
      )
      // After the SDK, which began to listen in `getTimeline`.
      ..add(
        client.onSync.stream
            .where((s) => s.rooms?.join?[room.id]?.timeline?.limited ?? false)
            .listen((_) => result._restoreUnsent()),
      );
    result._publish();
    if (room.encrypted) unawaited(result._loadRecipients());
    return result;
  }

  /// Members come late, and their devices only with the first message.
  Future<void> _loadRecipients() async {
    await _room.getUserDeviceKeys();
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
    if (_states.isClosed) return;
    final names = RoomNames(_room);
    state = TimelineState(
      messages: [
        for (final event in _timeline.events)
          if (!_client.isCancelled(event)) ?toMessage(_client, event, names),
      ],
      hasOlder:
          (_hasStored || _room.prev_batch != null) &&
          _timeline.events.lastOrNull?.type != EventTypes.RoomCreate,
      issues: _client.isEncrypted(_room) ? _issues() : const [],
    );
    _states.add(state);
  }

  List<RecipientIssue> _issues() => [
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
      for (final id in {for (final event in older) event.senderId}) {
        if (_room.getState(EventTypes.RoomMember, id) != null) continue;
        if (await store.getUser(id, _room) case final user?) {
          // ignore: invalid_use_of_internal_member, as the SDK's own paging
          _room.setState(user);
        }
      }
      _hasStored = older.isNotEmpty;
      events.addAll(older);
    });
    if (!_hasStored) await _client.loadHistory(_room);
    _publish();
  }

  @override
  Future<void> send(String text) => quietly(() async {
    _requireKnownIdentities();
    await _client.post(_room, {'msgtype': MessageTypes.Text, 'body': text});
  });

  @override
  Future<void> retry(String messageId) => quietly(() async {
    _requireKnownIdentities();
    final event = await _unsent(messageId);
    if (event != null && event.status.isError) await _client.postAgain(event);
  });

  @override
  Future<void> cancel(String messageId) => quietly(() async {
    final event = await _unsent(messageId);
    if (event == null) return;
    await _client.cancel(_room, event.eventId);
    _publish();
  });

  /// From the database, because the SDK's list has holes at times.
  Future<Event?> _unsent(String messageId) async {
    final event = await _client.store.getEventById(EventId(messageId), _room);
    return event == null || event.status.isSent || _client.isCancelled(event)
        ? null
        : event;
  }

  void _requireKnownIdentities() {
    if (_states.isClosed) {
      throw const AccountException(AccountFailure.wrongState);
    }
    if (_client.hasChangedIdentity(_room)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
  }

  @override
  Future<void> close() async {
    if (_states.isClosed) return;
    _timeline.cancelSubscriptions();
    _update?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    unawaited(_states.close());
    _onClosed(this);
  }
}
