// SPDX-License-Identifier: AGPL-3.0-or-later
import 'account.dart';
import 'attachment.dart';
import 'message.dart';
import 'message_change.dart';
import 'send_target.dart';
import 'values.dart';

enum RecipientProblem {
  /// The identity is not the known one. Nothing is sent to the chat until it
  /// is confirmed.
  identityChanged,

  /// No device with keys: this person cannot read encrypted messages.
  noKeys,

  /// Devices this person has not confirmed. These get no message keys.
  unconfirmedDevices,
}

/// Why somebody in an encrypted chat cannot read what is sent now.
final class RecipientIssue {
  const RecipientIssue(this.userId, this.problem, {this.name, this.identity});

  final String userId;

  /// What this person calls themselves.
  final String? name;
  final RecipientProblem problem;

  /// The new identity key with [RecipientProblem.identityChanged].
  final String? identity;

  @override
  bool operator ==(Object other) =>
      other is RecipientIssue &&
      other.userId == userId &&
      other.name == name &&
      other.problem == problem &&
      other.identity == identity;

  @override
  int get hashCode => Object.hash(userId, problem, identity);
}

/// What the user may do in a chat now. Nothing once they have left it or were
/// removed. After coming back the timeline has to be opened again.
final class ChatRights {
  const ChatRights({
    this.canSend = false,
    this.canSendStickers = false,
    this.canReact = false,
    this.canDeleteOwn = false,
    this.canDeleteOthers = false,
    this.canPin = false,
    this.canStartThread = false,
    this.sendsThreads = false,
    this.canStartPoll = false,
    this.canVote = false,
    this.canEndPoll = false,
  });

  final bool canSend;

  /// A chat can allow messages without stickers. Not if it is encrypted: then
  /// its server cannot tell them apart.
  final bool canSendStickers;
  final bool canReact;
  final bool canDeleteOwn;
  final bool canDeleteOthers;
  final bool canPin;

  /// Whether a message of the main lane can become the first one of a thread.
  final bool canStartThread;

  /// Whether a new message can stand in a thread that is there. Otherwise
  /// sending with [SendTarget.threadId] is refused.
  final bool sendsThreads;

  final bool canStartPoll;
  final bool canVote;

  /// Whether the end of a poll would be accepted. Whose poll somebody may end
  /// is said by [TimelineState.canEndPoll].
  final bool canEndPoll;

  @override
  bool operator ==(Object other) =>
      other is ChatRights &&
      other.canSend == canSend &&
      other.canSendStickers == canSendStickers &&
      other.canReact == canReact &&
      other.canDeleteOwn == canDeleteOwn &&
      other.canDeleteOthers == canDeleteOthers &&
      other.canPin == canPin &&
      other.canStartThread == canStartThread &&
      other.sendsThreads == sendsThreads &&
      other.canStartPoll == canStartPoll &&
      other.canVote == canVote &&
      other.canEndPoll == canEndPoll;

  @override
  int get hashCode => Object.hash(
    canSend,
    canSendStickers,
    canReact,
    canDeleteOwn,
    canDeleteOthers,
    canPin,
    canStartThread,
    sendsThreads,
    canStartPoll,
    canVote,
    canEndPoll,
  );
}

/// A pinned message.
final class Pin {
  const Pin(this.message, {this.pending});

  final MessageReference message;

  /// Pinning or taking it off, if the server has not accepted that yet.
  final PendingChange? pending;

  @override
  bool operator ==(Object other) =>
      other is Pin && other.message == message && other.pending == pending;

  @override
  int get hashCode => Object.hash(message, pending);
}

/// A thread, read on its own because the chat is not loaded that far.
final class ThreadHistory {
  ThreadHistory({
    required this.rootId,
    required this.root,
    required List<Message> messages,
    required this.hasOlder,
  }) : messages = List.unmodifiable(messages);

  final String rootId;

  /// Null if it is gone, or the user may not see it.
  final Message? root;

  /// Newest first.
  final List<Message> messages;
  final bool hasOlder;

  @override
  bool operator ==(Object other) =>
      other is ThreadHistory &&
      other.rootId == rootId &&
      other.root == root &&
      other.hasOlder == hasOlder &&
      sameItems(other.messages, messages);

  @override
  int get hashCode => Object.hash(rootId, root, hasOlder, messages.length);
}

final class TimelineState {
  TimelineState({
    required List<Message> messages,
    required this.hasOlder,
    required List<RecipientIssue> issues,
    List<MessageChange> changes = const [],
    List<Person> typing = const [],
    List<Pin> pins = const [],
    this.rights = const ChatRights(),
    this.readUpTo,
    Map<String?, String> readUpToOf = const {},
    Map<String?, int> unreadOf = const {},
    Map<String, ThreadHistory> threads = const {},
    this.isMember = true,
  }) : messages = List.unmodifiable(messages),
       issues = List.unmodifiable(issues),
       changes = List.unmodifiable(changes),
       typing = List.unmodifiable(typing),
       pins = List.unmodifiable(pins),
       readUpToOf = Map.unmodifiable(readUpToOf),
       unreadOf = Map.unmodifiable(unreadOf),
       threads = Map.unmodifiable(threads);

  TimelineState._next(
    TimelineState before, {
    required List<Message>? messages,
    required this.hasOlder,
    required List<RecipientIssue> issues,
    required List<Person> typing,
    required List<Pin> pins,
    required this.rights,
    required this.readUpTo,
    required Map<String?, String> readUpToOf,
    required Map<String?, int> unreadOf,
    required Map<String, ThreadHistory> threads,
    required this.isMember,
  }) : messages = messages == null
           ? before.messages
           : List.unmodifiable(messages),
       changes = messages == null
           ? const []
           : List.unmodifiable(changesBetween(before.messages, messages)),
       issues = List.unmodifiable(issues),
       typing = List.unmodifiable(typing),
       pins = List.unmodifiable(pins),
       readUpToOf = Map.unmodifiable(readUpToOf),
       unreadOf = Map.unmodifiable(unreadOf),
       threads = Map.unmodifiable(threads);

  /// Newest first. The same list as before if no message changed, and in a new
  /// list the same objects for all messages that did not.
  final List<Message> messages;

  /// The steps from the messages of the state before to these.
  final List<MessageChange> changes;
  final bool hasOlder;
  final List<RecipientIssue> issues;

  /// Others who are writing now.
  final List<Person> typing;

  /// The one pinned last comes last.
  final List<Pin> pins;
  final ChatRights rights;

  /// The newest message up to which none of [messages] is unread in any lane,
  /// on any device. Null if it is not among them. Further up a thread can still
  /// have some: only [unreadOf] tells.
  final String? readUpTo;

  /// The last read message of each lane that was read on its own, by
  /// [Message.threadId]. Null is the main lane. So a message is read if it lies
  /// at or before [readUpTo] or the one of its lane.
  final Map<String?, String> readUpToOf;

  /// Unread messages of others by [Message.threadId], only where there are
  /// some. Null is the main lane. Also of those that are not among [messages]
  /// yet, as far as they were looked for on this device: some can be missing in
  /// a chat with very many.
  final Map<String?, int> unreadOf;

  /// Threads that were loaded on their own, by their first message. Theirs are
  /// not among [messages].
  final Map<String, ThreadHistory> threads;

  /// False once the user has left the chat or was put out of it. Who did it is
  /// in `ChatDirectory.entries`.
  final bool isMember;

  /// The state that follows this one. Without [messages] none has changed. What
  /// else is left out is empty, not as before.
  TimelineState next({
    List<Message>? messages,
    required bool hasOlder,
    required List<RecipientIssue> issues,
    required List<Person> typing,
    required List<Pin> pins,
    required ChatRights rights,
    required String? readUpTo,
    Map<String?, String> readUpToOf = const {},
    Map<String?, int> unreadOf = const {},
    Map<String, ThreadHistory> threads = const {},
    bool isMember = true,
  }) => TimelineState._next(
    this,
    messages: messages,
    hasOlder: hasOlder,
    issues: issues,
    typing: typing,
    pins: pins,
    rights: rights,
    readUpTo: readUpTo,
    readUpToOf: readUpToOf,
    unreadOf: unreadOf,
    threads: threads,
    isMember: isMember,
  );

  bool canReply(Message message) =>
      rights.canSend && message.content is! RedactedContent;

  /// Whether an answer to [message] can go into its thread, or begin one there.
  /// The end of a poll belongs to the poll: the server refuses a thread on what
  /// belongs to something else.
  bool canReplyInThread(Message message) =>
      canReply(message) &&
      (message.threadId != null
          ? rights.sendsThreads
          : rights.canStartThread && message.content is! PollEndedContent);

  bool canEdit(Message message) =>
      rights.canSend &&
      message.isMine &&
      switch (message.content) {
        TextContent() || AttachmentContent() => true,
        _ => false,
      };

  /// Whether the poll [message] is open, and here in a way that a vote can name.
  static bool _isOpenPoll(Message message) => switch (message.content) {
    PollContent(:final tally?) =>
      !tally.isEnded &&
          !tally.isEnding &&
          message.delivery != Delivery.failed &&
          !message.pending.any(
            (c) =>
                c.kind == ChangeKind.delete && c.delivery == Delivery.sending,
          ),
    _ => false,
  };

  /// Whether the user can choose in the poll [message], or take the vote back.
  bool canVote(Message message) => rights.canVote && _isOpenPoll(message);

  /// Whether the user can end the poll [message]: their own, or as somebody who
  /// may delete the messages of others.
  bool canEndPoll(Message message) =>
      rights.canEndPoll &&
      (message.isMine || rights.canDeleteOthers) &&
      _isOpenPoll(message);

  /// Whether the user may change the poll [message]. Votes can still stand
  /// against it, see [ChatPolls.changeBarrier]. This says nothing of them, or a
  /// hidden poll would tell that somebody has voted.
  bool canChangePoll(Message message) =>
      rights.canStartPoll &&
      message.isMine &&
      (_isOpenPoll(message) ||
          message.content is PollContent &&
              message.delivery == Delivery.failed);

  bool canReact(Message message) =>
      rights.canReact && message.content is! RedactedContent;

  bool canPin(Message message) =>
      rights.canPin &&
      message.content is! RedactedContent &&
      (message.delivery ?? Delivery.sent) == Delivery.sent;

  /// Messages of others that the server has, also deleted ones.
  bool canReport(Message message) => !message.isMine;

  bool canDelete(Message message) =>
      message.content is! RedactedContent &&
      (message.isMine ? rights.canDeleteOwn : rights.canDeleteOthers);
}

/// Why a poll stays as it is, although its author wants to change it.
enum PollBarrier {
  /// Somebody has voted. What was a yes could become a no.
  voted,
  ended,

  /// Votes may be missing here.
  unknown,
}

/// The polls of one chat. Their results are in [PollContent.tally], and a new
/// one starts with [ChatTimeline.sendNew].
///
/// As with every message, what is done is stored first, also while offline.
abstract interface class ChatPolls {
  /// Chooses exactly these answers. None takes the vote back.
  ///
  /// It shows at once as [PollTally.isOwnSending], and leaves once nothing more
  /// was chosen for a second, or when the conversation is closed: whoever looks
  /// for their answer sends one vote and not five. If the program ends before, it
  /// leaves at the next start. Completes when it is an event, or when another
  /// choice has taken its place. Refused if the words of the poll have changed
  /// meanwhile.
  Future<void> vote(String pollId, Set<String> optionIds);

  /// Ends a poll for everybody. That cannot be taken back once it is sent.
  Future<void> end(String pollId);

  /// Null if the poll can still be changed.
  PollBarrier? changeBarrier(String pollId);

  /// Gives an own poll other words. Refused where [changeBarrier] says why. A
  /// vote can come first on the way: then everybody keeps the version before.
  Future<void> edit(String pollId, NewPoll poll);

  /// The people whose votes count now, by their ID and with their names, which
  /// may have to be read first.
  Future<Map<String, Person>> votersOf(String pollId);

  /// Asks the server for all votes of a poll that somebody looks at, and tries
  /// again by itself until they are here. [PollTally.votes] says how far it is.
  void loadVotes(String pollId);
}

/// The open messages of one chat.
///
/// What is done with a message is stored first, also while offline, and shows
/// as [Message.pending] or as the delivery of a new message until the server
/// has accepted it. It fails with [AccountFailure.refused] if the user may not
/// do it or the message is not one it can be done with.
abstract interface class ChatTimeline {
  TimelineState get state;

  /// Only when something has changed. Ends when the timeline or its account is
  /// closed.
  Stream<TimelineState> get states;

  Future<void> loadOlder();

  /// Loads what is stored here up to [messageId] and shows it at once. No
  /// server is asked. False if the message is not here in one piece with now,
  /// or once [isStopped] says so; what was loaded stays.
  Future<bool> loadUntil(String messageId, {bool Function()? isStopped});

  /// The files of this chat, and how new ones are sent.
  ChatAttachments get attachments;

  ChatPolls get polls;

  /// Completes once [text] is stored; its delivery shows in [states].
  Future<void> send(String text, {SendTarget target = SendTarget.main});

  /// The same for everything that is neither text nor file.
  Future<void> sendNew(
    NewContent content, {
    SendTarget target = SendTarget.main,
  });

  /// Gives an own message a new text, or an attachment a new caption, which can
  /// be empty. The file itself stays. A second change replaces the first one if
  /// that was not sent.
  Future<void> edit(String messageId, String text);

  /// All versions of an edited message, the first one first.
  List<MessageVersion> versionsOf(String messageId);

  /// Deletes a message and its earlier versions for everybody. Others may keep
  /// copies. One that is not sent yet is taken back like with [cancel]. The
  /// message need not be loaded, as long as it is stored on this device.
  ///
  /// The [reason] is not encrypted.
  Future<void> delete(String messageId, {String? reason});

  /// Adds an emoji to a message. It is not encrypted, so only a single symbol
  /// is accepted and no text.
  Future<void> react(String messageId, String symbol);

  Future<void> takeBackReaction(String messageId, String symbol);

  Future<void> pin(String messageId);
  Future<void> unpin(String messageId);

  /// Points out a message of somebody else to whoever runs the user's server.
  /// They see the [reason], who wrote it and when, but cannot read it if it is
  /// encrypted. Needs a connection.
  Future<void> report(String messageId, {String? reason});

  /// Fetches the pinned messages that are not here. The one pinned last comes
  /// by itself.
  Future<void> loadPins();

  /// Tells the others that the user is writing. It can be called for every
  /// letter, ends by itself after a while and with [send], and is lost while
  /// offline.
  Future<void> setTyping(bool isTyping);

  /// Sends a failed message again, or does a failed [PendingChange] again.
  Future<void> retry(String id);

  /// Takes back a message that is not sent, or a [PendingChange]. If the server
  /// got a message in the same moment, it stays and shows as sent.
  Future<void> cancel(String id);

  Future<void> close();
}
