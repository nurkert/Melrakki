// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_identity.dart';

const anna = '@anna:example.org';
const ben = '@ben:example.org';
const mira = '@mira:example.org';

var _ids = 0;

Message message(
  String text, {
  String sender = ben,
  String? name,
  DateTime? time,
  Delivery? delivery,
  Protection protection = Protection.confirmed,
  MessageContent? content,
  bool isNameShared = false,
}) => Message(
  id: 'm${_ids++}',
  senderId: sender,
  senderName: name ?? {anna: 'Anna', ben: 'Ben', mira: 'Mira'}[sender]!,
  time: time ?? DateTime.now(),
  isNameShared: isNameShared,
  content: content ?? TextContent(text),
  protection: protection,
  delivery: delivery ?? (sender == anna ? Delivery.sent : null),
);

Chat chat(
  String id, {
  String? name,
  List<String> people = const ['Ben'],
  bool isDirect = true,
  bool isEncrypted = true,
  int unread = 0,
  Message? last,
}) => Chat(
  id: id,
  name: name,
  people: people,
  isDirect: isDirect,
  isEncrypted: isEncrypted,
  unread: unread,
  lastMessage: last,
);

/// An account without a server. Everything it answers can be set.
final class FakeAccount implements ChatAccount {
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
  final timelines = <String, FakeTimeline>{};

  /// Who is signed in.
  String userId = anna;

  @override
  final FakeIdentity ownIdentity = FakeIdentity();

  @override
  String? identityKey = 'ownkey12ownkey34';

  /// What the next call fails with.
  AccountFailure? failure;
  Set<SignInMethod> methods = {SignInMethod.password};
  final calls = <String>[];
  bool isClosed = false;

  /// Closing waits for this.
  Future<void> closing = Future.value();

  /// Calls wait for this.
  Future<void> delay = Future.value();

  @override
  AccountState get state => _state;
  set state(AccountState value) => _states.add(_state = value);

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

  Future<void> _call(String name) async {
    calls.add(name);
    await delay;
    final now = failure;
    failure = null;
    if (now != null) throw AccountException(now);
  }

  @override
  Future<ServerInfo> findServer(String name) async {
    await _call('findServer $name');
    return ServerInfo(Uri.https('matrix.$name'), methods);
  }

  @override
  Future<void> signIn(
    ServerInfo server, {
    required String user,
    required String password,
    required String deviceName,
  }) async {
    await _call('signIn $user $password');
    state = AccountState.online;
  }

  @override
  Future<void> continueSession(String password) async {
    await _call('continueSession $password');
    state = AccountState.online;
  }

  @override
  Future<void> signOut({bool loseKeys = false}) async {
    await _call('signOut $loseKeys');
    state = AccountState.signedOut;
  }

  @override
  Future<void> deleteEndedData() async {
    await _call('deleteEndedData');
    state = AccountState.signedOut;
  }

  @override
  Future<String> createChat(List<String> userIds, {String? name}) async {
    await _call('createChat ${userIds.join(' ')} $name');
    timelines['new'] = FakeTimeline([]);
    chats = [chat('new', name: name), ...chats];
    return 'new';
  }

  @override
  Future<ChatTimeline> openTimeline(String chatId) async {
    await _call('openTimeline $chatId');
    return timelines.putIfAbsent(chatId, () => FakeTimeline([]))..closes = 0;
  }

  @override
  Future<void> markRead(
    String chatId, {
    String? messageId,
    required bool tellOthers,
  }) => _call('markRead $chatId $messageId $tellOthers');

  @override
  Future<void> confirmIdentity(String userId, String identity) async {
    await _call('confirmIdentity $userId $identity');
    for (final timeline in timelines.values) {
      timeline.issues = [];
    }
  }

  @override
  Future<void> close() async {
    await closing;
    isClosed = true;
    await ownIdentity.close();
    await _states.close();
    await _updates.close();
  }
}

final class FakeTimeline implements ChatTimeline {
  /// Newest first.
  FakeTimeline(this._messages, {this.older = const []});

  List<Message> _messages;
  List<Message> older;
  List<RecipientIssue> _issues = [];
  final _states = StreamController<TimelineState>.broadcast();
  AccountFailure? failure;
  final calls = <String>[];
  int closes = 0;

  @override
  TimelineState get state => TimelineState(
    messages: _messages,
    hasOlder: older.isNotEmpty,
    issues: _issues,
  );

  @override
  Stream<TimelineState> get states => _states.stream;

  set messages(List<Message> value) {
    _messages = value;
    _states.add(state);
  }

  set issues(List<RecipientIssue> value) {
    _issues = value;
    _states.add(state);
  }

  void receive(Message message) => messages = [message, ..._messages];

  Future<void> _call(String name) async {
    calls.add(name);
    final now = failure;
    failure = null;
    if (now != null) throw AccountException(now);
  }

  @override
  Future<void> loadOlder() async {
    await _call('loadOlder');
    final next = older;
    older = [];
    messages = [..._messages, ...next];
  }

  /// Storing a message waits for this.
  Future<void> storing = Future.value();

  @override
  Future<void> send(String text) async {
    await storing;
    await _call('send $text');
    receive(message(text, sender: anna));
  }

  @override
  Future<void> retry(String messageId) => _call('retry $messageId');

  @override
  Future<void> cancel(String messageId) async {
    await _call('cancel $messageId');
    messages = [
      for (final m in _messages)
        if (m.id != messageId) m,
    ];
  }

  @override
  Future<void> close() async => closes++;
}
