// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'account.dart';
import 'message.dart';
import 'values.dart';

/// What somebody may do in a chat, from the most to the least.
enum ChatRole {
  /// Created the chat and can never lose this. Older chats have no owner.
  owner,
  admin,
  moderator,
  member,
}

enum MemberState {
  joined,
  invited,

  /// Asks to be let in. [ChatSettings.invite] says yes, [ChatSettings.remove]
  /// says no.
  asking,
  banned,
}

/// Who may join.
enum ChatAccess {
  invited,
  askOrInvited,

  /// Members of certain other chats, and invited people. It can only be read:
  /// this app does not set it.
  membersElsewhere,
  everybody,

  /// A rule this version does not know. Nobody can join by it here.
  unknown,
}

/// Which messages somebody can get who comes later. In an encrypted chat this
/// is about what the server hands out; older messages stay unreadable.
enum ChatHistory {
  sinceJoined,
  sinceInvited,

  /// All of them, for every member.
  everything,

  /// All of them, also for people who are not in the chat.
  readableByEverybody,
}

/// Somebody in a chat, and what the user can do with them now.
final class ChatMember {
  ChatMember({
    required this.person,
    required this.state,
    required this.role,
    this.isMe = false,
    this.reason,
    this.canInvite = false,
    this.canRemove = false,
    this.canBan = false,
    this.canUnban = false,
    Set<ChatRole> roles = const {},
  }) : roles = Set.unmodifiable(roles);

  final Person person;
  final MemberState state;
  final ChatRole role;
  final bool isMe;

  /// Why somebody asks to join or was banned, in the words of whoever did it.
  final String? reason;

  /// Whether to say yes to somebody who is [MemberState.asking].
  final bool canInvite;
  final bool canRemove;
  final bool canBan;
  final bool canUnban;

  /// The other roles the user can give this person. Whoever is made an admin
  /// cannot be made less by another admin again.
  final Set<ChatRole> roles;

  @override
  bool operator ==(Object other) =>
      other is ChatMember &&
      other.person == person &&
      other.state == state &&
      other.role == role &&
      other.isMe == isMe &&
      other.reason == reason &&
      other.canInvite == canInvite &&
      other.canRemove == canRemove &&
      other.canBan == canBan &&
      other.canUnban == canUnban &&
      other.roles.length == roles.length &&
      other.roles.containsAll(roles);

  @override
  int get hashCode => Object.hash(person, state, role);
}

/// What the user can change in a chat now.
final class SettingsRights {
  SettingsRights({
    this.canInvite = false,
    this.canSetName = false,
    this.canSetTopic = false,
    this.canSetPicture = false,
    this.canTurnOnEncryption = false,
    Set<ChatAccess> accesses = const {},
    Set<ChatHistory> histories = const {},
  }) : accesses = Set.unmodifiable(accesses),
       histories = Set.unmodifiable(histories);

  final bool canInvite;
  final bool canSetName;
  final bool canSetTopic;
  final bool canSetPicture;

  /// Only in a chat that is not encrypted. It cannot be turned off again.
  final bool canTurnOnEncryption;

  /// The choices the user has, empty if none.
  final Set<ChatAccess> accesses;
  final Set<ChatHistory> histories;

  @override
  bool operator ==(Object other) =>
      other is SettingsRights &&
      other.canInvite == canInvite &&
      other.canSetName == canSetName &&
      other.canSetTopic == canSetTopic &&
      other.canSetPicture == canSetPicture &&
      other.canTurnOnEncryption == canTurnOnEncryption &&
      other.accesses.length == accesses.length &&
      other.accesses.containsAll(accesses) &&
      other.histories.length == histories.length &&
      other.histories.containsAll(histories);

  @override
  int get hashCode => Object.hash(
    canInvite,
    canSetName,
    canSetTopic,
    canSetPicture,
    canTurnOnEncryption,
    accesses.length,
    histories.length,
  );
}

final class ChatSettingsState {
  ChatSettingsState({
    this.isMember = true,
    this.name,
    this.topic,
    this.address,
    this.pictureId,
    this.isEncrypted = false,
    this.access = ChatAccess.unknown,
    this.history = ChatHistory.everything,
    this.role = ChatRole.member,
    this.isOnlyAdmin = false,
    this.memberCount,
    List<ChatMember> members = const [],
    this.hasAllMembers = false,
    SettingsRights? rights,
  }) : members = List.unmodifiable(members),
       rights = rights ?? SettingsRights();

  /// False once the user has left or was removed. Nothing can be done then.
  final bool isMember;
  final String? name;

  /// Can have several lines.
  final String? topic;

  /// Such as `#garden:example.org`.
  final String? address;

  /// Another one when the picture has changed. Null without a picture. See
  /// [ChatSettings.loadPicture].
  final String? pictureId;
  final bool isEncrypted;
  final ChatAccess access;
  final ChatHistory history;

  /// The user's own.
  final ChatRole role;

  /// Nobody else could manage the chat if the user left. Known only with
  /// [hasAllMembers].
  final bool isOnlyAdmin;

  /// Who has joined, as the server says.
  final int? memberCount;

  /// By role, then by name. Without [hasAllMembers] only those who are known
  /// here.
  final List<ChatMember> members;
  final bool hasAllMembers;
  final SettingsRights rights;

  @override
  bool operator ==(Object other) =>
      other is ChatSettingsState &&
      other.isMember == isMember &&
      other.name == name &&
      other.topic == topic &&
      other.address == address &&
      other.pictureId == pictureId &&
      other.isEncrypted == isEncrypted &&
      other.access == access &&
      other.history == history &&
      other.role == role &&
      other.isOnlyAdmin == isOnlyAdmin &&
      other.memberCount == memberCount &&
      other.hasAllMembers == hasAllMembers &&
      other.rights == rights &&
      sameItems(other.members, members);

  @override
  int get hashCode => Object.hash(name, topic, pictureId, members.length);
}

/// What a chat is and who is in it.
///
/// Changes need a connection. They complete when they show in [states], or
/// after a while if that takes long. What [ChatSettingsState] does not allow
/// fails with [AccountFailure.refused] without asking the server. Names,
/// topics, pictures, roles and reasons are not encrypted.
abstract interface class ChatSettings {
  ChatSettingsState get state;

  /// Only when something has changed. Ends when the settings or their account
  /// are closed.
  Stream<ChatSettingsState> get states;

  /// Fetches everybody, also those who are banned.
  Future<void> loadMembers();

  /// A small version of the picture, as the server gives it: decode it like
  /// something from a stranger. Null without a picture.
  Future<Uint8List?> loadPicture();

  /// Null or an empty text removes the name.
  Future<void> setName(String? name);
  Future<void> setTopic(String? topic);

  /// Null removes the picture. A new one is drawn again at a small size, so
  /// that nothing hidden in the file, such as a place, leaves the device.
  Future<void> setPicture(Uint8List? file);

  Future<void> setAccess(ChatAccess access);
  Future<void> setHistory(ChatHistory history);

  /// For new messages, and for good.
  Future<void> turnOnEncryption();

  Future<void> invite(String userId);

  /// Removes somebody, takes back an invitation or says no to a request.
  /// People can come back if [ChatSettingsState.access] lets them.
  Future<void> remove(String userId, {String? reason});

  /// Removes somebody for good, also before they ever joined.
  Future<void> ban(String userId, {String? reason});

  /// Lets somebody come back. It does not invite them.
  Future<void> unban(String userId);

  /// The own role can only be made smaller, and that cannot be undone.
  Future<void> setRole(String userId, ChatRole role);

  Future<void> close();
}
