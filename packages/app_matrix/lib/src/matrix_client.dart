// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart'
    show
        AbortableRequest,
        BaseResponse,
        Request,
        RequestAbortedException,
        Response;
import 'package:matrix/encryption.dart' show Encryption;
import 'package:matrix/matrix.dart';

import 'careful_encryption.dart';
import 'chat_names.dart';
import 'delayed_events.dart' show delayIdIn;
import 'file_transfers.dart';
import 'fresh_tokens.dart';
import 'identity_guard.dart';
import 'link_preview_event.dart';
import 'links.dart';
import 'matrix_store.dart';
import 'message_index.dart' show newsTypes;
import 'oauth.dart';
import 'search_notes.dart' show rowKey;
import 'secure_http.dart';
import 'trust_store.dart';
import 'untrusted.dart';
import 'workplace.dart';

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
/// would believe them also from the server: it could make us send its words, or
/// replace a message by naming its ID as the transaction of another one.
void _clean(Iterable<MatrixEvent>? events, String ownId) {
  for (final event in events ?? const <MatrixEvent>[]) {
    final unsigned = event.unsigned;
    if (unsigned == null) continue;
    final transaction = unsigned['transaction_id'];
    event.unsigned = {
      if (event.senderId == ownId &&
          transaction is String &&
          !isEventId(transaction))
        'transaction_id': transaction,
      // Tells which scheduled message it was, under one name.
      if (event.senderId == ownId) 'delay_id': ?delayIdIn(unsigned),
      'prev_content': ?unsigned['prev_content'],
      // An event as well, of which only this is shown.
      if (unsigned.containsKey('redacted_because'))
        'redacted_because': switch (unsigned['redacted_because']) {
          {'sender': final String sender, 'content': final Object? content} => {
            'type': EventTypes.Redaction,
            'sender': sender,
            'content': {
              if (content case {'reason': final String reason})
                'reason': cleanText(reason, maxReason),
            },
          },
          _ => {'type': EventTypes.Redaction, 'sender': ''},
        },
    };
  }
}

/// Makes sure that a deletion names one message only, as [json] came.
///
/// It is named beside the content up to version 10 of a room and in the content
/// from then on. Servers check only the right one and write it to both places.
/// The SDK believes the content, also where nobody has checked it.
void _checkDeletions(Object? json) {
  if (json is! Map) return;
  final events = switch (json) {
    {'chunk': final events} => events,
    {'timeline': {'events': final events}} => events,
    _ => null,
  };
  for (final event in events is List ? events : const <Object?>[]) {
    if (event
        case {
          'type': EventTypes.Redaction,
          'content': final Map<String, Object?> content,
        }
        when content.containsKey('redacts')) {
      // Whether that is right depends on the room.
      if (event['redacts'] == null) continue;
      final isClear = event['redacts'] == content.remove('redacts');
      if (!isClear) event.remove('redacts');
    }
  }
}

/// How much of the reason for a deletion is shown.
const maxReason = 500;

/// A message that is not in the open timeline, with later versions of it.
typedef FetchedMessage = ({Event event, List<Event> edits});

/// A message as the server keeps it until its time, with the type it is sent
/// as. Made by [MatrixClient.sealForLater].
typedef SealedMessage = ({String type, Map<String, Object?> content});

/// The SDK's client with our defaults. All ways of the SDK to create a room,
/// to send a message and to give away a key end in a method overridden here.
final class MatrixClient extends Client with IdentityGuard {
  MatrixClient({
    required this.store,
    required this.trust,
    required this.files,
    required this._network,
    required FreshTokens line,
    required this._waitForSignIn,
    required this.onEnded,
    required this.beforeSync,
    this.limits,
  }) : super(
         'account',
         database: store,
         httpClient: line,
         shareKeysWith: ShareKeysWith.crossVerified,
         roomPreviewLastEvents: {...newsTypes},
         onSoftLogout: (client) => (client as MatrixClient)._renew(),
         // Until then a message counts as being sent and is tried again.
         sendTimelineEventTimeout: const Duration(days: 1),
       ) {
    files.attach(this);
    limits?.owner = () => userID;
    line
      ..token = _usableToken
      ..refuses = limits?.refuses;
  }

  static const _requestTimeout = Duration(seconds: 35);

  /// The SDK asks for a new token this long before the end of the old one, or a
  /// little later.
  static const _margin = Duration(minutes: 2);
  static const _ignoredList = 'm.ignored_user_list';

  /// Many times what an honest answer to [ask] or a small picture has.
  static const _maxAnswer = 5 * 1000 * 1000;

  final MatrixStore store;
  @override
  final TrustStore trust;
  final FileTransfers files;

  /// What this device may take, null on one of the user's own.
  final WorkplaceLimits? limits;

  final SecureHttpClient _network;

  /// Completes when the user has signed in again.
  final Future<void> Function() _waitForSignIn;

  /// The server ended the session for good.
  final Future<void> Function(MatrixClient client) onEnded;

  final _cancelled = <EventId>{};

  /// What the server called the events sent from here, by their transaction.
  final _sentIds = <String, EventId>{};

  /// Told about a reaction or an edit that the server got although it was
  /// taken back. Unlike a message nobody would notice it.
  void Function(RoomId roomId, EventId id)? onArrivedAnyway;

  /// Asked before a reaction goes out, which waits for the answer.
  Future<void> Function(Room room, String message, String symbol)?
  beforeReaction;

  /// Told what a sync says before the SDK forgets what was there.
  final Future<void> Function(MatrixClient client, SyncUpdate update)
  beforeSync;
  final _cancellations = StreamController<void>.broadcast();
  var _stopped = false;
  String? _refusedToken;

  Encryption? _replaced;
  CarefulEncryption? _encryption;

  /// The SDK has no way to be given another one, and makes its own in `init`.
  @override
  CarefulEncryption? get encryption {
    final made = super.encryption;
    if (!identical(made, _replaced)) {
      _replaced = made;
      _encryption = made == null ? null : CarefulEncryption(client: this);
    }
    return _encryption;
  }

  /// Whether the last sync worked. The next one after a failure does not wait
  /// for news, so that the state shows at once.
  var _inStep = false;
  final _arrivals = Expando<Arrival>();

  /// How the news of [update] came here.
  Arrival arrivalOf(SyncUpdate update) => _arrivals[update] ?? Arrival.first;
  var _hasSynced = false;

  @override
  String? get accessToken => super.bearerToken;

  /// Every request asks here. While a new sign-in is needed they would all be
  /// refused, and the SDK repeats those of a waiting message each second.
  @override
  String? get bearerToken =>
      _refusedToken != null && _refusedToken == accessToken
      ? throw const AccountException(AccountFailure.unreachable)
      : super.bearerToken;

  /// Set once the tokens are not those of `init` any more.
  ({DateTime? end})? _renewed;
  String? _clientId;
  Future<void>? _refreshing;

  /// Refused by the server before its time, and there is no new one yet.
  String? _deadToken;

  /// Whether the session is about to be ended here.
  var isLeaving = false;

  /// Whether the session was begun in the browser: its tokens are renewed, and
  /// what the server wants confirmed happens on its own page.
  bool get isFromBrowser => _clientId != null;

  @override
  DateTime? get accessTokenExpiresAt =>
      _renewed == null ? super.accessTokenExpiresAt : _renewed!.end;

  bool _endsWithin(Duration time) =>
      accessTokenExpiresAt?.isBefore(DateTime.now().add(time)) ?? false;

  /// `init` does not tell it.
  Future<void> readAccess() async =>
      _clientId = (await store.sessionAccess()).clientId;

  /// The session goes on with what a new sign-in brought.
  Future<void> continueWith(
    String token, {
    DateTime? expiresAt,
    String? refresh,
    String? clientId,
  }) async {
    // Its answer would belong to the tokens from before.
    await _refreshing?.then((_) {}, onError: (_) {});
    await store.renewAccess(
      token: token,
      expiresAt: expiresAt,
      refresh: refresh,
      clientId: clientId,
    );
    _clientId = clientId;
    _use(token, expiresAt);
  }

  void _use(String token, DateTime? expiresAt) {
    accessToken = token;
    _renewed = (end: expiresAt);
    _refusedToken = _deadToken = null;
  }

  /// The SDK calls this when the token ends or the server refuses it. If it
  /// throws, the SDK tries again later.
  Future<void> _renew() async {
    final before = accessToken;
    // The first sync can be faster than what follows on `init`.
    await readAccess();
    if (isFromBrowser) {
      try {
        return await refreshAccessToken();
      } on OAuthRefusal {
        if (isLeaving) rethrow;
        // Somebody has signed in again meanwhile.
        if (accessToken != before) return;
      } on NoOAuth {
        // Until the token has ended for sure this may be a passing fault.
        if (isLeaving || _endsWithin(_margin) && !_endsWithin(Duration.zero)) {
          rethrow;
        }
        if (accessToken != before) return;
      } catch (_) {
        // The SDK also calls this a minute before the end.
        if (!_endsWithin(_margin)) _deadToken = before;
        rethrow;
      }
    }
    _refusedToken = before;
    await _waitForSignIn();
  }

  /// All who need a new token at the same time get the same one: the server
  /// takes a second use of the old refresh token for a theft.
  ///
  /// Unlike in the SDK the new tokens are stored before they are used. As long
  /// as nobody has used them the server also accepts the old one again, so the
  /// session survives an end of the program at any point.
  @override
  Future<void> refreshAccessToken({Duration? customRefreshTokenLifetime}) =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final (:refresh, :clientId) = await store.sessionAccess();
    if (refresh == null || clientId == null) throw const OAuthRefusal();
    final server = await _authServer();
    final tokens = await server.refresh(clientId, refresh);
    final isStored = await store.renewAccess(
      token: tokens.access,
      expiresAt: tokens.expiresAt,
      // Without a new one the old one stays valid.
      refresh: tokens.refresh ?? refresh,
      clientId: clientId,
      replaces: refresh,
    );
    if (isStored) _use(tokens.access, tokens.expiresAt);
  }

  Future<OAuthServer> _authServer() async =>
      await OAuthServer.describedBy(_network, homeserver!) ??
      (throw const NoOAuth());

  /// Requests that would be refused do not go out.
  Future<String> _usableToken() async {
    if (_endsWithin(const Duration(seconds: 5)) ||
        _deadToken != null && _deadToken == accessToken) {
      try {
        await refreshAccessToken();
      } on OAuthRefusal {
        // The sync finds out too and asks the user.
        throw const AccountException(AccountFailure.unreachable);
      } on NoOAuth {
        throw const AccountException(AccountFailure.unreachable);
      }
    }
    return bearerToken!;
  }

  /// Ends the session on the server. If possible with tokens that are new for
  /// sure: for one that has run out or was replaced the server says yes and
  /// does nothing. Throws [NoOAuth] if the server has no place for it any more.
  Future<void> revoke() async {
    var isFresh = true;
    try {
      await refreshAccessToken();
    } on OAuthRefusal catch (e) {
      if (e.isOver) return;
      isFresh = false;
    }
    final (:refresh, :clientId) = await store.sessionAccess();
    final server = await _authServer();
    try {
      if (refresh != null) await server.revoke(clientId!, refresh);
      // The one above takes this along, if the server accepts it.
      if (!isFresh) {
        await server.revoke(clientId!, accessToken!, isRefresh: false);
      }
    } on OAuthRefusal {
      throw const AccountException(AccountFailure.refused);
    }
  }

  /// The server's page for [action], from its own description of itself. Null
  /// if it has none.
  Future<Uri?> findAccountPage([String? action, String? deviceId]) async =>
      (await OAuthServer.describedBy(
        _network,
        homeserver!,
      ))?.accountPage(action, deviceId);

  Future<Uri> accountPage([String? action, String? deviceId]) async =>
      await findAccountPage(action, deviceId) ??
      (throw const AccountException.refused(RefusalReason.notSupported));

  Future<void>? _listing;

  /// Gives the server the keys of this device again if it has dropped them.
  /// With a session it also deletes the device, and without its keys nobody
  /// could write to it. True if it did.
  Future<bool> listAgain() async {
    if (trust.own(OwnNote.unlisted) == null || _listing != null) return false;
    final done = Completer<void>();
    _listing = done.future;
    try {
      final id = deviceID!;
      final answer = await queryKeys({
        userID!: [id],
      });
      final isListed =
          answer.deviceKeys?[userID]?[id]?.keys['ed25519:$id'] ==
          fingerprintKey;
      if (!isListed) {
        final isSent = await encryption!.olmManager.uploadKeys(
          uploadDeviceKeys: true,
          // The sync tells how many of the others are missing.
          oldKeyCount: null,
          unusedFallbackKey: true,
        );
        if (!isSent) return false;
      }
      await trust.noteOwn(OwnNote.unlisted, null);
      return !isListed;
    } finally {
      _listing = null;
      done.complete();
    }
  }

  /// The SDK takes a [MatrixException] as the final answer to a message, also
  /// if it came while the keys were shared, and tries again after anything
  /// else. A session to be renewed and a fault of the server are not final.
  ///
  /// What stands before the server answers in its own words, which the SDK does
  /// not understand.
  @override
  Never unexpectedResponse(BaseResponse response, Uint8List body) {
    try {
      super.unexpectedResponse(response, body);
    } on MatrixException catch (e) {
      if (response.statusCode < 500 && e.error != MatrixError.M_UNKNOWN_TOKEN) {
        // Left out by the SDK, and M_UNKNOWN alone says nothing.
        if (response.statusCode == 404) {
          e.response ??= Response.bytes(body, response.statusCode);
        }
        rethrow;
      }
      throw const AccountException(AccountFailure.unreachable);
    } catch (_) {
      if (response.statusCode == 429) {
        throw MatrixException.fromJson({'errcode': 'M_LIMIT_EXCEEDED'});
      }
      if (response.statusCode < 500) rethrow;
      throw const AccountException(AccountFailure.unreachable);
    }
  }

  /// Ends all work, but deletes nothing and leaves the database open.
  Future<void> stop() async {
    _stopped = true;
    // New tokens are kept if they come soon. If not, the old ones are good.
    await _refreshing
        ?.timeout(const Duration(seconds: 1))
        .then((_) {}, onError: (_) {});
    files.stop();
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

  /// Without one the SDK would describe a filter for all chats to the server.
  @override
  String? get syncFilterId => limits == null ? super.syncFilterId : '';

  /// What the server calls the filters of a workplace device. They name every
  /// chosen chat, which would be too long for an address.
  final _filters = <String, String>{};

  Future<String> _limitedFilter(Filter filter) async {
    final text = jsonEncode(filter.toJson());
    if (_filters[text] case final known?) return known;
    final path =
        '_matrix/client/v3/user/${Uri.encodeComponent(userID!)}/filter';
    final request = Request('POST', baseUri!.resolve(path))
      ..headers['authorization'] = 'Bearer ${bearerToken!}'
      ..headers['content-type'] = 'application/json'
      ..bodyBytes = utf8.encode(text);
    final response = await httpClient.send(request);
    final body = await response.stream.toBytes();
    // As in [sync].
    if (response.statusCode != 200) super.unexpectedResponse(response, body);
    final answer = jsonDecode(utf8.decode(body));
    return _filters[text] = (answer as Map)['filter_id'] as String;
  }

  /// Decodes the answer in a helper isolate and starts with [slimFilter].
  /// A workplace device asks only for its chats, and what comes all the same
  /// ends here. Otherwise like the generated method; compare them on every SDK update.
  @override
  Future<SyncUpdate> sync({
    String? filter,
    String? since,
    bool? fullState,
    PresenceType? setPresence,
    int? timeout,
    bool? useStateAfter,
  }) async {
    _isReading = false;
    final arrival = !_hasSynced
        ? Arrival.first
        : _inStep
        ? Arrival.live
        : Arrival.late;
    if (!_inStep) timeout = 0;
    _inStep = false;
    if (limits == null && since == null) {
      filter = jsonEncode(slimFilter.toJson());
    }
    final (List<int> body, Set<String>? chosen) = await _askSync(
      (filter) => {
        'filter': ?filter,
        'since': ?since,
        'full_state': ?fullState?.toString(),
        'set_presence': ?setPresence?.name,
        'timeout': ?timeout?.toString(),
        'use_state_after': ?useStateAfter?.toString(),
      },
      filter: filter,
      isFirst: since == null,
    );
    final whole = await _decode(body, userID!);
    final update = limits?.cut(whole, isAnswer: true) ?? whole;
    await _prepare(update);
    _arrivals[update] = arrival;
    _inStep = _hasSynced = true;
    _askedFor = chosen ?? const {};
    _isReading = true;
    return update;
  }

  /// Whether the answer to a sync is being read. The status of the SDK alone
  /// does not tell: it stays at that also after a message was stored here, until
  /// the next answer.
  bool get isReadingSync =>
      _isReading &&
      const {
        SyncStatus.processing,
        SyncStatus.cleaningUp,
      }.contains(onSyncStatus.value?.status);
  bool _isReading = false;

  /// The chats that the last answer to a sync is about, on a workplace device.
  Set<String> get askedFor => _askedFor;
  Set<String> _askedFor = const {};
  Completer<void>? _choice;

  /// Lets a sync that waits for news ask again, for the chats that are chosen
  /// now. Otherwise the server would answer for the others for half a minute.
  void onChoice() {
    final waiting = _choice;
    _choice = null;
    waiting?.complete();
  }

  Future<(List<int>, Set<String>?)> _askSync(
    Map<String, String> Function(String? filter) query, {
    required String? filter,
    required bool isFirst,
  }) async {
    for (var isFirstTry = true; ; isFirstTry = false) {
      final limits = this.limits;
      final chosen = limits?.chosen;
      final choice = limits == null ? null : _choice = Completer<void>();
      if (limits != null) {
        filter = await _limitedFilter(limits.filter(isFirst: isFirst));
      }
      final address = baseUri!.resolveUri(
        Uri(
          path: '_matrix/client/v3/sync',
          queryParameters: {
            ...query(filter),
            // The SDK does not wait much longer than it wanted at first.
            if (!isFirstTry) 'timeout': '0',
          },
        ),
      );
      final request = choice == null
          ? Request('GET', address)
          : AbortableRequest('GET', address, abortTrigger: choice.future);
      request.headers['authorization'] = 'Bearer ${bearerToken!}';
      try {
        final response = await httpClient.send(request);
        final body = await response.stream.toBytes();
        // Not ours: the loop has to see that the session ended.
        if (response.statusCode != 200) {
          _filters.clear(); // the server may have forgotten them
          super.unexpectedResponse(response, body);
        }
        if (response.headers['date'] case final date?) {
          await _hear(date);
        }
        return (body, chosen);
      } on RequestAbortedException {
        if (!choice!.isCompleted) rethrow;
      }
    }
  }

  Future<void> _hear(String date) async {
    try {
      await limits?.clock?.hear(HttpDate.parse(date));
    } on HttpException {
      // No date after all.
    }
  }

  /// Makes the server answer: it gives the same answer to the same question for
  /// a while.
  var _asides = 0;

  /// The answer of the server to a sync of its own, which changes nothing in
  /// that of the session. What comes in it for this device comes again there.
  Future<List<int>> _askAside(Filter filter) => _fetch(
    Request(
      'GET',
      baseUri!.resolveUri(
        Uri(
          path: '_matrix/client/v3/sync',
          queryParameters: {
            'filter': jsonEncode(filter.toJson()),
            'timeout': '${_asides++}',
          },
        ),
      ),
    )..headers['authorization'] = 'Bearer ${bearerToken!}',
    most: 50 * 1000 * 1000,
    within: const Duration(minutes: 2),
  );

  /// The chats of the account by their names. They are read in a helper isolate
  /// and nothing else of the answer gets out of it.
  Future<List<ChatName>> chatNames() async {
    final body = await _askAside(
      Filter(
        presence: EventFilter(notTypes: ['*']),
        accountData: EventFilter(types: ['m.direct']),
        room: RoomFilter(
          accountData: StateFilter(notTypes: ['*']),
          ephemeral: StateFilter(notTypes: ['*']),
          state: StateFilter(
            types: [
              EventTypes.RoomCreate,
              EventTypes.RoomName,
              EventTypes.RoomCanonicalAlias,
              EventTypes.RoomMember,
            ],
            lazyLoadMembers: true,
          ),
          timeline: StateFilter(limit: 0),
        ),
      ),
    );
    return readChatNames(body, userID!);
  }

  /// Fetches what the server has of a chat that was chosen a moment ago, which
  /// the normal sync does not tell. Null if the user is not in it, false if
  /// something else came in between every time.
  Future<bool?> fetchChosen(String chatId) async {
    for (var tries = 0; tries < 5; tries++) {
      final before = _news[chatId];
      final body = await _askAside(
        Filter(
          presence: EventFilter(notTypes: ['*']),
          accountData: EventFilter(notTypes: ['*']),
          room: RoomFilter(
            rooms: [RoomId(chatId)],
            timeline: StateFilter(limit: Room.defaultHistoryCount),
          ),
        ),
      );
      final whole = await _decode(body, userID!);
      final room = whole.rooms?.join?[chatId];
      if (room == null) return null;
      final update = limits!.cut(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(join: {chatId: room}),
        ),
        isAnswer: true,
      );
      final cut = update.rooms!.join![chatId];
      if (cut == null) return false; // taken out meanwhile
      // Something newer of it can be here already, without what was before.
      cut.timeline = TimelineUpdate(
        events: cut.timeline?.events,
        limited: true,
        prevBatch: cut.timeline?.prevBatch,
      );
      _checkRooms(update);
      var isStored = false;
      await store.transaction(() async {
        if (_stopped || !limits!.allows(chatId) || _news[chatId] != before) {
          return;
        }
        isStored = true;
        await handleSync(update);
      });
      if (isStored) return true;
      if (_stopped) return false;
    }
    return false;
  }

  /// Takes a chat out of the memory of the SDK, and deletes most of it, while
  /// it is still chosen. Nothing of it is sent any more.
  Future<void> forgetChosen(String chatId) async {
    for (final id
        in (await store.unsentIds())[RoomId(chatId)] ?? const <EventId>[]) {
      _cancelled.add(id);
    }
    _cancellations.add(null);
    final room = getRoomById(RoomId(chatId));
    if (room == null) return;
    await encryption?.keyManager.clearOrUseOutboundGroupSession(
      room.id,
      wipe: true,
    );
    await applyLeave(room);
  }

  /// Takes chats that are not chosen out of the memory. News that were on their
  /// way when the choice changed can bring one back there, but not to the disk.
  void dropOthers() {
    if (limits != null) rooms.removeWhere(_refusesChat);
  }

  /// Cuts the lists of the account down to the chats that are chosen now.
  Future<void> cutLists() => store.transaction(
    () => handleSync(
      SyncUpdate(
        nextBatch: '',
        accountData: [
          for (final type in WorkplaceLimits.listsOfChats) ?accountData[type],
        ],
      ),
    ),
  );

  /// Reads them whole from the server and keeps the part for the chats that are
  /// chosen now. The server tells them only when they change.
  Future<void> readLists() async {
    for (final type in WorkplaceLimits.listsOfChats) {
      await changeAccountData(type, (_) => null);
    }
  }

  // Static, so that the closure for the helper isolate captures only bytes.
  static Future<SyncUpdate> _decode(List<int> body, String ownId) =>
      Isolate.run(() {
        final json = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
        if (json['rooms'] case final Map<String, Object?> rooms) {
          for (final part in [rooms['join'], rooms['leave']]) {
            if (part is Map) part.values.forEach(_checkDeletions);
          }
        }
        final update = SyncUpdate.fromJson(json);
        for (final room in update.rooms?.join?.values ?? <JoinedRoomUpdate>[]) {
          _clean(room.state, ownId);
          _clean(room.timeline?.events, ownId);
        }
        for (final room in update.rooms?.leave?.values ?? <LeftRoomUpdate>[]) {
          _clean(room.state, ownId);
          _clean(room.timeline?.events, ownId);
        }
        for (final room
            in update.rooms?.invite?.values ?? <InvitedRoomUpdate>[]) {
          // Not a state, whatever the server of the inviter says. A debug build
          // of the SDK stops there and would never get past this answer.
          room.inviteState?.removeWhere((event) => event.stateKey == null);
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
    // Not through the generated method, which reads the deletions itself.
    final json = await ask(
      'v3/rooms/${Uri.encodeComponent(roomId)}/messages',
      query: {
        'from': ?from,
        'to': ?to,
        'dir': dir.name,
        'limit': ?limit?.toString(),
        'filter': ?filter,
      },
    );
    _checkDeletions(json);
    final page = GetRoomEventsResponse.fromJson(json);
    _clean(page.chunk, userID!);
    _clean(page.state, userID!);
    _dropUnchecked(page.chunk, getRoomById(roomId)?.roomVersion);
    return limits?.cutPage(page) ?? page;
  }

  /// Forgets what a deletion names only in its content, unless the servers of
  /// this kind of room have looked there.
  static void _dropUnchecked(Iterable<MatrixEvent>? events, String? version) {
    // Without a version it is the first one.
    final number = int.tryParse(version ?? '1');
    if (number == null || number > 10) return;
    for (final event in events ?? const <MatrixEvent>[]) {
      if (event.type == EventTypes.Redaction &&
          event.content.containsKey('redacts')) {
        event.redacts = null;
        event.content.remove('redacts');
      }
    }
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
    _clean(members, userID!);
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

  @override
  Future<MatrixEvent> getOneRoomEvent(RoomId roomId, EventId eventId) async {
    final event = await super.getOneRoomEvent(roomId, eventId);
    _clean([event], userID!);
    return event;
  }

  /// The message [id] from the database or the server, with the stored [edits]
  /// of it. Null if the server does not have or show it. Nothing is stored: it
  /// has no place in the timeline.
  Future<FetchedMessage?> fetchMessage(
    Room room,
    EventId id,
    List<Event> edits,
  ) async {
    final stored = await store.getEventById(id, room);
    if (stored != null) {
      return (event: await _readable(stored), edits: edits);
    }
    final MatrixEvent event;
    MatrixEvent? edit;
    try {
      event = await super.getOneRoomEvent(room.id, id);
      if (event.unsigned case {
        'm.relations': {'m.replace': final Map<String, Object?> newest},
      }) {
        edit = MatrixEvent.fromJson(newest);
      }
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_LIMIT_EXCEEDED) rethrow;
      return null;
    } on TypeError {
      return null; // not an event
    }
    if (event.eventId != id || (limits?.isOver(event) ?? false)) return null;
    _clean([event, ?edit], userID!);
    return (
      event: await _readable(Event.fromMatrixEvent(event, room)),
      edits: [
        ...edits,
        if (edit != null) await _readable(Event.fromMatrixEvent(edit, room)),
      ],
    );
  }

  /// With its key, which tells who wrote it.
  Future<Event> _readable(Event event) async {
    final id = (event.originalSource ?? event).content['session_id'];
    if (id is String) {
      await encryption?.keyManager.loadInboundGroupSession(event.room.id, id);
    }
    return await encryption?.decryptRoomEvent(event) ?? event;
  }

  /// [event] opened with a key that is here. Unlike the SDK's own function it
  /// asks neither the backup nor other devices for a missing one, so it can be
  /// used for any number of messages.
  Future<Event> readHere(Event event) async {
    final id = (event.originalSource ?? event).content['session_id'];
    if (id is String) {
      await encryption?.keyManager.loadInboundGroupSession(event.room.id, id);
    }
    return encryption?.decryptRoomEventSync(event) ?? event;
  }

  /// The SDK keeps only a few members in memory. The others come from the
  /// database.
  Future<void> loadMembers(Room room, Set<String> ids) async {
    for (final id in ids) {
      if (room.getState(EventTypes.RoomMember, id) != null) continue;
      if (await store.getUser(UserId(id), room) case final user?) {
        // ignore: invalid_use_of_internal_member, as the SDK's own paging
        room.setState(user);
      }
    }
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

  /// Told about a chat that was created or joined from here, before the next
  /// answer of the server: a workplace device would drop it otherwise.
  Future<void> Function(RoomId id)? onEntered;

  Future<RoomId> _entered(Future<RoomId> entry) async {
    final id = await entry;
    await onEntered?.call(id);
    return id;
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
  }) async {
    return _entered(
      super.createRoom(
        creationContent: creationContent,
        initialState: [
          ...?initialState?.where(
            (state) => state.type != EventTypes.Encryption,
          ),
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
      ),
    );
  }

  /// The only way to a chat without encryption. The user has decided it.
  Future<RoomId> createUnencryptedRoom({
    required String name,
    required CreateRoomPreset preset,
    required List<StateEvent> initialState,
    String? topic,
    String? roomAliasName,
  }) async {
    return _entered(
      super.createRoom(
        name: name,
        preset: preset,
        initialState: initialState,
        topic: topic,
        roomAliasName: roomAliasName,
      ),
    );
  }

  @override
  Future<RoomId> joinRoom(
    String roomIdOrAlias, {
    List<String>? via,
    String? reason,
    ThirdPartySigned? thirdPartySigned,
  }) async {
    return _entered(
      super.joinRoom(
        roomIdOrAlias,
        via: via,
        reason: reason,
        thirdPartySigned: thirdPartySigned,
      ),
    );
  }

  /// Not from a workplace device: the answer is an invitation, which it never
  /// takes.
  @override
  Future<RoomId> knockRoom(
    String roomIdOrAlias, {
    List<String>? via,
    String? reason,
  }) async {
    if (limits != null) throw const AccountException(AccountFailure.wrongState);
    return super.knockRoom(roomIdOrAlias, via: via, reason: reason);
  }

  /// The answer of the server as it is. The SDK's own functions for profiles,
  /// people and previews fail as a whole when one field is odd, and anybody
  /// can write such a field into their profile.
  Future<Map<String, Object?>> ask(
    String path, {
    Map<String, Object?>? query,
    Map<String, Object?>? body,
  }) async {
    final request =
        Request(
            body == null ? 'GET' : 'POST',
            baseUri!.resolveUri(
              Uri(path: '_matrix/client/$path', queryParameters: query),
            ),
          )
          ..headers['authorization'] = 'Bearer ${bearerToken!}'
          ..headers['content-type'] = 'application/json';
    if (body != null) request.bodyBytes = utf8.encode(jsonEncode(body));
    final answer = jsonDecode(utf8.decode(await _fetch(request)));
    if (answer is Map<String, Object?>) return answer;
    throw const AccountException(AccountFailure.unexpected);
  }

  Future<Uint8List> _fetch(
    Request request, {
    int most = _maxAnswer,
    Duration within = _requestTimeout,
  }) => () async {
    final response = await httpClient.send(request);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.stream) {
      bytes.add(chunk);
      if (bytes.length > most) {
        throw const AccountException(AccountFailure.unexpected);
      }
    }
    final body = bytes.takeBytes();
    if (response.statusCode != 200) unexpectedResponse(response, body);
    return body;
  }().timeout(within);

  /// A small version of the picture [address], through the own server.
  Future<Uint8List> thumbnail(Uri address, int size) async {
    final uri = await address.getThumbnailUri(
      this,
      width: size,
      height: size,
      animated: null,
    );
    return _fetch(
      Request('GET', uri)..headers['authorization'] = 'Bearer ${bearerToken!}',
    );
  }

  /// Waits until the sync shows what the server has accepted. Not for ever:
  /// it is done either way, and shows later.
  Future<void> sees(bool Function() isThere) async {
    if (isThere()) return;
    await onSync.stream
        .firstWhere((_) => isThere())
        .timeout(const Duration(seconds: 10))
        .then<void>((_) {}, onError: (_) {});
  }

  Future<void> setState(
    Room room,
    String type,
    Map<String, Object?> content,
  ) async {
    final id = await setRoomStateWithKey(
      room.id,
      type,
      '',
      content,
    ).timeout(_requestTimeout);
    await sees(
      () => switch (room.getState(type)) {
        final MatrixEvent event => event.eventId == id,
        _ => false,
      },
    );
  }

  /// Changes a state that others change as well. It is read just before, so
  /// that nothing of theirs is lost. [change] gets null if there is none.
  Future<void> changeState(
    Room room,
    String type,
    Map<String, Object?> Function(Map<String, Object?>? now) change,
  ) async {
    Map<String, Object?>? now;
    try {
      now = await getRoomStateWithKey(
        room.id,
        type,
        '',
      ).timeout(_requestTimeout);
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
    }
    await setState(room, type, change(now));
  }

  /// The SDK writes such a list as it is here. On a workplace device that is
  /// only a part, and the rest would be gone for all devices.
  @override
  Future<void> setAccountData(
    UserId userId,
    String type,
    Map<String, Object?> body,
  ) async {
    if (limits != null && WorkplaceLimits.accountData.contains(type)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await super.setAccountData(userId, type, body);
  }

  Future<void> _accountDataTurn = Future.value();

  /// Changes a list that other devices change as well, read just before. One
  /// after the other. [change] gives null if there is nothing to do.
  Future<void> changeAccountData(
    String type,
    Map<String, Object?>? Function(Map<String, Object?> now) change,
  ) {
    final done = _accountDataTurn.then((_) async {
      var now = const <String, Object?>{};
      try {
        now = await getAccountData(userID!, type).timeout(_requestTimeout);
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_NOT_FOUND) rethrow;
      }
      final next = change(now);
      if (next != null) {
        await super
            .setAccountData(userID!, type, next)
            .timeout(_requestTimeout);
      }
      if (_stopped) return;
      // What comes next must not wait for the sync.
      await store.transaction(
        () => handleSync(
          SyncUpdate(
            nextBatch: '',
            accountData: [BasicEvent(type: type, content: next ?? now)],
          ),
        ),
      );
    });
    _accountDataTurn = done.onError((_, _) {});
    return done;
  }

  /// Whether nobody but the user and [userId] is in [room], as far as it is
  /// known here. A mark says little: the inviter sets it for both, and others
  /// can join later.
  bool isOnlyWith(Room room, String userId) {
    final RoomSummary(:mJoinedMemberCount, :mInvitedMemberCount, :mHeroes) =
        room.summary;
    final count = (mJoinedMemberCount ?? 0) + (mInvitedMemberCount ?? 0);
    return count <= 2 &&
        [
          for (final user in room.getParticipants([
            Membership.join,
            Membership.invite,
          ]))
            user.id,
          // With fewer it names people who have left.
          if (count == 2) ...?mHeroes,
        ].every((id) => id == userId || id == userID);
  }

  /// Notes that [chatId] is the chat with [userId] alone, or with null that it
  /// is no such chat any more.
  Future<void> markDirect(String chatId, String? userId) =>
      changeAccountData('m.direct', (now) {
        final next = <String, Object?>{};
        now.forEach((user, chats) {
          final others = chats is List
              ? [
                  for (final chat in chats)
                    if (chat != chatId) chat,
                ]
              : const <Object?>[];
          if (others.isNotEmpty) next[user] = others;
        });
        final isListed = now.values.any((v) => v is List && v.contains(chatId));
        if (userId == null) return isListed ? next : null;
        return {
          ...next,
          userId: [...?next[userId] as List?, chatId],
        };
      });

  BasicEvent? _ignoredFrom;
  Set<String> _ignored = const {};

  /// People of whom nothing is shown. The server leaves out what they write,
  /// but not what is here already.
  Set<String> get ignored {
    final data = accountData[_ignoredList];
    if (!identical(data, _ignoredFrom)) {
      _ignoredFrom = data;
      final users = data?.content['ignored_users'];
      _ignored = Set.unmodifiable({
        if (users is Map)
          for (final id in users.keys)
            if (id != userID && isUserId(id)) id as String,
      });
    }
    return _ignored;
  }

  /// Not through the SDK's own functions: they delete everything that is
  /// stored, also messages that wait to be sent.
  Future<void> setIgnored(String userId, {required bool isIgnored}) =>
      changeAccountData(_ignoredList, (now) {
        final list = now['ignored_users'];
        final users = <String, Object?>{
          if (list is Map<String, Object?>) ...list,
        };
        if (users.containsKey(userId) == isIgnored) return null;
        isIgnored ? users[userId] = <String, Object?>{} : users.remove(userId);
        return {...now, 'ignored_users': users};
      });

  /// Reads the newest messages of [room] again, as after a gap in the sync.
  Future<void> reloadNewest(Room room) async {
    for (var tries = 0; tries < 5; tries++) {
      final before = _news[room.id];
      final page = await getRoomEvents(
        room.id,
        Direction.b,
        limit: Room.defaultHistoryCount,
        filter: jsonEncode(StateFilter(lazyLoadMembers: true).toJson()),
      );
      var isStored = false;
      await store.transaction(() async {
        // A sync has brought more in between, which would be dropped.
        if (_stopped || _news[room.id] != before) return;
        isStored = true;
        await handleSync(
          SyncUpdate(
            nextBatch: '',
            rooms: RoomsUpdate(
              join: {
                room.id: JoinedRoomUpdate(
                  state: page.state,
                  timeline: TimelineUpdate(
                    events: [...page.chunk.reversed],
                    limited: true,
                    prevBatch: page.end,
                  ),
                ),
              },
            ),
          ),
        );
      });
      if (isStored || _stopped) return;
    }
  }

  /// Counts the updates of each chat that brought events.
  final _news = <String, int>{};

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
    if (sessionId is! String) return Protection.unconfirmed;
    return protectionBy(room.id, sessionId, senderId);
  }

  /// How sure it is that [senderId] wrote what the key [sessionId] opens. The
  /// key has to be loaded.
  Protection protectionBy(RoomId roomId, String sessionId, String senderId) {
    if (_stopped) return Protection.unconfirmed;
    if (trust.isConfirmedSender(roomId, sessionId, senderId)) {
      return Protection.confirmed;
    }
    final session = encryption?.keyManager.getInboundGroupSession(
      roomId,
      sessionId,
    );
    if (session == null || session.roomId != roomId) {
      return Protection.unconfirmed;
    }
    // Straight from a device, a key has another format (version 2) than from a
    // backup, whose words about the sender nobody can check.
    // A workplace device takes no others, and has shortened some itself.
    final key = session.content['session_key'];
    if (limits == null && (key is! String || !key.startsWith('Ag'))) {
      return Protection.restored;
    }
    final devices = userDeviceKeys[senderId]?.deviceKeys.values;
    final isOwnDevice =
        senderId == userID && session.senderKey == encryption?.identityKey;
    if (!isOwnDevice &&
        !(devices ?? const []).any(
          (d) => d.curve25519Key == session.senderKey && isConfirmed(d),
        )) {
      return Protection.unconfirmed;
    }
    unawaited(trust.confirmSender(roomId, sessionId, senderId));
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
  /// of the user that are full devices as well. A workplace device gives none
  /// and asks for none, whatever the SDK begins after a comparison.
  @override
  Future<void> sendToDeviceEncrypted(
    List<DeviceKeys> deviceKeys,
    String eventType,
    Map<String, dynamic> message, {
    String? messageId,
    bool onlyVerified = false,
  }) async {
    if (limits case final limits?
        when WorkplaceLimits.unsent.contains(eventType) ||
            eventType == EventTypes.RoomKey &&
                !limits.allows(message['room_id'])) {
      encryption?.ssss.pendingShareRequests.remove(message['request_id']);
      return;
    }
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

  /// The SDK asks other devices for a missing message key with this, and takes
  /// the question back.
  @override
  Future<void> sendToDevice(
    String eventType,
    String txnId,
    Map<String, Map<String, Map<String, dynamic>>> messages,
  ) async {
    if (limits != null && WorkplaceLimits.unsent.contains(eventType)) return;
    await super.sendToDevice(eventType, txnId, messages);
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
        _refusesChat(room) ||
        // The SDK sends plain text when it could not load its encryption, and
        // when the server says that the user left and joined a plain chat.
        eventType != EventTypes.Encrypted &&
            isEncrypted(room) &&
            !(eventType == EventTypes.Reaction && isBareReaction(body)) ||
        hasChangedIdentity(room)) {
      throw _refused;
    }
    // An encrypted one has its files by now.
    final whole =
        eventType == EventTypes.Message || eventType == EventTypes.Sticker
        ? await files.complete(room, body, isEncrypted: false)
        : body;
    // It could have been encrypted meanwhile.
    if (!identical(whole, body) && isEncrypted(room)) throw _refused;
    final related = await _withSentIds(
      room,
      eventType == EventTypes.Message ? withPreviewChoice(whole) : whole,
    );
    if (related['m.relates_to'] case {
      'rel_type': RelationshipTypes.reaction,
      'event_id': final String message,
      'key': final String symbol,
    }) {
      await beforeReaction?.call(room, message, symbol);
      if (_cancelled.contains(txnId)) throw _refused;
    }
    if (_stopped) return Completer<EventId>().future;
    try {
      final id = await super
          .sendMessage(roomId, eventType, txnId, related)
          .timeout(_requestTimeout);
      _sentIds[txnId] = id;
      if (related['m.relates_to'] case {
        'rel_type': RelationshipTypes.thread,
        'event_id': final String root,
      }) {
        // Its row can name the first message by the ID that it had before.
        await store.threads.add(rowKey(roomId, id), root).onError((_, _) {});
      }
      if (eventType != EventTypes.Reaction) {
        await files.markSent(roomId, txnId, id).onError((_, _) {});
      }
      if (_cancelled.contains(txnId) &&
          (related['m.relates_to'] as Map?)?['rel_type'] != null) {
        onArrivedAnyway?.call(roomId, id);
      }
      return id;
    } catch (e) {
      if (e is MatrixException && e.errcode == 'M_DUPLICATE_ANNOTATION') {
        // The reaction is there already, from another device.
        await cancel(room, EventId(txnId));
      }
      if (e is EventTooLarge || e is MatrixException) rethrow;
      await Future.any([
        onSyncStatus.stream.firstWhere((s) => s.status == SyncStatus.finished),
        _cancellations.stream.first,
      ]);
      throw const AccountException(AccountFailure.unreachable);
    }
  }

  /// Before the files of a message are sent, as [sendMessage] does it after.
  void requireSendable(Room room) {
    if (_refusesChat(room) || hasChangedIdentity(room)) throw _refused;
  }

  /// It can still be in memory when it is not chosen any more.
  bool _refusesChat(Room room) => !(limits?.allows(room.id) ?? true);

  /// [content] of a new message as the server may have it before its time:
  /// encrypted where the chat is, with its files sent. It uses up a number of
  /// the message key, so the result is kept and handed over as it is. So in a
  /// thread it names the message that is the last one there now, not at its
  /// time.
  ///
  /// Not for edits and reactions.
  Future<SealedMessage> sealForLater(
    Room room,
    Map<String, Object?> content,
  ) async {
    // What it says about another message is completed in place.
    final whole = await _withSentIds(room, content.copy());
    final isEncrypted = this.isEncrypted(room);
    if (hasChangedIdentity(room)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
    final message = (
      type: isEncrypted ? EventTypes.Encrypted : EventTypes.Message,
      content: isEncrypted
          ? await encryption!.encryptGroupMessagePayload(room.id, whole)
          : withPreviewChoice(
              await files.complete(room, whole, isEncrypted: false),
            ),
    );
    requireSealed(room, message);
    return message;
  }

  static const _sealed = {
    'algorithm',
    'ciphertext',
    'device_id',
    'sender_key',
    'session_id',
    'm.relates_to',
  };

  /// Whether [message] may go to the server now. The SDK gives a text back as
  /// it is when it takes the chat for one without encryption.
  void requireSealed(Room room, SealedMessage message) {
    if (_stopped) throw const AccountException(AccountFailure.wrongState);
    final (:type, :content) = message;
    final isSealed =
        type == EventTypes.Encrypted &&
        content['algorithm'] == AlgorithmTypes.megolmV1AesSha2 &&
        content['ciphertext'] is String &&
        content.keys.every(_sealed.contains);
    final isPlain = type == EventTypes.Message && !isEncrypted(room);
    final relation = content.tryGetMap<String, Object?>('m.relates_to');
    if (!isSealed && !isPlain ||
        !const {
          null,
          RelationshipTypes.thread,
        }.contains(relation?['rel_type'])) {
      throw const AccountException(AccountFailure.refused);
    }
    // As the SDK refuses it for a message that goes out at once. Synapse takes
    // it for later and drops it at its time without a word.
    if (utf8.encode(jsonEncode(content)).length > maxPDUSize) {
      throw const AccountException.refused(RefusalReason.tooLong);
    }
    if (hasChangedIdentity(room)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
  }

  static MatrixException get _refused =>
      MatrixException.fromJson({'errcode': 'M_FORBIDDEN'});

  /// An answer, an edit or a reaction can be written before the message it is
  /// about has reached the server. Here it has, as they go out in order.
  ///
  /// A message in a thread that answers nothing names the last one there, for
  /// apps without threads. Which one that is shows only now: others may have
  /// written since, and own ones that waited have their ID.
  Future<Map<String, Object?>> _withSentIds(
    Room room,
    Map<String, Object?> body,
  ) async {
    final relation = body.tryGetMap<String, Object?>('m.relates_to');
    if (relation == null) return body;
    final target = relation['event_id'];
    if (target is String && !isEventId(target)) {
      relation['event_id'] = await sentIdOf(room, target) ?? (throw _refused);
    }
    final answered = relation['is_falling_back'] == true
        ? null
        : relation.tryGetMap<String, Object?>('m.in_reply_to')?['event_id'];
    if (answered is String && !isEventId(answered)) {
      final id = await sentIdOf(room, answered);
      if (id != null) {
        relation['m.in_reply_to'] = {'event_id': id};
      } else if (await store.getEventById(EventId(answered), room) == null) {
        relation.remove('m.in_reply_to'); // taken back
      } else {
        throw _refused;
      }
    }
    if (relation
        case {
          'rel_type': RelationshipTypes.thread,
          'event_id': final String root,
        }
        when relation['is_falling_back'] == true ||
            !relation.containsKey('m.in_reply_to')) {
      relation['is_falling_back'] = true;
      relation['m.in_reply_to'] = {
        'event_id': await store.newestInThread(room, root) ?? root,
      };
    }
    return {
      for (final MapEntry(:key, :value) in body.entries)
        if (key != 'm.relates_to') key: value,
      if (relation.isNotEmpty) 'm.relates_to': relation,
    };
  }

  /// The same without a look into the database.
  String nowCalled(String id) => _sentIds[id] ?? id;

  /// What the server calls the event that was sent as [transaction].
  Future<EventId?> sentIdOf(Room room, String transaction) async =>
      _sentIds[transaction] ?? await store.sentIdOf(room, transaction);

  /// Stores the event and starts sending it.
  Future<void> post(
    Room room,
    Map<String, Object?> content, {
    String type = EventTypes.Message,
    String? id,
  }) => _enqueue(
    room,
    EventId(id ?? generateUniqueTransactionId()),
    content,
    type,
  );

  /// Also with other words, if the server refused the first ones.
  Future<void> postAgain(Event event, {Map<String, Object?>? content}) =>
      _enqueue(event.room, event.eventId, content ?? event.content, event.type);

  /// Completes when the message is stored and has its place in the SDK's queue,
  /// which sends one after the other.
  Future<void> _enqueue(
    Room room,
    EventId id,
    Map<String, Object?> content,
    String type,
  ) async {
    final stored = onTimelineEvent.stream.firstWhere((e) => e.eventId == id);
    final sent = room.sendEvent({...content}, type: type, txid: id);
    // The second one fails if the message could not be stored.
    await Future.any([stored, sent]);
    sent.ignore();
    stored.ignore();
    await store.transaction(() async {}); // the one that stores it has ended
  }

  bool isCancelled(Event event) => isCancelledId(event.eventId);

  bool isCancelledId(String id) => _cancelled.contains(id);

  /// Completes when the message [id] is taken back.
  Future<void> cancelled(String id) async {
    while (!isCancelledId(id)) {
      await _cancellations.stream.first;
    }
  }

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
    await files.forget(room.id, id);
    onCancelSendEvent.add(id);
  }

  /// The SDK stores its own messages through here at every step, a refused one
  /// again as failed. One that was taken back stays away. If the server was
  /// faster it has a new ID by now and is stored.
  @override
  Future<void> handleSync(SyncUpdate sync, {Direction? direction}) async {
    sync = limits?.cut(sync) ?? sync;
    for (final MapEntry(key: id, value: update)
        in (sync.rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final events = update.timeline?.events;
      if (events == null) continue;
      events.removeWhere((e) => _cancelled.contains(e.eventId));
      for (final event in events.toList()) {
        if (await _hasComeBack(id, event)) events.remove(event);
      }
    }
    _countNews(sync);
    await super.handleSync(sync, direction: direction);
    await _forgetLeft(sync);
  }

  /// Whether [event] only says that a message was sent which a sync has brought
  /// already. Open timelines would take it for the newer one. It is as it was
  /// written here: without the addresses of its files, and an edit of it would
  /// have none either.
  Future<bool> _hasComeBack(String chatId, MatrixEvent event) async {
    final unsigned = event.unsigned;
    if (unsigned?[messageSendingStatusKey] != EventStatus.sent.intValue) {
      return false;
    }
    final room = getRoomById(RoomId(chatId));
    if (room == null) return false;
    final known = await store.getEventById(event.eventId, room);
    return known != null &&
        known.status.isSynced &&
        known.transactionId == unsigned?['transaction_id'];
  }

  /// The SDK deletes only the messages.
  Future<void> _forgetLeft(SyncUpdate sync) async {
    for (final id in sync.rooms?.leave?.keys ?? const <String>[]) {
      await files.forgetChat(id);
    }
  }

  void _countNews(SyncUpdate sync) => sync.rooms?.join?.forEach((id, update) {
    if (update.timeline?.events?.isNotEmpty ?? false) {
      _news[id] = (_news[id] ?? 0) + 1;
    }
  });

  /// Before the SDK handles a sync, which does not go through [handleSync].
  ///
  /// The SDK would keep what the inviter said about a chat wherever the chat
  /// itself says nothing, such as a topic or an encryption. The server sends
  /// the whole state after joining.
  Future<void> _prepare(SyncUpdate sync) async {
    await roomsLoading;
    _countNews(sync);
    _checkRooms(sync);
    if (!_stopped) {
      await beforeSync(this, sync);
      await _forgetLeft(sync);
    }
    for (final id in sync.rooms?.join?.keys ?? const <String>[]) {
      final room = getRoomById(RoomId(id));
      if (_stopped || room?.membership != Membership.invite) continue;
      await store.transaction(() => store.forgetRoom(RoomId(id)));
      rooms.remove(room);
    }
  }

  void _checkRooms(SyncUpdate sync) => sync.rooms?.join?.forEach((id, update) {
    final events = update.timeline?.events;
    final created = [...?update.state, ...?events]
        .where((e) => e.type == EventTypes.RoomCreate && e.stateKey == '')
        .firstOrNull;
    _dropUnchecked(
      events,
      created == null
          ? getRoomById(RoomId(id))?.roomVersion
          : created.content.tryGet<String>('room_version'),
    );
  });

  /// Shows and stores now what the next sync will say as well.
  Future<void> applyLocally(Room room, JoinedRoomUpdate update) =>
      store.transaction(
        () => handleSync(
          SyncUpdate(
            nextBatch: '',
            rooms: RoomsUpdate(join: {room.id: update}),
          ),
        ),
      );

  /// Sends what was not sent when the program ended, before anything new.
  Future<void> resumeSending() async {
    for (final (:chatId, :messageId) in await files.store.unsent()) {
      final room = getRoomById(RoomId(chatId));
      // Also of one that arrived while the program ended.
      final sent = room == null ? null : await sentIdOf(room, messageId);
      if (sent != null) {
        await files.markSent(chatId, messageId, sent);
      } else if (room == null ||
          await store.getEventById(EventId(messageId), room) == null) {
        // The program ended before the message was stored.
        await files.forget(chatId, messageId);
      }
    }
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

  /// Removes a chat here that the server does not have any more.
  Future<void> applyLeave(Room room) => store.transaction(
    () => handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(leave: {room.id: LeftRoomUpdate()}),
      ),
    ),
  );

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
