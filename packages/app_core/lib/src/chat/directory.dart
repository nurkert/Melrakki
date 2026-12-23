// SPDX-License-Identifier: AGPL-3.0-or-later
import 'account.dart';
import 'chat_link.dart';
import 'chat_settings.dart';
import 'message.dart';
import 'values.dart';

/// Somebody the server knows, or whose ID was entered in full.
final class FoundPerson {
  const FoundPerson(this.person, {this.isConfirmed = true});

  final Person person;

  /// False if no server confirmed that this ID exists. It may be mistyped, or
  /// its server says nothing about its people.
  final bool isConfirmed;

  @override
  bool operator ==(Object other) =>
      other is FoundPerson &&
      other.person == person &&
      other.isConfirmed == isConfirmed;

  @override
  int get hashCode => Object.hash(person, isConfirmed);
}

/// Somebody wants the user in a chat. All texts are the words of a stranger,
/// and nothing they point to was loaded.
final class Invitation {
  const Invitation({
    required this.chatId,
    required this.inviter,
    required this.name,
    required this.topic,
    required this.isDirect,
    required this.isEncrypted,
    this.isSpace = false,
    this.wasAskedFor = false,
  });

  final String chatId;

  /// Only [Person.id] tells who it is. The name is free to choose.
  final Person inviter;
  final String? name;
  final String? topic;
  final bool isDirect;

  /// As the invitation says. Whether it is true shows after joining.
  final bool isEncrypted;

  /// A collection of chats instead of a chat.
  final bool isSpace;

  /// The answer to [ChatDirectory.askToJoin].
  final bool wasAskedFor;

  @override
  bool operator ==(Object other) =>
      other is Invitation &&
      other.chatId == chatId &&
      other.inviter == inviter &&
      other.name == name &&
      other.topic == topic &&
      other.isDirect == isDirect &&
      other.isEncrypted == isEncrypted &&
      other.isSpace == isSpace &&
      other.wasAskedFor == wasAskedFor;

  @override
  int get hashCode => Object.hash(chatId, inviter, name);
}

/// The user has asked to join a chat and has no answer yet.
final class JoinRequest {
  const JoinRequest(this.chatId, {this.name});

  final String chatId;
  final String? name;

  @override
  bool operator ==(Object other) =>
      other is JoinRequest && other.chatId == chatId && other.name == name;

  @override
  int get hashCode => Object.hash(chatId, name);
}

enum EndingKind {
  /// Out of the chat. A new invitation or an open door leads back in.
  removed,
  banned,

  /// The answer to [ChatDirectory.askToJoin] was no.
  refused,
}

/// Somebody has put the user out of a chat or did not let them in. The chat
/// and its draft are gone. Stays until [ChatDirectory.dismissEnding] or until
/// the user is in the chat again.
final class ChatEnding {
  const ChatEnding({
    required this.chatId,
    required this.kind,
    required this.name,
    required this.by,
    required this.reason,
    required this.time,
  });

  final String chatId;
  final EndingKind kind;

  /// What the chat was called in the list.
  final String? name;
  final Person by;

  /// Their words, not encrypted.
  final String? reason;
  final DateTime time;

  @override
  bool operator ==(Object other) =>
      other is ChatEnding &&
      other.chatId == chatId &&
      other.kind == kind &&
      other.name == name &&
      other.by == by &&
      other.reason == reason &&
      other.time == time;

  @override
  int get hashCode => Object.hash(chatId, kind, time);
}

/// How the user can get into a chat now.
enum ChatEntry {
  /// [ChatDirectory.join] works.
  open,

  /// Only [ChatDirectory.askToJoin] works.
  ask,

  /// Asked already, see [ChatDirectory.requests].
  asked,

  /// There is an invitation to accept.
  invited,

  /// In it already.
  member,

  /// Somebody inside has to invite the user.
  invitationNeeded,

  banned,

  /// The server does not say. Joining can be tried.
  unknown,
}

/// What a server tells about a chat before joining. Nothing it points to was
/// loaded.
final class ChatPreview {
  const ChatPreview({
    required this.link,
    required this.entry,
    this.chatId,
    this.name,
    this.topic,
    this.address,
    this.memberCount,
    this.isEncrypted,
    this.isReadableByEverybody,
    this.isSpace = false,
  });

  /// For [ChatDirectory.join] and [ChatDirectory.askToJoin].
  final RoomLink link;
  final ChatEntry entry;

  /// Null if the server knows the chat only by its address.
  final String? chatId;
  final String? name;
  final String? topic;

  /// The address the chat itself names. It can be another one than in [link].
  final String? address;
  final int? memberCount;

  /// Null if the server does not say.
  final bool? isEncrypted;

  /// Whether people outside can read the messages too.
  final bool? isReadableByEverybody;
  final bool isSpace;
}

/// A chat for several people. A public one is made with [NewGroup.public],
/// because its encryption is a question for the user.
final class NewGroup {
  /// Only for invited people. With [canAsk] others can ask to join.
  ///
  /// [isEncrypted] is false only if the user said so: the servers can read it
  /// then. It can be turned on later, but never off again.
  const NewGroup({
    required this.name,
    this.topic,
    this.people = const [],
    bool canAsk = false,
    this.history = ChatHistory.sinceInvited,
    this.isEncrypted = true,
  }) : access = canAsk ? ChatAccess.askOrInvited : ChatAccess.invited,
       address = null;

  /// Everybody can join. Encryption protects little there, and people who
  /// join later cannot read what was written before.
  const NewGroup.public({
    required this.name,
    required this.isEncrypted,
    this.topic,
    this.people = const [],
    this.history = ChatHistory.everything,
    this.address,
  }) : access = ChatAccess.everybody;

  final String name;
  final String? topic;

  /// IDs of the people to invite.
  final List<String> people;
  final ChatAccess access;
  final ChatHistory history;
  final bool isEncrypted;

  /// The first part of its address, such as `garden` for
  /// `#garden:example.org`.
  final String? address;
}

final class CreatedGroup {
  CreatedGroup(this.chatId, Map<String, AccountException> notInvited)
    : notInvited = Map.unmodifiable(notInvited);

  final String chatId;

  /// The people who could not be invited, and why. The chat exists without
  /// them.
  final Map<String, AccountException> notInvited;
}

/// The invitations and requests that wait for an answer, and what others have
/// ended.
final class Entries {
  Entries({
    List<Invitation> invitations = const [],
    List<JoinRequest> requests = const [],
    List<ChatEnding> endings = const [],
  }) : invitations = List.unmodifiable(invitations),
       requests = List.unmodifiable(requests),
       endings = List.unmodifiable(endings);

  final List<Invitation> invitations;
  final List<JoinRequest> requests;

  /// The oldest first.
  final List<ChatEnding> endings;

  @override
  bool operator ==(Object other) =>
      other is Entries &&
      sameItems(other.invitations, invitations) &&
      sameItems(other.requests, requests) &&
      sameItems(other.endings, endings);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(invitations),
    Object.hashAll(requests),
    Object.hashAll(endings),
  );
}

/// Finds people and chats, and the ways into them. All of it is asked of the
/// server of the account, which may ask others. Except for [readLink] and
/// [writeLink] it needs a connection: nothing is kept for later.
abstract interface class ChatDirectory {
  Entries get entries;
  Stream<Entries> get entryUpdates;

  /// People by their name on the user's server. A full ID or a link to a
  /// person gives that person first, also from another server.
  Future<List<FoundPerson>> findPeople(String text);

  /// The chat with one person. An existing one is taken if it is encrypted and
  /// nobody else is in it, then an invitation to such a chat from that person.
  /// If that turns out to be another kind of chat it is left again. Otherwise
  /// a new one is created. Returns its ID.
  Future<String> startChat(String userId);

  /// Creates a chat for several people and returns when it can be used. Fails
  /// before anything is created if an ID or the address cannot be one.
  Future<CreatedGroup> createGroup(NewGroup group);

  /// Reads a Matrix link, or an ID or address typed by itself. Null for
  /// everything else, also for a link with something odd in it.
  ChatLink? readLink(String text);

  Uri writeLink(ChatLink link, {LinkForm form = LinkForm.web});

  /// A link to a chat of the user, or to a message in it.
  Future<RoomLink> linkTo(String chatId, {String? messageId});

  /// Asks what a chat is. The servers in the link may be asked for it, so it
  /// needs a tap of the user first.
  Future<ChatPreview> preview(RoomLink link);

  /// Joins and returns the ID of the chat. With a slow connection it can come
  /// before the chat is in the list.
  Future<String> join(RoomLink link);

  /// Asks the people inside to let the user in. The [reason] is not encrypted.
  Future<void> askToJoin(RoomLink link, {String? reason});

  /// Takes back [askToJoin].
  Future<void> withdraw(String chatId);

  /// Joins the chat of an invitation and returns its ID.
  Future<String> accept(String chatId);

  /// With [ignoreInviter] nothing more of that person arrives, see
  /// [ChatAccount.ignore].
  Future<void> decline(String chatId, {bool ignoreInviter = false});

  /// The user has seen one of [Entries.endings].
  Future<void> dismissEnding(String chatId);
}
