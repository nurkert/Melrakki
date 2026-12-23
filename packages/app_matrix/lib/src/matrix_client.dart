// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' show BaseResponse, Request;
import 'package:matrix/matrix.dart';

import 'identity_guard.dart';
import 'matrix_store.dart';
import 'secure_http.dart';
import 'trust_store.dart';

/// What the chat list needs first: state without members and one message.
///
/// Only for the first request. Kept for later ones, the limit would tear holes
/// into every timeline. Read receipts are not limited: later syncs deliver
/// only those that changed. See docs/prototypes/04-sync-speed.md.
final slimFilter = Filter(
  presence: EventFilter(limit: 0),
  room: RoomFilter(
    state: StateFilter(lazyLoadMembers: true),
    timeline: StateFilter(lazyLoadMembers: true, limit: 1),
  ),
);

/// Leaves only what is needed of the part of each event that is not the
/// sender's. The SDK keeps its own notes there, such as "still to be sent", and
/// would believe them also from the server: it could make us send its words.
void _clean(Iterable<MatrixEvent>? events) {
  for (final event in events ?? const <MatrixEvent>[]) {
    final unsigned = event.unsigned;
    if (unsigned == null) continue;
    event.unsigned = {
      for (final key in const ['transaction_id', 'prev_content'])
        key: ?unsigned[key],
      // An event as well. That there is one is enough.
      if (unsigned.containsKey('redacted_because'))
        'redacted_because': {
          'type': EventTypes.Redaction,
          'sender': event.senderId,
        },
    };
  }
}

/// The SDK's client with our defaults. All ways of the SDK to create a room,
/// to send a message and to give away a key end in a method overridden here.
final class MatrixClient extends Client with IdentityGuard {
  MatrixClient({
    required this.store,
    required this.trust,
    required SecureHttpClient httpClient,
    required Future<void> Function() waitForPassword,
    required this.onEnded,
  }) : super(
         'account',
         database: store,
         httpClient: httpClient,
         shareKeysWith: ShareKeysWith.crossVerified,
         onSoftLogout: (client) {
           (client as MatrixClient)._refusedToken = client.accessToken;
           return waitForPassword();
         },
         // Until then a message counts as being sent and is tried again.
         sendTimelineEventTimeout: const Duration(days: 1),
       );

  static const _requestTimeout = Duration(seconds: 35);

  final MatrixStore store;
  @override
  final TrustStore trust;

  /// The server ended the session for good.
  final Future<void> Function(MatrixClient client) onEnded;

  final _cancelled = <EventId>{};
  final _cancellations = StreamController<void>.broadcast();
  var _stopped = false;
  String? _refusedToken;

  /// Whether the last sync worked. The next one after a failure does not wait
  /// for news, so that the state shows at once.
  var _inStep = false;

  @override
  String? get accessToken => super.bearerToken;

  /// Every request asks here. While the password is needed they would all be
  /// refused, and the SDK repeats those of a waiting message each second.
  @override
  String? get bearerToken =>
      _refusedToken != null && _refusedToken == accessToken
      ? throw const AccountException(AccountFailure.unreachable)
      : super.bearerToken;

  /// The SDK takes a [MatrixException] as the final answer to a message, also
  /// if it came while the keys were shared, and tries again after anything
  /// else. A session to be renewed and a fault of the server are not final.
  @override
  Never unexpectedResponse(BaseResponse response, Uint8List body) {
    try {
      super.unexpectedResponse(response, body);
    } on MatrixException catch (e) {
      if (response.statusCode < 500 && e.error != MatrixError.M_UNKNOWN_TOKEN) {
        rethrow;
      }
      throw const AccountException(AccountFailure.unreachable);
    }
  }

  /// Ends all work, but deletes nothing and leaves the database open.
  Future<void> stop() async {
    _stopped = true;
    await dispose(closeDatabase: false);
    await store.close();
  }

  /// The SDK calls this for every kind of lost session and wipes all data,
  /// also when `init` only failed to read something.
  @override
  Future<void> clear({
    SessionClearReason reason = SessionClearReason.unspecified,
  }) => switch (reason) {
    SessionClearReason.initFailed => stop(),
    SessionClearReason.unknownToken ||
    SessionClearReason.softLogoutRefreshFailed => onEnded(this),
    _ => super.clear(reason: reason),
  };

  /// Decodes the answer in a helper isolate and starts with [slimFilter].
  /// Otherwise like the generated method; compare them on every SDK update.
  @override
  Future<SyncUpdate> sync({
    String? filter,
    String? since,
    bool? fullState,
    PresenceType? setPresence,
    int? timeout,
    bool? useStateAfter,
  }) async {
    if (!_inStep) timeout = 0;
    _inStep = false;
    if (since == null) filter = jsonEncode(slimFilter.toJson());
    final query = {
      'filter': ?filter,
      'since': ?since,
      'full_state': ?fullState?.toString(),
      'set_presence': ?setPresence?.name,
      'timeout': ?timeout?.toString(),
      'use_state_after': ?useStateAfter?.toString(),
    };
    final path = Uri(path: '_matrix/client/v3/sync', queryParameters: query);
    final request = Request('GET', baseUri!.resolveUri(path))
      ..headers['authorization'] = 'Bearer ${bearerToken!}';
    final response = await httpClient.send(request);
    final body = await response.stream.toBytes();
    // Not ours: the loop has to see that the session ended.
    if (response.statusCode != 200) super.unexpectedResponse(response, body);
    final update = await _decode(body);
    _inStep = true;
    return update;
  }

  // Static, so that the closure for the helper isolate captures only bytes.
  static Future<SyncUpdate> _decode(List<int> body) => Isolate.run(() {
    final update = SyncUpdate.fromJson(
      jsonDecode(utf8.decode(body)) as Map<String, Object?>,
    );
    for (final room in update.rooms?.join?.values ?? <JoinedRoomUpdate>[]) {
      _clean(room.state);
      _clean(room.timeline?.events);
    }
    for (final room in update.rooms?.leave?.values ?? <LeftRoomUpdate>[]) {
      _clean(room.state);
      _clean(room.timeline?.events);
    }
    return update;
  });

  @override
  Future<GetRoomEventsResponse> getRoomEvents(
    RoomId roomId,
    Direction dir, {
    String? from,
    String? to,
    int? limit,
    String? filter,
  }) async {
    final page = await super.getRoomEvents(
      roomId,
      dir,
      from: from,
      to: to,
      limit: limit,
      filter: filter,
    );
    _clean(page.chunk);
    _clean(page.state);
    return page;
  }

  @override
  Future<List<MatrixEvent>?> getMembersByRoom(
    RoomId roomId, {
    String? at,
    Membership? membership,
    Membership? notMembership,
  }) async {
    final members = await super.getMembersByRoom(
      roomId,
      at: at,
      membership: membership,
      notMembership: notMembership,
    );
    _clean(members);
    return members;
  }

  /// How many times the SDK is asking for the devices of people right now.
  var _deviceQueries = 0;

  @override
  Future<void> updateUserDeviceKeys({Set<String>? additionalUsers}) async {
    _deviceQueries++;
    try {
      await super.updateUserDeviceKeys(additionalUsers: additionalUsers);
    } finally {
      _deviceQueries--;
    }
  }

  /// While it asks for a person it did not know, the SDK has an empty list of
  /// their devices, and a message sent then would leave them out without a
  /// word. Without the list it asks and waits.
  @override
  Map<String, DeviceKeysList> get userDeviceKeys {
    final known = super.userDeviceKeys;
    bool isOpen(String user, DeviceKeysList list) =>
        user != userID && list.outdated && list.deviceKeys.isEmpty;
    if (_deviceQueries == 0 ||
        !known.entries.any((e) => isOpen(e.key, e.value))) {
      return known;
    }
    return {
      for (final MapEntry(:key, :value) in known.entries)
        if (!isOpen(key, value)) key: value,
    };
  }

  /// Without keys under a name or for a use that is not their own. The SDK
  /// takes both from the key itself: a device of somebody else, or a false
  /// identity that calls itself one, would pass as signed.
  @override
  Future<QueryKeysResponse> queryKeys(
    Map<String, List<String>> deviceKeys, {
    int? timeout,
  }) async {
    final answer = await super.queryKeys(deviceKeys, timeout: timeout);
    answer.deviceKeys?.forEach(
      (user, devices) => devices.removeWhere(
        (id, device) => device.userId != user || device.deviceId != id,
      ),
    );
    for (final (use, keys) in [
      ('master', answer.masterKeys),
      ('self_signing', answer.selfSigningKeys),
      ('user_signing', answer.userSigningKeys),
    ]) {
      keys?.removeWhere(
        (user, key) =>
            key.userId != user ||
            key.keys.length != 1 ||
            key.usage.length != 1 ||
            key.usage.single != use,
      );
    }
    return answer;
  }

  /// Never without encryption, whoever calls it. The SDK's own functions
  /// leave it out when the other person has no keys yet.
  @override
  Future<RoomId> createRoom({
    Map<String, Object?>? creationContent,
    List<StateEvent>? initialState,
    List<UserId>? invite,
    List<Invite3pid>? invite3pid,
    bool? isDirect,
    String? name,
    Map<String, Object?>? powerLevelContentOverride,
    CreateRoomPreset? preset,
    String? roomAliasName,
    String? roomVersion,
    String? topic,
    Visibility? visibility,
  }) => super.createRoom(
    creationContent: creationContent,
    initialState: [
      ...?initialState?.where((state) => state.type != EventTypes.Encryption),
      StateEvent(
        type: EventTypes.Encryption,
        stateKey: '',
        content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
      ),
    ],
    invite: invite,
    invite3pid: invite3pid,
    isDirect: isDirect,
    name: name,
    powerLevelContentOverride: powerLevelContentOverride,
    preset: preset,
    roomAliasName: roomAliasName,
    roomVersion: roomVersion,
    topic: topic,
    visibility: visibility,
  );

  /// The new identity key of [userId], if it is not the known one. A first
  /// one is known a moment later, when the SDK stores it.
  String? changedIdentityOf(String userId) {
    final current = userDeviceKeys[userId]?.masterKey?.publicKey;
    final known = trust.identityOf(userId);
    return known == null || current == known ? null : current;
  }

  /// Whether the user has proven that the identity the server names is theirs.
  bool get isOwnProven {
    final current = userDeviceKeys[userID]?.masterKey?.publicKey;
    return current != null &&
        current == trust.own(OwnNote.proven) &&
        changedIdentityOf(userID!) == null;
  }

  /// Whether the identity that the server names now has signed [device]. Says
  /// nothing about whose identity that is.
  bool isSigned(DeviceKeys device) =>
      !device.blocked &&
      device.hasValidSignatureChain(
        // A device that was compared once vouches for nobody.
        verifiedOnly: false,
        verifiedByTheirMasterKey: true,
        onlyValidateUserIds: {device.userId},
      );

  /// Whether the known identity of its owner has signed [device]. For the
  /// user's own it has to be proven: the first one seen can be the server's.
  bool isConfirmed(DeviceKeys device) =>
      changedIdentityOf(device.userId) == null &&
      (device.userId != userID || isOwnProven) &&
      isSigned(device);

  /// Also when the server says by now that it is not.
  bool isEncrypted(Room room) =>
      trust.isEncryptedRoom(room.id) ||
      room.getState(EventTypes.Encryption) != null;

  /// The SDK decrypts with any key it was given, whoever gave it and for
  /// whichever chat.
  Protection protectionOf(Event event) {
    if (event.type == EventTypes.Encrypted) return Protection.unconfirmed;
    final Event(:room, :senderId, :originalSource) = event;
    if (originalSource == null) {
      if (!isEncrypted(room)) return Protection.none;
      // The own copy until it comes back, and one whose source is deleted.
      if (!event.status.isSynced) return Protection.confirmed;
      return event.redacted ? Protection.unconfirmed : Protection.none;
    }
    final sessionId = originalSource.content['session_id'];
    if (_stopped || sessionId is! String) return Protection.unconfirmed;
    if (trust.isConfirmedSender(room.id, sessionId, senderId)) {
      return Protection.confirmed;
    }
    final session = encryption?.keyManager.getInboundGroupSession(
      room.id,
      sessionId,
    );
    if (session == null || session.roomId != room.id) {
      return Protection.unconfirmed;
    }
    // Straight from a device, a key has another format (version 2) than from a
    // backup, whose words about the sender nobody can check.
    final key = session.content['session_key'];
    if (key is! String || !key.startsWith('Ag')) return Protection.restored;
    final devices = userDeviceKeys[senderId]?.deviceKeys.values;
    final isOwnDevice =
        senderId == userID && session.senderKey == encryption?.identityKey;
    if (!isOwnDevice &&
        !(devices ?? const []).any(
          (d) => d.curve25519Key == session.senderKey && isConfirmed(d),
        )) {
      return Protection.unconfirmed;
    }
    unawaited(trust.confirmSender(room.id, sessionId, senderId));
    return Protection.confirmed;
  }

  /// Includes the own account: whoever replaces its identity can add devices.
  bool hasChangedIdentity(Room room) =>
      isEncrypted(room) &&
      room
          .getParticipants([Membership.join, Membership.invite])
          .map((user) => user.id)
          .followedBy([userID!])
          .any((id) => changedIdentityOf(id) != null);

  /// Room keys go to confirmed devices, secrets and old room keys only to those
  /// of the user that are full devices as well.
  @override
  Future<void> sendToDeviceEncrypted(
    List<DeviceKeys> deviceKeys,
    String eventType,
    Map<String, dynamic> message, {
    String? messageId,
    bool onlyVerified = false,
  }) async {
    final allowed = switch (eventType) {
      EventTypes.RoomKey => deviceKeys.where(
        (d) => isConfirmed(d) && changedIdentityOf(userID!) == null,
      ),
      EventTypes.SecretSend || EventTypes.ForwardedRoomKey => deviceKeys.where(
        (d) =>
            d.userId == userID &&
            trust.isFullDevice(d.deviceId, d.ed25519Key) &&
            isConfirmed(d),
      ),
      _ => deviceKeys,
    }.toList();
    if (allowed.isEmpty) return;
    await super.sendToDeviceEncrypted(
      allowed,
      eventType,
      message,
      messageId: messageId,
      onlyVerified: onlyVerified,
    );
  }

  /// The last step of every message, after its keys were shared.
  @override
  Future<EventId> sendMessage(
    RoomId roomId,
    String eventType,
    String txnId,
    Map<String, Object?> body,
  ) async {
    // Never answered, so the message stays marked as unsent in the database.
    if (_stopped) return Completer<EventId>().future;
    final room = getRoomById(roomId);
    if (_cancelled.contains(txnId) ||
        room == null ||
        // The SDK sends plain text when it could not load its encryption, and
        // when the server says that the user left and joined a plain chat.
        eventType != EventTypes.Encrypted && isEncrypted(room) ||
        hasChangedIdentity(room)) {
      throw MatrixException.fromJson({'errcode': 'M_FORBIDDEN'});
    }
    try {
      return await super
          .sendMessage(roomId, eventType, txnId, body)
          .timeout(_requestTimeout);
    } catch (e) {
      if (e is EventTooLarge || e is MatrixException) rethrow;
      await Future.any([
        onSyncStatus.stream.firstWhere((s) => s.status == SyncStatus.finished),
        _cancellations.stream.first,
      ]);
      throw const AccountException(AccountFailure.unreachable);
    }
  }

  /// Stores the message and starts sending it.
  Future<void> post(Room room, Map<String, Object?> content) =>
      _enqueue(room, EventId(generateUniqueTransactionId()), content);

  Future<void> postAgain(Event event) =>
      _enqueue(event.room, event.eventId, event.content);

  /// Completes when the message is stored and has its place in the SDK's queue,
  /// which sends one after the other.
  Future<void> _enqueue(
    Room room,
    EventId id,
    Map<String, Object?> content,
  ) async {
    final stored = onTimelineEvent.stream.firstWhere((e) => e.eventId == id);
    final sent = room.sendEvent({...content}, txid: id);
    // The second one fails if the message could not be stored.
    await Future.any([stored, sent]);
    sent.ignore();
    stored.ignore();
    await store.transaction(() async {}); // the one that stores it has ended
  }

  bool isCancelled(Event event) => _cancelled.contains(event.eventId);

  /// Does not wait for the SDK's queue, which can stand still for days. When it
  /// is this message's turn, [sendMessage] refuses it.
  Future<void> cancel(Room room, EventId id) async {
    _cancelled.add(id);
    _cancellations.add(null);
    await store.transaction(() async {
      await store.removeEvent(id, room.id);
      if (room.lastEvent?.eventId != id) return;
      // The SDK would show a deleted message in the chat list.
      final others = await store.getEventList(room, limit: 30);
      // ignore: invalid_use_of_internal_member, nothing else repairs it
      room.lastEvent = others
          .where((e) => roomPreviewLastEvents.contains(e.type))
          .firstOrNull;
      await store.storeRoomUpdate(
        room.id,
        JoinedRoomUpdate(),
        room.lastEvent,
        this,
      );
    });
    onCancelSendEvent.add(id);
  }

  /// The SDK stores its own messages through here at every step, a refused one
  /// again as failed. One that was taken back stays away. If the server was
  /// faster it has a new ID by now and is stored.
  @override
  Future<void> handleSync(SyncUpdate sync, {Direction? direction}) {
    for (final room in sync.rooms?.join?.values ?? <JoinedRoomUpdate>[]) {
      room.timeline?.events?.removeWhere((e) => _cancelled.contains(e.eventId));
    }
    return super.handleSync(sync, direction: direction);
  }

  /// Sends what was not sent when the program ended, before anything new.
  Future<void> resumeSending() async {
    for (final MapEntry(key: roomId, value: ids)
        in (await store.unsentIds()).entries) {
      final room = getRoomById(roomId);
      if (room == null) continue;
      // All before the first is sent: reading an old one marks it as failed in
      // the database, and sending has to come after that.
      final events = [
        for (final id in ids) ?await store.getEventById(id, room),
      ];
      for (final event in events) {
        if (event.status.isSending) await postAgain(event);
      }
    }
  }

  /// Fetches and stores a page of older messages.
  ///
  /// The SDK's own function overwrites the position that a sync with a gap has
  /// set in the meantime, and what lies in the gap can never be loaded.
  Future<void> loadHistory(Room room) async {
    // Joined again, it is another room to the SDK.
    bool isOpen() => identical(getRoomById(room.id), room);
    while (room.prev_batch != null && isOpen()) {
      final from = room.prev_batch;
      final page = await getRoomEvents(
        room.id,
        Direction.b,
        from: from,
        limit: Room.defaultHistoryCount,
        filter: jsonEncode(StateFilter(lazyLoadMembers: true).toJson()),
      );
      var isStored = false;
      await store.transaction(() async {
        if (room.prev_batch != from || !isOpen()) return;
        isStored = true;
        // ignore: invalid_use_of_internal_member, as the function replaced here
        room.prev_batch = page.end;
        await store.setRoomPrevBatch(page.end, room.id, this);
        if (page.chunk.isEmpty) return;
        await handleSync(
          SyncUpdate(
            nextBatch: '',
            rooms: RoomsUpdate(
              join: {
                room.id: JoinedRoomUpdate(
                  state: page.state,
                  timeline: TimelineUpdate(
                    events: page.chunk,
                    limited: false,
                    prevBatch: page.end,
                  ),
                ),
              },
            ),
          ),
          direction: Direction.b,
        );
      });
      if (isStored) return;
    }
  }

  /// The keys used so far went out without this person.
  Future<void> renewKeysWith(String userId) async {
    final keys = encryption!.keyManager;
    for (final room in rooms.where((room) => room.encrypted)) {
      await keys.loadOutboundGroupSession(room.id);
      if (keys.getOutboundGroupSession(room.id)?.devices.containsKey(userId) ??
          false) {
        await keys.clearOrUseOutboundGroupSession(room.id, wipe: true);
      }
    }
  }
}
