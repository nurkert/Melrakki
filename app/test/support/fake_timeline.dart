// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_attachments.dart';
import 'fake_polls.dart';

const anna = '@anna:example.org';
const ben = '@ben:example.org';
const mira = '@mira:example.org';

const _names = {anna: 'Anna', ben: 'Ben', mira: 'Mira'};

/// [id] with an invented name.
Person person(String id) =>
    Person(id, _names[id] ?? id.substring(1).split(':').first);

var _ids = 0;

/// A new ID for anything.
String newId(String prefix) => '$prefix${_ids++}';

Message message(
  String text, {
  String sender = ben,
  String? name,
  DateTime? time,
  Delivery? delivery,
  Protection protection = Protection.confirmed,
  MessageContent? content,
  bool isNameShared = false,
  MessageReference? replyTo,
  String? threadId,
  MessageEdit? edit,
  List<Reaction> reactions = const [],
  List<ReadReceipt> readBy = const [],
  bool mentionsMe = false,
}) => Message(
  id: newId('m'),
  senderId: sender,
  senderName: name ?? person(sender).name,
  time: time ?? DateTime.now(),
  isNameShared: isNameShared,
  content: content ?? TextContent(text),
  protection: protection,
  delivery: delivery ?? (sender == anna ? Delivery.sent : null),
  replyTo: replyTo,
  threadId: threadId,
  edit: edit,
  reactions: reactions,
  readBy: readBy,
  mentionsMe: mentionsMe,
);

/// What every part of the invented account can do: note what is called, wait,
/// and fail.
mixin FakeCalls {
  final calls = <String>[];

  /// What the next call fails with.
  AccountFailure? failure;

  /// With [AccountFailure.refused].
  RefusalReason? reason;

  /// Calls wait for this.
  Future<void> delay = Future.value();

  Future<void> call(String name) async {
    calls.add(name);
    await delay;
    final now = failure;
    final why = reason;
    failure = reason = null;
    if (now != null) throw AccountException(now, why);
  }
}

/// Fails as an account does with what the user may not do.
void require(
  bool isAllowed, [
  RefusalReason reason = RefusalReason.notAllowed,
]) {
  if (!isAllowed) throw AccountException.refused(reason);
}

/// What the server says to messages and changes.
enum FakeAnswer {
  accepts,

  /// Nothing, as while offline: everything stays on its way.
  waits,
  refuses,
}

/// Something done with a message that the server has not accepted.
final class _Change {
  _Change(this.kind, this.messageId, this.text, this.content);

  final String id = newId('c');
  final time = DateTime.now();
  final ChangeKind kind;

  /// Follows the message when that gets its final ID.
  String messageId;
  final String? text;

  /// Of a poll, which is more than a text.
  final MessageContent? content;
  bool hasFailed = false;

  /// The answers of a vote.
  Set<String>? votes;

  bool get isPin => kind == ChangeKind.pin || kind == ChangeKind.unpin;

  PendingChange get shown => PendingChange(
    id: id,
    kind: kind,
    delivery: hasFailed ? Delivery.failed : Delivery.sending,
    text: text,
  );
}

/// A conversation without a server. It keeps the rules of [ChatTimeline]:
/// changes show at once, wait, fail and can be repeated, see [answer].
final class FakeTimeline with FakeCalls implements ChatTimeline {
  /// Newest first.
  FakeTimeline(List<Message> messages, {List<Message> older = const []})
    : _messages = [...messages],
      _older = [...older] {
    _show();
  }

  @override
  late final FakeAttachments attachments = FakeAttachments(this);

  @override
  late final FakePolls polls = FakePolls(this);

  static const everything = ChatRights(
    canSend: true,
    canSendStickers: true,
    canReact: true,
    canDeleteOwn: true,
    canDeleteOthers: true,
    canPin: true,
    canStartPoll: true,
    canVote: true,
    canEndPoll: true,
  );

  /// As the server has them, and own ones that it does not have yet.
  List<Message> _messages;
  List<Message> _older;

  /// A server that always has one more page, and what is on it.
  List<Message> Function()? endless;
  final _changes = <_Change>[];
  final _versions = <String, List<MessageVersion>>{};
  final _pins = <String>[];
  var _loadsPins = false;

  /// Messages that are answered or pinned and not in the list. A pinned one
  /// that is nowhere is missing.
  final elsewhere = <String, Message>{};

  List<RecipientIssue> _issues = const [];
  List<Person> _typing = const [];
  ChatRights _rights = everything;
  String? _readUpTo;
  Map<String?, String> _readUpToOf = const {};
  Map<String, int> _unreadOf = const {};
  Map<String, ThreadHistory> _threads = const {};
  bool _isMember = true;
  Set<String> _ignored = const {};
  FakeAnswer _answer = FakeAnswer.accepts;
  final _states = StreamController<TimelineState>.broadcast();
  int closes = 0;

  @override
  TimelineState state = TimelineState(
    messages: const [],
    hasOlder: false,
    issues: const [],
  );

  @override
  Stream<TimelineState> get states => _states.stream;

  FakeAnswer get answer => _answer;

  /// Also answers everything that waits.
  set answer(FakeAnswer value) {
    _answer = value;
    _settle();
    _show();
  }

  set messages(List<Message> value) => _set(() => _messages = [...value]);
  set older(List<Message> value) => _set(() => _older = [...value]);
  set issues(List<RecipientIssue> value) => _set(() => _issues = value);
  set typing(List<Person> value) => _set(() => _typing = value);
  set rights(ChatRights value) => _set(() => _rights = value);
  set readUpTo(String? value) => _set(() => _readUpTo = value);
  set readUpToOf(Map<String?, String> value) =>
      _set(() => _readUpToOf = {...value});
  set unreadOf(Map<String, int> value) => _set(() => _unreadOf = {...value});
  set threads(Map<String, ThreadHistory> value) =>
      _set(() => _threads = {...value});
  set isMember(bool value) => _set(() => _isMember = value);

  /// People of whom nothing is shown.
  set ignored(Set<String> value) => _set(() => _ignored = {...value});

  /// The IDs of the pinned messages, the one pinned last at the end.
  set pins(List<String> value) => _set(
    () => _pins
      ..clear()
      ..addAll(value),
  );

  void _set(void Function() change) {
    change();
    _show();
  }

  void receive(Message message) =>
      _set(() => _messages = [message, ..._messages]);

  /// Somebody else has edited a message, or an own edit has arrived.
  void changeText(String id, String text, {DateTime? time}) => _set(() {
    final old = _stored(id)!;
    final at = time ?? DateTime.now();
    final next = _reworded(old, text);
    (_versions[old.key] ??= [
      MessageVersion(old.content, old.time, old.protection),
    ]).add(MessageVersion(next, at, old.protection));
    _replace(old, _with(old, content: next, edit: MessageEdit(at)));
  });

  /// Of a file only the caption changes.
  static MessageContent _reworded(Message m, String text) =>
      switch (m.content) {
        final AttachmentContent file => file.withCaption(text),
        _ => TextContent(text),
      };

  Message? _stored(String id) => _messages.where((m) => m.id == id).firstOrNull;

  void _replace(Message old, Message next) =>
      _messages = [for (final m in _messages) identical(m, old) ? next : m];

  static Message _with(
    Message m, {
    String? id,
    String? threadId,
    MessageContent? content,
    Delivery? delivery,
    MessageEdit? edit,
    List<Reaction>? reactions,
    List<PendingChange>? pending,
  }) => Message(
    id: id ?? m.id,
    key: m.key,
    senderId: m.senderId,
    senderName: m.senderName,
    isNameShared: m.isNameShared,
    time: m.time,
    content: content ?? m.content,
    protection: m.protection,
    delivery: delivery ?? m.delivery,
    replyTo: m.replyTo,
    threadId: threadId ?? m.threadId,
    edit: edit ?? m.edit,
    mentionsMe: m.mentionsMe,
    reactions: reactions ?? m.reactions,
    readBy: m.readBy,
    pending: pending ?? m.pending,
  );

  /// [m] as it is once somebody has deleted it.
  static Message deletedForTest(Message m) => _deleted(m, null);

  static Message _deleted(Message m, String? reason) => Message(
    id: m.id,
    key: m.key,
    senderId: m.senderId,
    senderName: m.senderName,
    isNameShared: m.isNameShared,
    time: m.time,
    content: RedactedContent(
      byId: anna,
      byName: person(anna).name,
      reason: reason,
    ),
    protection: Protection.unconfirmed,
    delivery: m.delivery,
    threadId: m.threadId,
    readBy: m.readBy,
    pending: m.pending,
  );

  static List<Reaction> _react(
    List<Reaction> before,
    String symbol, {
    required bool isMine,
  }) {
    final me = person(anna);
    final isThere = before.any((r) => r.symbol == symbol);
    return List.unmodifiable([
      for (final r in before)
        if (r.symbol != symbol)
          r
        else if (isMine || r.people.any((p) => p.id != anna))
          Reaction(symbol, [
            ...r.people.where((p) => p.id != anna),
            if (isMine) me,
          ], isMine: isMine),
      if (isMine && !isThere) Reaction(symbol, [me], isMine: true),
    ]);
  }

  /// [m] after [change].
  static Message _after(Message m, _Change change) => switch (change.kind) {
    ChangeKind.edit => _with(
      m,
      content: change.content ?? _reworded(m, change.text!),
      edit: MessageEdit(change.time),
    ),
    ChangeKind.vote => _with(
      m,
      content: (m.content as PollContent).withOwn(
        change.votes!,
        isSending: true,
      ),
    ),
    ChangeKind.reaction => _with(
      m,
      reactions: _react(m.reactions, change.text!, isMine: true),
    ),
    ChangeKind.takeBackReaction => _with(
      m,
      reactions: _react(m.reactions, change.text!, isMine: false),
    ),
    ChangeKind.delete => _deleted(m, change.text),
    ChangeKind.pin || ChangeKind.unpin => m,
  };

  Message _shown(Message stored) {
    final changed = _changed(stored);
    final content = changed.content;
    if (content is! PollContent) return changed;
    // Its end is a message of its own.
    final end = _messages
        .where(
          (m) =>
              m.isMine &&
              switch (m.content) {
                PollEndedContent(:final pollId) => pollId == stored.id,
                _ => false,
              },
        )
        .firstOrNull;
    return end == null || end.delivery == Delivery.failed
        ? changed
        : _with(
            changed,
            content: content.withEnd(isSent: end.delivery == Delivery.sent),
          );
  }

  Message _changed(Message stored) {
    final changes = _changes.where((c) => c.messageId == stored.id).toList();
    if (changes.isEmpty) return stored;
    var result = stored;
    for (final change in changes) {
      if (!change.hasFailed) result = _after(result, change);
    }
    return _with(result, pending: [for (final c in changes) c.shown]);
  }

  void _show() {
    if (_states.isClosed) return;
    final before = {for (final m in state.messages) m.key: m};
    final messages = [
      for (final m in _messages)
        if (!_ignored.contains(m.senderId))
          // The same object as long as nothing about it has changed.
          if (_shown(m) case final next)
            before[next.key] == next ? before[next.key]! : next,
    ];
    final next = state.next(
      messages: sameItems(messages, state.messages) ? null : messages,
      hasOlder: _older.isNotEmpty || endless != null,
      issues: _issues,
      typing: _typing,
      pins: _pinned(),
      rights: _isMember ? _rights : const ChatRights(),
      readUpTo: _readUpTo,
      readUpToOf: _readUpToOf,
      unreadOf: _unreadOf,
      threads: _threads,
      isMember: _isMember,
    );
    if (identical(next.messages, state.messages) &&
        next.hasOlder == state.hasOlder &&
        sameItems(next.issues, state.issues) &&
        sameItems(next.typing, state.typing) &&
        sameItems(next.pins, state.pins) &&
        next.rights == state.rights &&
        next.readUpTo == state.readUpTo &&
        sameEntries(next.readUpToOf, state.readUpToOf) &&
        sameEntries(next.unreadOf, state.unreadOf) &&
        sameEntries(next.threads, state.threads) &&
        next.isMember == state.isMember) {
      return;
    }
    state = next;
    _states.add(next);
  }

  /// [id] for a message that answers it, or as a pinned one.
  MessageReference reference(String id, {bool isFetched = true}) {
    final stored = _stored(id);
    final found = stored == null
        ? (isFetched ? elsewhere[id] : null)
        : _shown(stored);
    if (found == null) {
      return MessageReference(
        id,
        isFetched ? ReferenceState.missing : ReferenceState.notLoaded,
      );
    }
    return MessageReference(
      id,
      ReferenceState.found,
      Message(
        id: found.id,
        key: found.key,
        senderId: found.senderId,
        senderName: found.senderName,
        isNameShared: found.isNameShared,
        time: found.time,
        content: found.content,
        protection: found.protection,
        delivery: found.delivery,
        threadId: found.threadId,
        edit: found.edit,
        mentionsMe: found.mentionsMe,
      ),
    );
  }

  List<Pin> _pinned() {
    final pinned = <String, PendingChange?>{for (final id in _pins) id: null};
    for (final change in _changes.where((c) => c.isPin)) {
      change.kind == ChangeKind.unpin && !change.hasFailed
          ? pinned.remove(change.messageId)
          : pinned[change.messageId] = change.shown;
    }
    return [
      for (final (i, MapEntry(:key, :value)) in pinned.entries.indexed)
        Pin(
          reference(key, isFetched: _loadsPins || i == pinned.length - 1),
          pending: value,
        ),
    ];
  }

  /// Gives the server's answer to everything that is on its way.
  void _settle() {
    if (_answer == FakeAnswer.waits) return;
    final isAccepted = _answer == FakeAnswer.accepts;
    for (final m in [..._messages]) {
      if (m.delivery != Delivery.sending) continue;
      final next = _with(
        m,
        // It gets its final ID from the server.
        id: isAccepted ? newId('m') : null,
        delivery: isAccepted ? Delivery.sent : Delivery.failed,
      );
      _replace(m, next);
      if (_readUpTo == m.id) _readUpTo = next.id;
      _rename(m.id, next.id);
    }
    for (final change in [..._changes]) {
      if (change.hasFailed) continue;
      if (!isAccepted) {
        change.hasFailed = true;
        continue;
      }
      _changes.remove(change);
      final old = _stored(change.messageId);
      // A test has taken the message away meanwhile.
      if (old == null && !change.isPin) continue;
      switch (change.kind) {
        case ChangeKind.pin:
          _pins
            ..remove(change.messageId)
            ..add(change.messageId);
        case ChangeKind.unpin:
          _pins.remove(change.messageId);
        case ChangeKind.edit when change.content != null:
          _replace(old!, _after(old, change));
        case ChangeKind.edit:
          changeText(change.messageId, change.text!, time: change.time);
        case ChangeKind.vote:
          final poll = old!.content as PollContent;
          _replace(old, _with(old, content: poll.withOwn(change.votes!)));
        case ChangeKind.delete:
          _versions.remove(old!.key);
          _replace(old, _after(old, change));
        case ChangeKind.reaction || ChangeKind.takeBackReaction:
          _replace(old!, _after(old, change));
      }
    }
  }

  /// Changes of a message that was not sent follow it.
  void _rename(String from, String to) {
    for (final change in _changes) {
      if (change.messageId == from) change.messageId = to;
    }
    // Answers that wait below their first message follow it.
    _messages = [
      for (final m in _messages)
        m.threadId == from ? _with(m, threadId: to) : m,
    ];
  }

  void _add(
    ChangeKind kind,
    String messageId, [
    String? text,
    MessageContent? content,
    Set<String>? votes,
  ]) {
    _changes.add(_Change(kind, messageId, text, content)..votes = votes);
    _settle();
    _show();
  }

  void _requireOpen() {
    if (closes > 0 || _states.isClosed) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  void _requireKnownIdentities() {
    if (_issues.any((i) => i.problem == RecipientProblem.identityChanged)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
  }

  /// A message that something can be done with, as it shows now.
  Message _present(String id, [bool Function(Message)? isAllowed]) {
    final found = state.messages.where((m) => m.id == id).firstOrNull;
    if (found == null || found.content is RedactedContent) {
      throw const AccountException(AccountFailure.refused);
    }
    if (isAllowed != null && !isAllowed(found)) {
      throw const AccountException(AccountFailure.refused);
    }
    return found;
  }

  @override
  Future<void> loadOlder() async {
    await call('loadOlder');
    _set(() {
      _messages = [..._messages, ..._older, ...?endless?.call()];
      _older = [];
    });
  }

  /// Older messages that [loadUntil] finds on the device, newest first. A real
  /// timeline gives them to [loadOlder] as well; here that has its own list.
  List<Message> stored = [];

  @override
  Future<bool> loadUntil(String messageId, {bool Function()? isStopped}) async {
    // It only reads what is here, so no server can fail.
    calls.add('loadUntil $messageId');
    await delay;
    if (_stored(messageId) != null) return true;
    final end = stored.indexWhere((m) => m.id == messageId) + 1;
    if (end == 0 || (isStopped?.call() ?? false)) return false;
    _set(() => _messages = [..._messages, ...stored.take(end)]);
    stored = [...stored.skip(end)];
    return true;
  }

  /// The message that something new answers, if it may be sent there.
  Message? _requireSendable(SendTarget target) {
    _requireOpen();
    _requireKnownIdentities();
    require(state.rights.canSend);
    require(target.threadId == null || state.rights.sendsThreads);
    if (target.replyTo == null) return null;
    final answered = _present(target.replyTo!);
    final threadId = target.threadId;
    if (threadId != null &&
        answered.threadId != threadId &&
        answered.id != threadId) {
      // It would stand in one lane and speak to another.
      throw const AccountException(AccountFailure.refused);
    }
    return answered;
  }

  /// [target] as it stands in [calls].
  static String toldOf(SendTarget target) => [
    if (target.replyTo case final id?) ' > $id',
    if (target.threadId case final id?) ' in $id',
  ].join();

  /// What was sent with [sendNew], in this order.
  final sentNew = <NewContent>[];

  /// The pictures of the stickers among them.
  final sentStickers = <Uint8List>[];

  @override
  Future<void> sendNew(
    NewContent content, {
    SendTarget target = SendTarget.main,
  }) async {
    final answered = _requireSendable(target);
    await storing;
    await call('sendNew ${content.runtimeType}${toldOf(target)}');
    require(content is! NewSticker || content.picture.isCleaned);
    require(content is! NewSticker || state.rights.canSendStickers);
    sentNew.add(content);
    final own = message(
      '',
      content: switch (content) {
        NewPlace(:final point) => PlaceContent(point: point),
        final NewPoll poll => pollOf(poll),
        NewSticker(:final name, :final picture) => StickerContent(
          name: name,
          picture: AttachmentContent(
            kind: AttachmentKind.picture,
            name: '',
            size: picture.size,
            width: picture.width,
            height: picture.height,
          ),
        ),
      },
      sender: anna,
      delivery: Delivery.sending,
      replyTo: answered == null ? null : reference(answered.id),
      threadId: target.threadId,
    );
    if (content case NewSticker(:final picture)) {
      final bytes = BytesBuilder();
      await picture.bytes.forEach(bytes.add);
      final file = FakeFile(bytes.takeBytes(), kind: AttachmentKind.picture);
      sentStickers.add(file.bytes);
      attachments.add(own, AttachmentPart.full, file, isHere: true);
    }
    receive(own);
    _settle();
    _show();
  }

  /// Storing a message waits for this.
  Future<void> storing = Future.value();

  @override
  Future<void> send(String text, {SendTarget target = SendTarget.main}) async {
    final answered = _requireSendable(target);
    await storing;
    await call('send $text${toldOf(target)}');
    receive(
      message(
        text,
        sender: anna,
        delivery: Delivery.sending,
        replyTo: answered == null ? null : reference(answered.id),
        threadId: target.threadId,
      ),
    );
    _settle();
    _show();
  }

  @override
  Future<void> edit(String messageId, String text) async {
    _requireOpen();
    _requireKnownIdentities();
    final now = _present(messageId, state.canEdit);
    if (text.trim().isEmpty) {
      throw const AccountException(AccountFailure.refused);
    }
    await call('edit $messageId $text');
    if (now.delivery == Delivery.failed) {
      // Nobody has the first text.
      final old = _stored(messageId)!;
      _replace(
        old,
        _with(old, content: _reworded(old, text), delivery: Delivery.sending),
      );
      _settle();
      return _show();
    }
    _changes.removeWhere(
      (c) => c.messageId == messageId && c.kind == ChangeKind.edit,
    );
    if (_stored(messageId)!.content == TextContent(text)) return _show();
    _add(ChangeKind.edit, messageId, text);
  }

  @override
  List<MessageVersion> versionsOf(String messageId) {
    final stored = _stored(messageId);
    if (stored == null || stored.content is RedactedContent) return const [];
    return [
      ...?_versions[stored.key],
      if (!_versions.containsKey(stored.key))
        MessageVersion(stored.content, stored.time, stored.protection),
      for (final c in _changes)
        if (c.messageId == messageId &&
            c.kind == ChangeKind.edit &&
            !c.hasFailed)
          MessageVersion(TextContent(c.text!), c.time, stored.protection),
    ];
  }

  @override
  Future<void> delete(String messageId, {String? reason}) async {
    _requireOpen();
    // Older ones are stored on the device and can be deleted as well.
    final older = _older.where((m) => m.id == messageId).firstOrNull;
    if (older != null) {
      if (!state.canDelete(older)) {
        throw const AccountException(AccountFailure.refused);
      }
      await call('delete $messageId $reason');
      return _set(
        () => _older = [
          for (final m in _older) m.id == messageId ? _deleted(m, reason) : m,
        ],
      );
    }
    final now = _present(messageId, state.canDelete);
    await call('delete $messageId $reason');
    _changes.removeWhere((c) => c.messageId == messageId && !c.isPin);
    if (now.isMine && now.delivery != Delivery.sent) {
      return _set(() => _messages.removeWhere((m) => m.id == messageId));
    }
    _add(ChangeKind.delete, messageId, reason);
  }

  static final _letters = RegExp(r'[\p{L}\s]', unicode: true);

  @override
  Future<void> react(String messageId, String symbol) async {
    _requireOpen();
    _requireKnownIdentities();
    final now = _present(messageId, state.canReact);
    if (symbol.isEmpty || symbol.contains(_letters)) {
      throw const AccountException(AccountFailure.refused);
    }
    await call('react $messageId $symbol');
    if (now.reactions.any((r) => r.symbol == symbol && r.isMine)) return;
    // Also one that failed, or that was being taken back.
    final hadOne = _removeReactions(messageId, symbol);
    if (hadOne && _hasReaction(messageId, symbol)) return _show();
    _add(ChangeKind.reaction, messageId, symbol);
  }

  @override
  Future<void> takeBackReaction(String messageId, String symbol) async {
    _requireOpen();
    _present(messageId);
    await call('takeBackReaction $messageId $symbol');
    _removeReactions(messageId, symbol);
    if (!_hasReaction(messageId, symbol)) return _show();
    _add(ChangeKind.takeBackReaction, messageId, symbol);
  }

  Future<void> vote(String id, Set<String> chosen) async {
    _requireOpen();
    _requireKnownIdentities();
    _present(id, state.canVote);
    await call('vote $id ${([...chosen]..sort()).join()}');
    _changes.removeWhere((c) => c.messageId == id && c.kind == ChangeKind.vote);
    _add(ChangeKind.vote, id, null, null, chosen);
  }

  Future<void> endPoll(String id) async {
    _requireOpen();
    _requireKnownIdentities();
    final poll = _present(id, state.canEndPoll).content as PollContent;
    await call('end $id');
    receive(
      message(
        '',
        sender: anna,
        delivery: Delivery.sending,
        content: PollEndedContent(
          pollId: id,
          question: poll.question,
          isConfirmed: true,
        ),
      ),
    );
    _settle();
    _show();
  }

  Future<void> changePoll(String id, NewPoll poll) async {
    _requireOpen();
    _requireKnownIdentities();
    _present(id, state.canChangePoll);
    await call('change $id');
    _add(ChangeKind.edit, id, poll.question, pollOf(poll));
  }

  bool _hasReaction(String id, String symbol) =>
      _stored(id)!.reactions.any((r) => r.symbol == symbol && r.isMine);

  bool _removeReactions(String id, String symbol) {
    final count = _changes.length;
    _changes.removeWhere(
      (c) =>
          c.messageId == id &&
          c.text == symbol &&
          (c.kind == ChangeKind.reaction ||
              c.kind == ChangeKind.takeBackReaction),
    );
    return _changes.length < count;
  }

  @override
  Future<void> pin(String messageId) async {
    _requireOpen();
    _present(messageId, state.canPin);
    await call('pin $messageId');
    _changePin(ChangeKind.pin, messageId);
  }

  @override
  Future<void> unpin(String messageId) async {
    _requireOpen();
    if (!state.rights.canPin) {
      throw const AccountException(AccountFailure.refused);
    }
    await call('unpin $messageId');
    _changePin(ChangeKind.unpin, messageId);
  }

  void _changePin(ChangeKind kind, String messageId) {
    _changes.removeWhere((c) => c.messageId == messageId && c.isPin);
    if (_pins.contains(messageId) == (kind == ChangeKind.pin)) return _show();
    _add(kind, messageId);
  }

  @override
  Future<void> report(String messageId, {String? reason}) async {
    _requireOpen();
    final found = state.messages.where((m) => m.id == messageId).firstOrNull;
    if (found == null || !state.canReport(found)) {
      throw const AccountException(AccountFailure.refused);
    }
    await call('report $messageId $reason');
  }

  @override
  Future<void> loadPins() async {
    _requireOpen();
    await call('loadPins');
    _set(() => _loadsPins = true);
  }

  /// What the others were told. Not among [calls], because it comes with every
  /// letter.
  final typingTold = <bool>[];

  @override
  Future<void> setTyping(bool isTyping) async => typingTold.add(isTyping);

  @override
  Future<void> retry(String id) async {
    await call('retry $id');
    final change = _changes.where((c) => c.id == id).firstOrNull;
    final failed = _stored(id);
    if (change != null) {
      change.hasFailed = false;
    } else if (failed?.delivery == Delivery.failed) {
      _requireKnownIdentities();
      _replace(failed!, _with(failed, delivery: Delivery.sending));
    } else {
      return;
    }
    _settle();
    _show();
  }

  @override
  Future<void> cancel(String id) async {
    await call('cancel $id');
    _set(() {
      _changes.removeWhere((c) => c.id == id);
      final unsent = _stored(id);
      if (unsent == null || !unsent.isMine) return;
      if (unsent.delivery == Delivery.sent) return;
      _changes.removeWhere((c) => c.messageId == id);
      _messages.removeWhere((m) => m.id == id);
    });
  }

  /// Can be opened again.
  @override
  Future<void> close() async => closes++;

  /// For good, because the user has left the chat.
  Future<void> end() async {
    isMember = false;
    closes++;
    await _states.close();
  }
}
