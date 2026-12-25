// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_directory.dart';
import 'fake_identity.dart';
import 'fake_kept_chats.dart';
import 'fake_search.dart';
import 'fake_settings.dart';
import 'fake_timeline.dart';

export 'fake_directory.dart';
export 'fake_kept_chats.dart';
export 'fake_search.dart';
export 'fake_settings.dart';
export 'fake_timeline.dart';

Chat chat(
  String id, {
  String? name,
  List<String> people = const ['Ben'],
  bool isDirect = true,
  String? contactId,
  bool isEncrypted = true,
  int unread = 0,
  int mentions = 0,
  bool isMarkedUnread = false,
  ChatNotices notices = ChatNotices.all,
  Message? last,
}) => Chat(
  id: id,
  name: name,
  people: people,
  isDirect: isDirect,
  contactId: contactId,
  isEncrypted: isEncrypted,
  unread: unread,
  mentions: mentions,
  isMarkedUnread: isMarkedUnread,
  notices: notices,
  lastMessage: last,
);

/// An account without a server. Everything it answers can be set, and what is
/// done with it shows as with a real one.
final class FakeAccount with FakeCalls implements ChatAccount {
  FakeAccount({
    this._state = AccountState.online,
    this._chats = const [],
    Map<String, List<Message>> messages = const {},
  }) {
    for (final MapEntry(:key, :value) in messages.entries) {
      timelines[key] = FakeTimeline(value);
    }
  }

  AccountState _state;
  List<Chat> _chats;
  final _states = StreamController<AccountState>.broadcast();
  final _updates = StreamController<List<Chat>>.broadcast();
  final _ignoredUpdates = StreamController<Set<String>>.broadcast();
  final _news = StreamController<AccountNews>.broadcast();
  final timelines = <String, FakeTimeline>{};
  final settings = <String, FakeSettings>{};
  final _draftChanges = StreamController<String>.broadcast();

  /// The drafts by who wrote them and by their chats. They outlast the account,
  /// as a database does, when the next one gets the same map.
  Map<String, Map<String, Draft>> storedDrafts = {};

  /// The chats whose draft was stored without a pause.
  final urgentDrafts = <String>[];
  Map<String, Draft> get _drafts => storedDrafts.putIfAbsent(userId, () => {});

  @override
  late final FakeDirectory directory = FakeDirectory(this);

  /// Null as on a device of the user's own.
  @override
  FakeKeptChats? keptChats;

  @override
  final FakeSearch search = FakeSearch();

  /// Who is signed in.
  String userId = anna;

  @override
  final FakeIdentity ownIdentity = FakeIdentity();

  @override
  String? identityKey = 'ownkey12ownkey34';

  Set<SignInMethod> methods = {SignInMethod.password};
  bool isClosed = false;

  /// Closing waits for this.
  Future<void> closing = Future.value();

  @override
  AccountState get state => _state;
  set state(AccountState value) {
    if (value == AccountState.signedOut) {
      storedDrafts.clear();
      directory.entries = Entries();
      ignoredPeople = const {};
    }
    _states.add(_state = value);
  }

  @override
  Stream<AccountState> get states => _states.stream;

  @override
  AccountIdentity? get identity => _state == AccountState.signedOut
      ? null
      : AccountIdentity(userId: userId, server: Uri.https('example.org'));

  @override
  List<Chat> get chats => _chats;
  set chats(List<Chat> value) => _updates.add(_chats = value);

  @override
  Stream<List<Chat>> get chatUpdates => _updates.stream;

  @override
  Stream<AccountNews> get news => _news.stream;

  /// What the server says about a chat of the list: which messages nobody has
  /// read, newest first. The first of them has just come.
  void tell(String chatId, List<Message> unread) {
    changeChat(
      chatId,
      unread: unread.length,
      mentions: unread.where((m) => m.mentionsMe).length,
    );
    _news.add(
      AccountNews(
        Arrival.live,
        chats: [
          ChatNews(
            _chat(chatId),
            unread: unread,
            arrived: {?unread.firstOrNull?.id},
          ),
        ],
      ),
    );
  }

  /// Somebody wants the user in chats that [directory] has already.
  void tellInvitations(Set<String> chatIds) =>
      _news.add(AccountNews(Arrival.live, invitations: chatIds));

  bool get _isSignedIn =>
      _state != AccountState.signedOut && _state != AccountState.ended;

  Chat _chat(String id) {
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    return _chats.firstWhere(
      (c) => c.id == id,
      orElse: () =>
          throw const AccountException.refused(RefusalReason.notFound),
    );
  }

  /// Puts a chat on top of the list.
  void addChat(Chat chat) {
    timelines[chat.id] ??= FakeTimeline([]);
    chats = [chat, ..._chats.where((c) => c.id != chat.id)];
  }

  /// Changes one line of the list.
  void changeChat(
    String id, {
    String? Function()? name,
    bool? isEncrypted,
    int? unread,
    int? mentions,
    bool? isMarkedUnread,
    ChatNotices? notices,
  }) => chats = [
    for (final c in _chats)
      if (c.id != id)
        c
      else
        chat(
          id,
          name: name == null ? c.name : name(),
          people: c.people,
          isDirect: c.isDirect,
          contactId: c.contactId,
          isEncrypted: isEncrypted ?? c.isEncrypted,
          unread: unread ?? c.unread,
          mentions: mentions ?? c.mentions,
          isMarkedUnread: isMarkedUnread ?? c.isMarkedUnread,
          notices: notices ?? c.notices,
          last: c.lastMessage,
        ),
  ];

  /// The chat is gone, as after leaving it or being removed. Only leaving
  /// deletes the draft.
  Future<void> removeChat(String id) async {
    chats = [..._chats.where((c) => c.id != id)];
    await timelines.remove(id)?.end();
    await settings.remove(id)?.end();
  }

  /// Somebody puts the user out of a chat.
  Future<void> endChat(
    String id, {
    EndingKind kind = EndingKind.removed,
    String by = mira,
    String? reason,
  }) async {
    final name = _chat(id).name;
    await removeChat(id);
    directory.entries = Entries(
      invitations: directory.entries.invitations,
      requests: directory.entries.requests,
      endings: [
        ...directory.entries.endings,
        ChatEnding(
          chatId: id,
          kind: kind,
          name: name,
          by: person(by),
          reason: reason,
          time: DateTime.now(),
        ),
      ],
    );
  }

  @override
  Future<ServerInfo> findServer(String name) async {
    await call('findServer $name');
    return ServerInfo(Uri.https('matrix.$name'), methods);
  }

  @override
  Future<void> signIn(
    ServerInfo server, {
    required String user,
    required String password,
    required String deviceName,
  }) async {
    await call('signIn $user $password');
    state = AccountState.online;
  }

  @override
  Future<void> continueSession(String password) async {
    await call('continueSession $password');
    state = AccountState.online;
  }

  @override
  Future<ServerInfo> ownServer() async {
    await call('ownServer');
    return ServerInfo(identity!.server, methods);
  }

  @override
  BrowserSignIn? browserSignIn;

  /// Each sign-in in the browser has a state of its own.
  var _attempts = 0;

  @override
  Future<BrowserSignIn> beginInBrowser(
    ServerInfo server, {
    required Uri returnTo,
    required AppIntroduction app,
  }) async {
    await call('beginInBrowser ${server.address.host} $returnTo');
    final state = 'state${++_attempts}';
    return browserSignIn = BrowserSignIn(
      server: server.address,
      page: Uri.https('login.example.org', '/authorize', {'state': state}),
      state: state,
      until: DateTime.now().add(const Duration(minutes: 10)),
      isRenewal: _isSignedIn,
    );
  }

  @override
  Future<void> finishInBrowser(Uri answer) async {
    browserSignIn = null;
    await call('finishInBrowser $answer');
    state = AccountState.online;
  }

  @override
  Future<void> cancelInBrowser() async {
    await call('cancelInBrowser');
    browserSignIn = null;
  }

  @override
  bool hasAccountPage = false;

  @override
  Future<Uri> accountPage() async {
    await call('accountPage');
    return Uri.https('login.example.org', '/account/', {
      'action': 'org.matrix.profile',
    });
  }

  @override
  Future<void> signOut({bool loseKeys = false}) async {
    await call('signOut $loseKeys');
    state = AccountState.signedOut;
  }

  @override
  Future<void> deleteEndedData() async {
    await call('deleteEndedData');
    state = AccountState.signedOut;
  }

  @override
  Future<String> createChat(List<String> userIds, {String? name}) async {
    await call('createChat ${userIds.join(' ')} $name');
    timelines['new'] = FakeTimeline([]);
    addChat(chat('new', name: name));
    return 'new';
  }

  @override
  Future<ChatTimeline> openTimeline(String chatId) async {
    await call('openTimeline $chatId');
    return timelines.putIfAbsent(chatId, () => FakeTimeline([]))
      ..ignored = ignoredPeople
      ..closes = 0;
  }

  @override
  Future<ChatSettings> openSettings(String chatId) async {
    await call('openSettings $chatId');
    final chat = _chat(chatId);
    return settings.putIfAbsent(chatId, () => FakeSettings(this, chat))
      ..closes = 0;
  }

  @override
  Future<void> leave(String chatId) async {
    await call('leave $chatId');
    _chat(chatId);
    if (_drafts.remove(chatId) != null) _draftChanges.add(chatId);
    await removeChat(chatId);
  }

  @override
  Future<void> setNotices(String chatId, ChatNotices notices) async {
    await call('setNotices $chatId ${notices.name}');
    _chat(chatId);
    changeChat(chatId, notices: notices);
  }

  @override
  Set<String> ignoredPeople = const {};

  @override
  Stream<Set<String>> get ignoredUpdates => _ignoredUpdates.stream;

  @override
  Future<void> ignore(String userId) async {
    await call('ignore $userId');
    require(
      isUserId(userId) && userId != this.userId,
      RefusalReason.invalidInput,
    );
    _setIgnored({...ignoredPeople, userId});
  }

  @override
  Future<void> stopIgnoring(String userId) async {
    await call('stopIgnoring $userId');
    _setIgnored({...ignoredPeople}..remove(userId));
  }

  void _setIgnored(Set<String> people) {
    _ignoredUpdates.add(ignoredPeople = Set.unmodifiable(people));
    for (final timeline in timelines.values) {
      timeline.ignored = people;
    }
    directory.hideIgnored();
  }

  /// Ends the count of a chat that is read to its end.
  @override
  Future<void> markRead(
    String chatId, {
    String? messageId,
    Map<String?, String>? lanes,
    required bool tellOthers,
  }) async {
    await call('markRead $chatId ${lanes ?? messageId} $tellOthers');
    _chat(chatId);
    if (lanes != null) {
      final timeline = timelines[chatId];
      timeline?.readUpToOf = {...timeline.state.readUpToOf, ...lanes};
      return;
    }
    final messages = timelines[chatId]?.state.messages ?? const <Message>[];
    int? positionOf(String? id) {
      final i = messages.indexWhere((m) => m.id == id);
      return i < 0 ? null : i;
    }

    final position = messageId == null ? 0 : positionOf(messageId);
    // Older than all that are here.
    if (position == null) return;
    final before = positionOf(timelines[chatId]?.state.readUpTo);
    // Nothing moves back.
    if (before == null || position < before) {
      timelines[chatId]?.readUpTo = messages.elementAtOrNull(position)?.id;
    }
    final others = messages.take(position).where((m) => !m.isMine);
    changeChat(
      chatId,
      unread: others.length,
      mentions: others.where((m) => m.mentionsMe).length,
      isMarkedUnread: false,
    );
  }

  @override
  Future<void> markUnread(String chatId) async {
    await call('markUnread $chatId');
    _chat(chatId);
    changeChat(chatId, isMarkedUnread: true);
  }

  @override
  Draft? draftOf(String chatId) => _isSignedIn ? _drafts[chatId] : null;

  @override
  Map<String, Draft> get drafts =>
      _state == AccountState.signedOut ? const {} : {..._drafts};

  @override
  Stream<String> get draftChanges => _draftChanges.stream;

  @override
  Future<void> moveDrafts(Map<String, Draft> drafts) async {
    await call('moveDrafts');
    _drafts.addAll(drafts);
  }

  /// Not among [calls], because it can come with every letter.
  @override
  Future<void> saveDraft(
    String chatId,
    Draft? draft, {
    bool isUrgent = false,
  }) async {
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    if (isUrgent) urgentDrafts.add(chatId);
    draft == null || draft.isEmpty
        ? _drafts.remove(chatId)
        : _drafts[chatId] = draft;
  }

  /// What is stored of the lanes, by chat. Outlasts the account as
  /// [storedDrafts] do.
  Map<String, Map<LaneId, LaneNote>> storedLaneNotes = {};

  /// Reading them waits for this.
  Future<void> readingLaneNotes = Future.value();

  @override
  Future<List<LaneNote>> laneNotes(String chatId) async {
    await readingLaneNotes;
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    return [...?storedLaneNotes[chatId]?.values];
  }

  @override
  Future<void> saveLaneNote(String chatId, LaneNote note) async {
    if (!_isSignedIn) throw const AccountException(AccountFailure.wrongState);
    (storedLaneNotes[chatId] ??= {})[note.lane] = note;
  }

  @override
  Future<void> confirmIdentity(String userId, String identity) async {
    await call('confirmIdentity $userId $identity');
    for (final timeline in timelines.values) {
      timeline.issues = [];
    }
  }

  @override
  Future<void> close() async {
    await closing;
    isClosed = true;
    await ownIdentity.close();
    await search.close();
    await _states.close();
    await _updates.close();
    await _ignoredUpdates.close();
    await _draftChanges.close();
    await directory.close();
  }
}
