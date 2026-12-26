// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'action_queue.dart';
import 'browser_attempt.dart';
import 'chat_overviews.dart';
import 'file_crypto.dart';
import 'file_store.dart';
import 'file_transfers.dart';
import 'fresh_tokens.dart';
import 'kept_clock.dart';
import 'kept_days.dart';
import 'links.dart';
import 'matrix_client.dart';
import 'matrix_directory.dart';
import 'matrix_kept_chats.dart';
import 'matrix_settings.dart';
import 'matrix_store.dart';
import 'matrix_timeline.dart';
import 'message_index.dart';
import 'message_search.dart';
import 'notices.dart';
import 'oauth.dart';
import 'own_identity.dart';
import 'quiet.dart';
import 'read_marks.dart';
import 'schema_steps.dart' show deleteForGood;
import 'secure_http.dart';
import 'trust_store.dart';
import 'work_store.dart';
import 'workplace.dart';

/// Opens the encrypted database [name] of this account. The app passes
/// app_vault's function, so this package never sees a key.
typedef OpenDatabase = Future<Database> Function(String name);

/// A [ChatAccount] on a Matrix server.
final class MatrixAccount implements ChatAccount {
  MatrixAccount._(
    this._http,
    this._messages,
    this._trustDatabase,
    this._trust,
    this._workDatabase,
    this._work,
    this._fileDatabase,
    this._files,
    this._now,
    this._preparePicture,
    this._crypto,
    this._filePatience,
    this._limits,
    this._firstChosen,
    OpenSearchIndex? openSearchIndex,
  ) : search = MatrixSearch(_messages, openSearchIndex);

  static const _keepEndedData = Duration(days: 7);

  final SecureHttpClient _http;
  final Database _messages;
  final Database _trustDatabase;
  final TrustStore _trust;
  final Database _workDatabase;
  final WorkStore _work;
  final Database _fileDatabase;
  final FileStore _files;
  final DateTime Function() _now;
  final PreparePicture? _preparePicture;
  final FileCrypto _crypto;
  final Duration _filePatience;

  /// Null on a device of the user's own.
  final WorkplaceLimits? _limits;

  /// What a test has chosen for the first session.
  Set<String>? _firstChosen;

  late final KeptSweep? _sweep = switch (_limits) {
    null => null,
    final limits => KeptSweep(_messages, _trust, _work, _files, search, limits),
  };

  @override
  late final MatrixKeptChats? keptChats = switch (_limits) {
    null => null,
    final limits => MatrixKeptChats(
      limits,
      _trust,
      _sweep!,
      signedIn: () => _signedIn,
      queue: () => _queue,
      close: _closeChat,
      draftOf: draftOf,
      publish: _publishChats,
    ),
  };

  @override
  late final MatrixDirectory directory = MatrixDirectory(
    () => _signedIn,
    _work,
    _publishChats,
  );
  final _noticeRules = NoticeRules();

  @override
  final MatrixSearch search;

  late final _own = MatrixIdentity(_trust, accepts: _http.accepts);

  MatrixClient? _client;
  ActionQueue? _queue;
  ChatOverviews? _overviews;
  Future<void> _looking = Future.value();
  AccountIdentity? _identity;
  Timer? _deletion;
  Completer<void>? _signedInAgain;

  /// The last step that changed the session, see [_inTurn].
  Future<void> _turn = Future.value();
  Future<void>? _closing;
  final _subscriptions = <StreamSubscription<void>>[];
  final _timelines = <MatrixTimeline>{};
  final _settings = <MatrixSettings>{};
  final _states = StreamController<AccountState>.broadcast();
  final _chatUpdates = StreamController<List<Chat>>.broadcast();
  final _ignoredUpdates = StreamController<Set<String>>.broadcast();
  final _news = StreamController<AccountNews>.broadcast();

  @override
  Set<String> ignoredPeople = const {};

  @override
  AccountState state = AccountState.signedOut;

  @override
  List<Chat> chats = const [];

  /// Opens the account and continues its session without waiting for the
  /// server. When this fails, all data stays as it is.
  ///
  /// [profile] says what may be stored here. On a workplace device that is no
  /// chat until some are chosen, see [keptChats]. What may not stay there any
  /// longer is deleted before this completes. If that fails, so does this.
  ///
  /// [uptime] is how long the computer runs, with its sleep. It keeps the days
  /// going on a workplace device whose clock was set back.
  ///
  /// The encryption library has to be loaded before. [loadLibrary] does the same
  /// in the helper isolates that encrypt and open files. Without [preparePicture],
  /// which the app takes from `pictures.dart`, no picture can be set. Without
  /// [openSearchIndex], or if it fails, nothing can be found.
  static Future<MatrixAccount> open({
    required DeviceProfile profile,
    required OpenDatabase openDatabase,
    OpenSearchIndex? openSearchIndex,
    http.Client? httpClient,
    PreparePicture? preparePicture,
    required LoadLibrary loadLibrary,
    @visibleForTesting int? fileBudget,
    @visibleForTesting Duration filePatience = FileTransfers.standardPatience,
    @visibleForTesting bool allowLoopbackHttp = false,
    @visibleForTesting Set<String>? chosenChats,
    DateTime Function() now = DateTime.now,
    Duration Function() uptime = _noUptime,
  }) => quietly(() async {
    if (!vod.isInitialized()) {
      throw const AccountException(AccountFailure.encryptionUnavailable);
    }
    final opened = <Database>[];
    MatrixAccount? account;
    try {
      for (final name in [
        'matrix',
        'matrix_trust',
        'matrix_work',
        'matrix_files',
      ]) {
        opened.add(await openDatabase(name));
        await _requireEncrypted(opened.last);
      }
      final trust = await TrustStore.open(opened[1]);
      if (chosenChats != null) {
        for (final id in trust.keptChats) {
          if (!chosenChats.contains(id)) await trust.dropChat(id);
        }
        for (final id in chosenChats) {
          await trust.keepChat(id, isFetched: true);
        }
      }
      account = MatrixAccount._(
        SecureHttpClient(inner: httpClient, allowLoopback: allowLoopbackHttp),
        opened[0],
        opened[1],
        trust,
        opened[2],
        await WorkStore.open(opened[2], now: now),
        opened[3],
        await FileStore.open(
          opened[3],
          budget:
              fileBudget ??
              switch (profile) {
                PersonalProfile() => FileStore.standardBudget,
                WorkplaceProfile() => FileStore.smallBudget,
              },
        ),
        now,
        preparePicture,
        FileCrypto(loadLibrary),
        filePatience,
        switch (profile) {
          PersonalProfile() => null,
          WorkplaceProfile() => WorkplaceLimits(
            profile,
            chosen: trust.keptChats,
            clock: KeptClock(trust, now, uptime),
          ),
        },
        chosenChats,
        openSearchIndex,
      );
      if (account._limits case final limits?) {
        account._files.takes = limits.allows;
      }
      await account._inTurn(account._resume);
      return account;
    } catch (e) {
      await account?._stop();
      await account?._files.close();
      for (final database in opened) {
        await database.close();
      }
      if (e case AccountException(failure: AccountFailure.clockDoubtful)) {
        rethrow;
      }
      throw const AccountException(AccountFailure.startFailed);
    }
  });

  static Duration _noUptime() => Duration.zero;

  static Future<void> _requireEncrypted(Database database) async {
    final status = await database.rawQuery('PRAGMA cipher_status');
    if ('${status.firstOrNull?.values.first}' != '1') {
      throw const AccountException(AccountFailure.startFailed);
    }
  }

  Future<void> _resume() async {
    final ended = _trust.ended;
    if (_limits case final limits?) {
      if (ended != null) await _wipe();
      if (limits.clock case final clock?) {
        await _checkClock(limits, clock);
        await clock.note();
      }
      await _sweep!.all();
    } else if (ended != null) {
      // Again, in case the program was stopped in between.
      await search.clear();
      await MatrixStore.wipe(_messages, keepMessages: true);
      await _showEnded(ended);
      return;
    }
    final client = await _newClient();
    await client.init(waitForFirstSync: false);
    if (client.isLogged()) return _started(client);
    // In case it could not be deleted when the user signed out.
    unawaited(search.clear());
    await (_limits == null ? _work.clear() : _work.clearForGood()).onError(
      (_, _) {},
    );
  }

  /// Everything here would go at once if a clock that is wrong counted. So the
  /// server is asked for the time first. If it does not answer, a clock that
  /// can be right is believed, and with any other nothing opens.
  Future<void> _checkClock(WorkplaceLimits limits, KeptClock clock) async {
    if (limits.chosen.isEmpty || clock.jump.inDays < limits.days.days) return;
    final server = await MatrixStore.serverIn(_messages);
    if (server == null) return;
    try {
      final answer = await _http
          .get(server.resolve('/_matrix/client/versions'))
          .timeout(const Duration(seconds: 5));
      return await clock.hear(HttpDate.parse(answer.headers['date'] ?? ''));
    } on Exception {
      if (!clock.isBeyondBelief) return;
      throw const AccountException(AccountFailure.clockDoubtful);
    }
  }

  Future<MatrixClient> _newClient() async {
    final line = FreshTokens(_http);
    final files = FileTransfers(_files, line, _crypto, patience: _filePatience);
    return MatrixClient(
      store: await MatrixStore.init(_messages, _trust, files, limits: _limits),
      trust: _trust,
      files: files,
      network: _http,
      line: line,
      waitForSignIn: () {
        _setState(AccountState.passwordNeeded);
        return (_signedInAgain = Completer()).future;
      },
      onEnded: _onEnded,
      beforeSync: directory.beforeSync,
      limits: _limits,
    );
  }

  /// Runs what begins or ends a session one after the other. Two at once would
  /// delete each other's data.
  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) {
      _requireOpen();
      return step();
    });
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  void _requireOpen() {
    if (_closing != null) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  Future<void> _started(MatrixClient client) async {
    // The SDK goes on without encryption when it cannot load it.
    if (!(client.encryption?.enabled ?? false)) {
      await client.stop();
      throw const AccountException(AccountFailure.encryptionUnavailable);
    }
    await client.readAccess();
    _client = client;
    _work.shared.device = client.deviceID!;
    _identity = AccountIdentity(
      userId: client.userID!,
      server: client.homeserver!,
    );
    final queue = _queue = ActionQueue(_work, client);
    _overviews = ChatOverviews(client, queue);
    ignoredPeople = client.ignored;
    _subscriptions
      ..add(client.onSync.stream.listen(_onSync))
      ..add(
        client.onDecryptedTimelineEvent.stream.listen(
          (event) => _look([event.room]),
        ),
      )
      ..add(
        queue.changes.listen((id) => _look([?client.getRoomById(RoomId(id))])),
      )
      ..add(client.onCancelSendEvent.stream.listen((_) => _publishChats()))
      ..add(client.onSyncStatus.stream.listen(_onSyncStatus));
    client.onEntered = keptChats?.onEntered;
    _own.attach(client);
    _setState(AccountState.connecting);
    _publishChats();
    _look([...client.rooms]);
    search.attach(client, queue);
    unawaited(client.store.threads.noteAllOlder());
    await client.resumeSending();
    await queue.sendHeldVotes();
    queue.start();
  }

  void _onSync(SyncUpdate update) {
    _client?.dropOthers();
    // What it notes is in memory at once.
    unawaited(directory.onSync(update));
    keptChats?.onLeft(update.rooms?.leave?.keys ?? const []);
    if (update.accountData?.isNotEmpty ?? false) _onAccountData();
    final joined = update.rooms?.join ?? const <String, JoinedRoomUpdate>{};
    _look(
      [for (final id in joined.keys) ?_client?.getRoomById(RoomId(id))],
      arrival: _client?.arrivalOf(update) ?? Arrival.first,
      arrived: {
        for (final MapEntry(key: id, value: room) in joined.entries)
          id: _arrivedIn(room),
      },
      invitations: {...?update.rooms?.invite?.keys},
    );
  }

  /// The IDs of the events that are new in a chat. What was written before the
  /// user came in is not, although it comes together with that.
  Set<String> _arrivedIn(JoinedRoomUpdate update) {
    final events = update.timeline?.events ?? const <MatrixEvent>[];
    bool isEntry(MatrixEvent event) {
      if (event.type != EventTypes.RoomMember ||
          event.stateKey != _identity?.userId ||
          event.content['membership'] != 'join') {
        return false;
      }
      final before = event.unsigned?['prev_content'];
      return before is! Map || before['membership'] != 'join';
    }

    final entry = events.lastIndexWhere(isEntry);
    return {for (final event in events.skip(entry + 1)) event.eventId};
  }

  void _onAccountData() {
    final client = _client;
    if (client == null) return;
    final before = ignoredPeople;
    final now = client.ignored;
    if (before.length == now.length && before.containsAll(now)) return;
    ignoredPeople = now;
    _ignoredUpdates.add(now);
    for (final timeline in _timelines) {
      timeline.refreshIgnored();
    }
    _look([...client.rooms]);
    unawaited(_showAgain(client, before.difference(now)).onError((_, _) {}));
  }

  /// The server has left out what [people] wrote while they were ignored.
  Future<void> _showAgain(MatrixClient client, Set<String> people) async {
    if (people.isEmpty) return;
    for (final room in [...client.rooms]) {
      if (room.membership != Membership.join) continue;
      for (final id in people) {
        if (room.directChatMatrixID == id ||
            await client.store.getUser(UserId(id), room) != null) {
          await client.reloadNewest(room);
          break;
        }
      }
    }
  }

  /// Looks into [rooms], shows the list once that is done, and then tells what
  /// is new.
  void _look(
    List<Room> rooms, {
    Arrival arrival = Arrival.live,
    Map<String, Set<String>> arrived = const {},
    Set<String> invitations = const {},
  }) {
    final overviews = _overviews;
    if (overviews == null) return;
    // As after the first sync. The list is not held up, only its counts are.
    if (rooms.length > 20) _publishChats();
    _looking = _looking.then((_) async {
      if (_overviews != overviews) return;
      try {
        await overviews.refresh(
          rooms,
          open: {..._timelines.map((t) => t.chatId)},
        );
      } catch (_) {
        // Closed meanwhile, or the database failed. The list stays usable.
      }
      if (_overviews != overviews) return;
      _publishChats();
      for (final timeline in _timelines) {
        timeline.showUnread(overviews.unreadIn(timeline.chatId));
      }
      final byId = {for (final chat in chats) chat.id: chat};
      _news.add(
        AccountNews(
          arrival,
          chats: [
            for (final room in rooms)
              if (byId[room.id] case final chat?)
                ChatNews(
                  chat,
                  unread: overviews.unreadMessages(room),
                  arrived: arrived[room.id] ?? const {},
                ),
          ],
          invitations: invitations,
        ),
      );
    });
  }

  void _onSyncStatus(SyncStatusUpdate update) {
    if (update.status == SyncStatus.finished) {
      if (_client case final client? when state != AccountState.online) {
        unawaited(_lookForPage(client).onError((_, _) {}));
      }
      _setState(AccountState.online);
      _look(const []);
      keptChats?.onAnswer();
      unawaited(_listAgain().onError((_, _) {}));
    } else if (update.status == SyncStatus.error) {
      final isExpected = switch (update.error?.exception) {
        // The SDK gives the first sync only ten seconds, then tries again
        // without a limit.
        TimeoutException() => _client?.prevBatch == null,
        // Has its own states.
        MatrixException(error: MatrixError.M_UNKNOWN_TOKEN) => true,
        _ => false,
      };
      if (!isExpected) {
        _setState(AccountState.offline);
        keptChats?.onUnreachable();
      }
    }
  }

  Future<void> _listAgain() async {
    if (await _client?.listAgain() ?? false) await _own.signThisAgain();
  }

  void _setState(AccountState value) {
    if (state == value) return;
    state = value;
    _states.add(value);
  }

  void _publishChats() {
    if (_chatUpdates.isClosed) return;
    final client = _client;
    chats = List.unmodifiable([
      if (client != null)
        for (final room in client.rooms)
          if (room.membership == Membership.join && !room.isSpace)
            _toChat(client, room),
    ]);
    _chatUpdates.add(chats);
    directory.refresh(client);
  }

  Chat _toChat(MatrixClient client, Room room) {
    final name = cleanName(room.name);
    final contact = room.directChatMatrixID;
    final isDirect = contact != null && client.isOnlyWith(room, contact);
    return Chat(
      id: room.id,
      name: name.isEmpty ? null : name,
      people: [
        for (final id in {?room.directChatMatrixID, ...?room.summary.mHeroes})
          if (id != client.userID)
            // Without its ID nobody could see that it is not theirs.
            switch (nameOf(room, id)) {
              final name when posesAsId(name, userId: id) => nameFrom(null, id),
              final name => name,
            },
      ],
      isDirect: isDirect,
      contactId: isDirect ? contact : null,
      isEncrypted: client.isEncrypted(room),
      unread: _overviews!.unread(room),
      mentions: _overviews!.mentions(room),
      isMarkedUnread: _queue!.isMarkedUnread(room),
      notices: _noticeRules.of(client, room.id),
      lastMessage: _overviews!.lastMessage(room),
    );
  }

  @override
  Stream<AccountState> get states => _states.stream;

  @override
  AccountIdentity? get identity => _identity;

  @override
  String? get identityKey => _own.publicKey;

  @override
  OwnIdentity get ownIdentity => _own;

  @override
  Stream<List<Chat>> get chatUpdates => _chatUpdates.stream;

  @override
  Stream<AccountNews> get news => _news.stream;

  static final _hostName = RegExp(r'^[\w.:-]+$');

  @override
  Future<ServerInfo> findServer(String name) => quietly(() async {
    final entered = Uri.tryParse(name.contains('://') ? name : 'https://$name');
    if (entered == null || !_hostName.hasMatch(entered.host)) {
      throw const AccountException(AccountFailure.invalidServer);
    }
    if (!_http.accepts(entered)) throw const InsecureAddress();
    return _waysOf(await _delegated(entered) ?? entered);
  });

  @override
  Future<ServerInfo> ownServer() =>
      quietly(() => _waysOf(_signedIn.homeserver!));

  /// Where the browser is offered as Matrix has it now, only that: a password
  /// typed into its page never passes this app. The older single sign-on
  /// stands beside a password, which not all accounts of such a server have.
  Future<ServerInfo> _waysOf(Uri address) async {
    final api = _api(address);
    final List<LoginFlow> flows;
    try {
      await api.getVersions().timeout(_lookupTimeout);
      if (await OAuthServer.find(_http, address) != null) {
        return ServerInfo(address, {SignInMethod.browser}, usesOAuth: true);
      }
      flows = await api.getLoginFlows().timeout(_lookupTimeout) ?? const [];
    } on Exception catch (e) {
      if (failureOf(e)
          case AccountFailure.refused || AccountFailure.unexpected) {
        throw const AccountException(AccountFailure.invalidServer);
      }
      rethrow;
    }
    final types = {for (final flow in flows) flow.type};
    return ServerInfo(address, {
      if (types.contains(AuthenticationTypes.sso)) SignInMethod.browser,
      if (types.contains(AuthenticationTypes.password)) SignInMethod.password,
    });
  }

  static const _lookupTimeout = Duration(seconds: 30);

  MatrixApi _api(Uri address, [String? token]) =>
      MatrixApi(homeserver: address, accessToken: token, httpClient: _http);

  /// The address that a domain names for its Matrix server.
  Future<Uri?> _delegated(Uri domain) async {
    final http.Response response;
    try {
      response = await _http
          .getFollowing(domain.resolve('/.well-known/matrix/client'))
          .timeout(_lookupTimeout);
    } on InsecureAddress {
      rethrow;
    } on Exception {
      return null; // the server itself decides whether it can be reached
    }
    if (response.statusCode != 200) return null;
    final Uri address;
    try {
      address = DiscoveryInformation.fromJson(
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>,
      ).mHomeserver.baseUrl;
    } catch (_) {
      return null; // some websites answer every address with a page
    }
    if (!_http.accepts(address)) throw const InsecureAddress();
    return address;
  }

  Future<LoginResponse> _login(
    Uri server,
    String user,
    String password, {
    String? deviceId,
    String? deviceName,
  }) async {
    try {
      return await _api(server)
          .login(
            AuthenticationTypes.password,
            identifier: AuthenticationUserIdentifier(user: user),
            password: password,
            deviceId: deviceId,
            initialDeviceDisplayName: deviceName,
            refreshToken: false,
          )
          .timeout(_lookupTimeout);
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_LIMIT_EXCEEDED) rethrow;
      throw const AccountException(AccountFailure.wrongCredentials);
    }
  }

  @override
  Future<void> signIn(
    ServerInfo server, {
    required String user,
    required String password,
    required String deviceName,
  }) => _step(() async {
    _require(AccountState.signedOut);
    final session = await _login(
      server.address,
      user,
      password,
      deviceName: deviceName,
    );
    await _begin(server.address, _session(session), deviceName);
  });

  static _Session _session(LoginResponse login) => _Session(
    userId: login.userId,
    deviceId: login.deviceId,
    token: login.accessToken,
  );

  Future<void> _begin(Uri server, _Session session, String deviceName) async {
    try {
      _requireOpen();
      await _wipe();
      final chosen = _firstChosen ?? const <String>{};
      _firstChosen = null;
      _limits?.choose(chosen);
      await _limits?.clock?.note();
      for (final id in chosen) {
        await _trust.keepChat(id, isFetched: true);
      }
      final client = await _newClient();
      await client.init(
        newToken: session.token,
        newTokenExpiresAt: session.oauth?.tokens.expiresAt,
        newRefreshToken: session.oauth?.tokens.refresh,
        newOidcClientId: session.oauth?.clientId,
        newHomeserver: server,
        newUserID: UserId(session.userId),
        newDeviceID: DeviceId(session.deviceId),
        newDeviceName: deviceName,
        waitForFirstSync: false,
      );
      await _started(client);
    } catch (_) {
      // Nothing of the new session was in use yet.
      try {
        await _stop();
        _setState(AccountState.signedOut);
        await _wipe();
      } finally {
        await _drop(server, session).onError((_, _) {});
      }
      rethrow;
    }
  }

  @override
  Future<void> continueSession(String password) => _step(() async {
    _require(AccountState.passwordNeeded);
    final client = _client!;
    final session = await _login(
      client.homeserver!,
      client.userID!,
      password,
      deviceId: client.deviceID,
    );
    await _continue(client, _session(session));
  });

  Future<void> _continue(MatrixClient client, _Session session) async {
    if (session.userId != client.userID ||
        session.deviceId != client.deviceID) {
      await _drop(client.homeserver!, session);
      throw const AccountException(AccountFailure.refused);
    }
    if (session.oauth != null || client.isFromBrowser) {
      // Before the tokens, so that an end of the program does not lose it.
      await _trust.noteOwn(OwnNote.unlisted, 'perhaps');
    }
    // Not through `init`: the SDK keeps a new token there only together with
    // a refresh token.
    await client.continueWith(
      session.token,
      expiresAt: session.oauth?.tokens.expiresAt,
      refresh: session.oauth?.tokens.refresh,
      clientId: session.oauth?.clientId,
    );
    _setState(AccountState.connecting);
    final waiting = _signedInAgain;
    _signedInAgain = null;
    waiting?.complete();
  }

  @override
  BrowserSignIn? get browserSignIn => _trust.attempt?.shown;

  @override
  Future<BrowserSignIn> beginInBrowser(
    ServerInfo server, {
    required Uri returnTo,
    required AppIntroduction app,
  }) async {
    late final BrowserSignIn begun;
    await _step(() async {
      final client = _client;
      if (client == null) _require(AccountState.signedOut);
      if (client != null && server.address != client.homeserver) {
        throw const AccountException(AccountFailure.wrongState);
      }
      final attempt = await BrowserAttempt.begin(
        _http,
        server,
        returnTo: returnTo,
        app: app,
        deviceId: client?.deviceID,
        now: _now(),
      );
      await _trust.setAttempt(attempt);
      begun = attempt.shown;
    });
    return begun;
  }

  @override
  Future<void> cancelInBrowser() => _step(() => _trust.setAttempt(null));

  @override
  Future<void> finishInBrowser(Uri answer) => _step(() async {
    final attempt = _trust.attempt;
    if (attempt == null) {
      throw const AccountException(AccountFailure.signInExpired);
    }
    // Before anything is done with it, so that no answer works twice.
    await _trust.setAttempt(attempt.spent);
    try {
      await _use(attempt, answer);
    } catch (_) {
      // Whoever opens the app next has to learn that the lock was faster.
      await _trust
          .setAttempt(_closing == null ? null : attempt.spent)
          .onError((_, _) {});
      rethrow;
    }
    await _trust.setAttempt(null);
  });

  Future<void> _use(BrowserAttempt attempt, Uri answer) async {
    final given = attempt.read(answer, _now());
    final client = _client;
    if (attempt.shown.isRenewal
        ? client == null || client.deviceID != attempt.deviceId
        : state != AccountState.signedOut) {
      throw const AccountException(AccountFailure.signInExpired);
    }
    final server = attempt.shown.server;
    final session = attempt.oauth == null
        ? await _loginWith(given, attempt)
        : await _exchange(given, attempt);
    if (client != null) {
      await _continue(client, session);
    } else {
      await _begin(server, session, attempt.deviceName);
    }
    if (session.oauth != null) {
      // The page cannot be told the name. Without it the session works too.
      unawaited(
        _client!
            .updateDevice(
              DeviceId(session.deviceId),
              displayName: attempt.deviceName,
            )
            .onError((_, _) {}),
      );
    }
  }

  Future<_Session> _loginWith(String token, BrowserAttempt attempt) async {
    try {
      return _session(
        await _api(attempt.shown.server)
            .login(
              AuthenticationTypes.token,
              token: token,
              deviceId: attempt.shown.isRenewal ? attempt.deviceId : null,
              initialDeviceDisplayName: attempt.deviceName,
              refreshToken: false,
            )
            .timeout(_lookupTimeout),
      );
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_LIMIT_EXCEEDED) rethrow;
      throw const AccountException(AccountFailure.refused);
    }
  }

  Future<_Session> _exchange(String code, BrowserAttempt attempt) async {
    final oauth = attempt.oauth!;
    final OAuthTokens tokens;
    try {
      tokens = await OAuthServer.askForTokens(_http, oauth.tokens, {
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': '${attempt.returnTo}',
        'client_id': oauth.clientId,
        'code_verifier': oauth.verifier,
      });
    } on OAuthRefusal {
      throw const AccountException(AccountFailure.refused);
    }
    _Session session(String userId) => _Session(
      userId: userId,
      deviceId: attempt.deviceId,
      token: tokens.access,
      oauth: (
        tokens: tokens,
        clientId: oauth.clientId,
        revocation: oauth.revocation,
      ),
    );
    try {
      final owner = await _api(
        attempt.shown.server,
        tokens.access,
      ).getTokenOwner().timeout(_lookupTimeout);
      // Another device would mean that the tokens belong to another sign-in.
      if (owner.deviceId != attempt.deviceId || !isUserId(owner.userId)) {
        throw const AccountException(AccountFailure.refused);
      }
      return session(owner.userId);
    } catch (_) {
      await _drop(attempt.shown.server, session('')).onError((_, _) {});
      rethrow;
    }
  }

  /// What the server said last. Null until it has answered.
  bool? _hasPage;

  /// Servers can get such a page, or lose it, during a session.
  Future<void> _lookForPage(MatrixClient client) async {
    final page = await client.findAccountPage();
    if (_client == client) _hasPage = page != null;
  }

  @override
  bool get hasAccountPage => _hasPage ?? _client?.isFromBrowser ?? false;

  @override
  Future<Uri> accountPage() =>
      quietly(() => _signedIn.accountPage('org.matrix.profile'));

  @override
  Future<void> signOut({bool loseKeys = false}) => _step(() async {
    final client = _client;
    if (client == null) throw const AccountException(AccountFailure.wrongState);
    if (!loseKeys &&
        (await client.store.getInboundGroupSessionsToUpload()).isNotEmpty) {
      throw const AccountException(AccountFailure.keysNotBackedUp);
    }
    client.isLeaving = true;
    try {
      if (!client.isFromBrowser || !await _revoke(client)) {
        await _logOut(client.homeserver!, client.accessToken!);
      }
    } catch (_) {
      client.isLeaving = false;
      rethrow;
    }
    await _stop();
    await _wipe();
    _setState(AccountState.signedOut);
  });

  /// False if the server has given up the way on which the session was begun.
  /// Then the token counts like any other, or not at all.
  Future<bool> _revoke(MatrixClient client) async {
    try {
      await client.revoke();
      return true;
    } on NoOAuth {
      return false;
    }
  }

  /// Ends a session that never came into use here.
  Future<void> _drop(Uri server, _Session session) async {
    final oauth = session.oauth;
    if (oauth == null) return _logOut(server, session.token);
    final refresh = oauth.tokens.refresh;
    await OAuthServer.endSession(
      _http,
      oauth.revocation,
      oauth.clientId,
      refresh ?? session.token,
      isRefresh: refresh != null,
    );
  }

  /// If the server cannot be reached this fails: the session would live on.
  Future<void> _logOut(Uri server, String token) async {
    try {
      await _api(server, token).logout().timeout(_lookupTimeout);
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_UNKNOWN_TOKEN) rethrow;
    }
  }

  Future<void> _onEnded(MatrixClient client) => _inTurn(() async {
    // Signed out in the meantime: a rejected token was the expected answer.
    if (_client != client) return;
    final session = (identity: _identity!, since: _now());
    await _trust.markEnded(session);
    await _stop();
    if (_limits != null) {
      // Nothing waits there for a new sign-in. Only who it was is still shown.
      await _wipe();
      _identity = session.identity;
      return _setState(AccountState.ended);
    }
    await search.clear();
    await MatrixStore.wipe(_messages, keepMessages: true);
    await _showEnded(session);
  });

  Future<void> _showEnded(EndedSession session) async {
    final left = session.since.add(_keepEndedData).difference(_now());
    if (left <= Duration.zero) return _wipe();
    _identity = session.identity;
    _setState(AccountState.ended);
    _deletion = Timer(left, () => unawaited(deleteEndedData()));
  }

  @override
  Future<void> deleteEndedData() => _step(() async {
    _require(AccountState.ended);
    await _wipe();
    _setState(AccountState.signedOut);
  });

  /// Closes everything that shows or changes messages.
  Future<void> _stop() async {
    await keptChats?.finish();
    for (final timeline in _timelines.toList()) {
      await timeline.close();
    }
    for (final settings in _settings.toList()) {
      await settings.close();
    }
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    await search.detach();
    await _own.detach();
    final client = _client;
    _client = null;
    _hasPage = null;
    _overviews = null;
    ignoredPeople = const {};
    await _queue?.stop();
    _queue = null;
    await client?.stop();
    // The next session can be that of somebody else.
    _limits?.choose(const {});
    _publishChats();
  }

  Future<void> _wipe() async {
    _deletion?.cancel();
    _identity = null;
    await search.clear();
    if (_limits == null) {
      await MatrixStore.wipe(_messages);
      await _trust.clear();
      await _work.clear();
      return _files.clear();
    }
    // The app says that everything is gone, so this waits until it is.
    await deleteForGood(_messages, () => MatrixStore.wipe(_messages));
    await _trust.clear();
    await _trust.keepOnly(chosen: const {}, known: (_) => false);
    await _work.clearForGood();
    await _files.clear();
    await _files.keepOnly(const {});
  }

  Future<void> _step(Future<void> Function() step) =>
      quietly(() => _inTurn(step));

  void _require(AccountState expected) {
    if (state != expected) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  MatrixClient get _signedIn =>
      _client ?? (throw const AccountException(AccountFailure.wrongState));

  @override
  Future<String> createChat(List<String> userIds, {String? name}) =>
      directory.createChat(userIds, name: name);

  @override
  Future<ChatTimeline> openTimeline(String chatId) => quietly(() async {
    final client = _signedIn;
    final room = _joined(chatId);
    final timeline = await MatrixTimeline.open(
      client,
      room,
      queue: _queue!,
      onClosed: _timelines.remove,
    );
    _timelines.add(timeline);
    if (timeline.canHaveOlderUnread) {
      try {
        await _overviews?.refresh([room], open: {chatId});
      } catch (_) {
        // Closed meanwhile, or the database failed. It shows what it has.
      }
      timeline.showUnread(_overviews?.unreadIn(chatId) ?? const []);
    }
    if (_client != client) {
      await timeline.close();
      throw const AccountException(AccountFailure.wrongState);
    }
    return timeline;
  });

  /// Not an invitation, of which nothing may be loaded.
  Room _joined(String chatId) {
    final room = _signedIn.getRoomById(RoomId(chatId));
    if (room?.membership != Membership.join) {
      throw const AccountException.refused(RefusalReason.notFound);
    }
    return room!;
  }

  Future<void> _closeChat(String chatId) async {
    for (final timeline in _timelines.toList()) {
      if (timeline.chatId == chatId) await timeline.close();
    }
    for (final settings in _settings.toList()) {
      if (settings.chatId == chatId) await settings.close();
    }
  }

  @override
  Future<ChatSettings> openSettings(String chatId) => quietly(() async {
    final client = _signedIn;
    final settings = await MatrixSettings.open(
      client,
      _joined(chatId),
      preparePicture: _preparePicture,
      onClosed: _settings.remove,
    );
    _settings.add(settings);
    if (_client != client) {
      await settings.close();
      throw const AccountException(AccountFailure.wrongState);
    }
    return settings;
  });

  @override
  Future<void> leave(String chatId) => quietly(() async {
    Future<void> leave() => directory.leave(_signedIn, _joined(chatId));
    await (keptChats?.leaving(chatId, leave) ?? leave());
    await _closeChat(chatId);
  });

  @override
  Future<void> setNotices(String chatId, ChatNotices notices) =>
      quietly(() async {
        await _noticeRules.set(_signedIn, _joined(chatId).id, notices);
        _publishChats();
      });

  @override
  Stream<Set<String>> get ignoredUpdates => _ignoredUpdates.stream;

  @override
  Future<void> ignore(String userId) => _setIgnored(userId, isIgnored: true);

  @override
  Future<void> stopIgnoring(String userId) =>
      _setIgnored(userId, isIgnored: false);

  Future<void> _setIgnored(String userId, {required bool isIgnored}) =>
      quietly(() async {
        final client = _signedIn;
        if (!isUserId(userId) || userId == client.userID) {
          throw const AccountException.refused(RefusalReason.invalidInput);
        }
        await client.setIgnored(userId, isIgnored: isIgnored);
      });

  @override
  Future<void> markRead(
    String chatId, {
    String? messageId,
    Map<String?, String>? lanes,
    required bool tellOthers,
  }) => quietly(() async {
    final room = _joined(chatId);
    final (client, queue) = (_signedIn, _queue!);
    await (lanes == null
        ? readAll(
            client,
            room,
            queue,
            messageId: messageId,
            tellOthers: tellOthers,
          )
        : readLanes(client, room, queue, lanes, tellOthers: tellOthers));
  });

  @override
  Future<void> markUnread(String chatId) => quietly(() async {
    if (_queue!.isMarkedUnread(_joined(chatId))) return;
    await _queue!.add(chatId, ActionKind.markUnread);
  });

  /// Also while the account is closing: a message that was just stored takes its
  /// draft along.
  String get _writer {
    final identity = _identity;
    if (identity == null || state == AccountState.ended) {
      throw const AccountException(AccountFailure.wrongState);
    }
    return identity.userId;
  }

  @override
  Draft? draftOf(String chatId) =>
      _identity == null || state == AccountState.ended
      ? null
      : _work.draftOf(_writer, chatId);

  @override
  Map<String, Draft> get drafts => switch (_identity) {
    null => const {},
    final identity => _work.draftsOf(identity.userId),
  };

  @override
  Future<void> saveDraft(
    String chatId,
    Draft? draft, {
    bool isUrgent = false,
  }) => quietly(() async {
    // The field of a chat may close only after the chat was taken out.
    if (!_mayKeep(chatId) && !(draft?.isEmpty ?? true)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await _work.saveDraft(_writer, chatId, draft, isUrgent: isUrgent);
  });

  /// Not on a workplace device where the chat is not chosen.
  bool _mayKeep(String chatId) => _limits?.allows(chatId) ?? true;

  @override
  Stream<String> get draftChanges => _work.shared.changes
      .where(
        (place) =>
            place.kind == SharedKind.drafts &&
            place.accountId == _identity?.userId,
      )
      .map((place) => place.key);

  @override
  Future<void> moveDrafts(Map<String, Draft> drafts) => quietly(() async {
    final identity = _identity;
    if (identity == null) {
      throw const AccountException(AccountFailure.wrongState);
    }
    await _work.moveDrafts(identity.userId, {
      for (final MapEntry(:key, :value) in drafts.entries)
        if (_mayKeep(key)) key: value,
    });
  });

  @override
  Future<List<LaneNote>> laneNotes(String chatId) =>
      quietly(() async => _work.laneNotes(_writer, chatId));

  @override
  Future<void> saveLaneNote(String chatId, LaneNote note) => quietly(() async {
    // As with a draft, the chat can be gone by now.
    if (_mayKeep(chatId)) await _work.saveLaneNote(_writer, chatId, note);
  });

  @override
  Future<void> confirmIdentity(String userId, String identity) =>
      quietly(() async {
        final client = _signedIn;
        // The own one needs a proof, which a click is not.
        if (userId == client.userID) {
          throw const AccountException(AccountFailure.wrongState);
        }
        // It may have changed again since the user looked at it.
        if (client.changedIdentityOf(userId) != identity) {
          throw const AccountException(AccountFailure.identityChanged);
        }
        await client.renewKeysWith(userId);
        await _trust.confirm(userId, identity);
      });

  /// For tests that act as the server or another device.
  @visibleForTesting
  Client? get sdkClient => _client;

  @override
  Future<void> close() => _closing ??= quietly(() async {
    // What was typed is safe before anything can take long.
    await _work.finish().onError((_, _) {});
    // A sign-in that is running can still end its session on the server. The
    // lock must not wait longer for it.
    await _turn.timeout(const Duration(seconds: 2), onTimeout: () {});
    _deletion?.cancel();
    if (_trust.keptChats.isNotEmpty) {
      await _limits?.clock?.note().onError((_, _) {});
    }
    await _stop();
    _http.close();
    await search.close();
    await _messages.close();
    await _trustDatabase.close();
    await _own.close();
    // Late, because a message that was just stored takes its draft along.
    await _work.close().onError((_, _) {});
    await _workDatabase.close();
    await _files.close();
    await _fileDatabase.close();
    unawaited(_states.close());
    unawaited(_chatUpdates.close());
    unawaited(_ignoredUpdates.close());
    unawaited(_news.close());
    directory.close();
    keptChats?.close();
  });
}

/// What a sign-in brought, whichever way it went.
final class _Session {
  const _Session({
    required this.userId,
    required this.deviceId,
    required this.token,
    this.oauth,
  });

  final String userId;
  final String deviceId;
  final String token;

  /// Null for a session without an end.
  final ({OAuthTokens tokens, String clientId, Uri revocation})? oauth;
}
