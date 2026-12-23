// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_account.dart';

/// What a chat is and who is in it, without a server. The user is an admin
/// unless a test sets another [state].
final class FakeSettings with FakeCalls implements ChatSettings {
  FakeSettings(this._account, Chat chat)
    : _chatId = chat.id,
      state = ChatSettingsState(
        name: chat.name,
        isEncrypted: chat.isEncrypted,
        access: ChatAccess.invited,
        history: ChatHistory.sinceInvited,
        role: ChatRole.admin,
        memberCount: 2,
        members: [
          member(_account.userId, role: ChatRole.admin, isMe: true),
          member(chat.contactId ?? ben),
        ],
        rights: SettingsRights(
          canInvite: true,
          canSetName: true,
          canSetTopic: true,
          canSetPicture: true,
          canTurnOnEncryption: !chat.isEncrypted,
          accesses: {
            ChatAccess.invited,
            ChatAccess.askOrInvited,
            ChatAccess.everybody,
          },
          histories: {...ChatHistory.values},
        ),
      );

  /// Somebody as an admin sees them.
  static ChatMember member(
    String id, {
    MemberState state = MemberState.joined,
    ChatRole role = ChatRole.member,
    bool isMe = false,
    String? reason,
  }) {
    final isBelow = !isMe && role.index > ChatRole.admin.index;
    final isBanned = state == MemberState.banned;
    return ChatMember(
      person: person(id),
      state: state,
      role: role,
      isMe: isMe,
      reason: reason,
      canInvite: state == MemberState.asking,
      canRemove: isBelow && !isBanned,
      canBan: isBelow && !isBanned,
      canUnban: isBanned,
      roles: isMe || isBelow && !isBanned
          ? ({ChatRole.admin, ChatRole.moderator, ChatRole.member}
              ..remove(role))
          : const {},
    );
  }

  final FakeAccount _account;
  final String _chatId;
  final _states = StreamController<ChatSettingsState>.broadcast();
  int closes = 0;

  /// Members who show only after [loadMembers].
  List<ChatMember> others = const [];

  Uint8List? _picture;

  @override
  ChatSettingsState state;

  @override
  Stream<ChatSettingsState> get states => _states.stream;

  /// As if somebody had changed the chat.
  void show(ChatSettingsState next) {
    if (next == state || _states.isClosed) return;
    state = next;
    _states.add(next);
  }

  ChatSettingsState _next({
    bool? isMember,
    String? Function()? name,
    String? Function()? topic,
    String? Function()? pictureId,
    bool? isEncrypted,
    ChatAccess? access,
    ChatHistory? history,
    List<ChatMember>? members,
    bool? hasAllMembers,
    SettingsRights? rights,
  }) {
    final people = [...members ?? state.members]
      ..sort((a, b) {
        final order = a.role.index.compareTo(b.role.index);
        return order != 0 ? order : a.person.name.compareTo(b.person.name);
      });
    final joined = people.where((m) => m.state == MemberState.joined);
    final isComplete = hasAllMembers ?? state.hasAllMembers;
    final role = people.where((m) => m.isMe).firstOrNull?.role ?? state.role;
    return ChatSettingsState(
      isMember: isMember ?? state.isMember,
      name: name == null ? state.name : name(),
      topic: topic == null ? state.topic : topic(),
      address: state.address,
      pictureId: pictureId == null ? state.pictureId : pictureId(),
      isEncrypted: isEncrypted ?? state.isEncrypted,
      access: access ?? state.access,
      history: history ?? state.history,
      role: role,
      isOnlyAdmin:
          isComplete &&
          joined.length > 1 &&
          role.index <= ChatRole.admin.index &&
          joined.where((m) => m.role.index <= ChatRole.admin.index).length == 1,
      memberCount: isComplete ? joined.length : state.memberCount,
      members: people,
      hasAllMembers: isComplete,
      rights: rights ?? state.rights,
    );
  }

  /// Refuses without asking the server, so without a note in [calls].
  void _require(bool isAllowed) {
    if (closes > 0 || _states.isClosed) {
      throw const AccountException(AccountFailure.wrongState);
    }
    require(state.isMember && isAllowed);
  }

  ChatMember? _member(String id) =>
      state.members.where((m) => m.person.id == id).firstOrNull;

  /// Replaces [id] among the members, or removes them with null.
  void _put(String id, ChatMember? next) => show(
    _next(members: [...state.members.where((m) => m.person.id != id), ?next]),
  );

  static String? _orNull(String? text) {
    final words = text?.trim() ?? '';
    return words.isEmpty ? null : words;
  }

  @override
  Future<void> loadMembers() async {
    await call('loadMembers');
    final known = {for (final m in state.members) m.person.id};
    show(
      _next(
        members: [
          ...state.members,
          ...others.where((m) => !known.contains(m.person.id)),
        ],
        hasAllMembers: true,
      ),
    );
  }

  @override
  Future<Uint8List?> loadPicture() async {
    await call('loadPicture');
    return _picture;
  }

  @override
  Future<void> setName(String? name) async {
    _require(state.rights.canSetName);
    await call('setName $name');
    _account.changeChat(_chatId, name: () => _orNull(name));
    show(_next(name: () => _orNull(name)));
  }

  @override
  Future<void> setTopic(String? topic) async {
    _require(state.rights.canSetTopic);
    await call('setTopic $topic');
    show(_next(topic: () => _orNull(topic)));
  }

  @override
  Future<void> setPicture(Uint8List? file) async {
    _require(state.rights.canSetPicture);
    await call('setPicture ${file?.length}');
    _picture = file;
    final id = file == null ? null : newId('picture');
    show(_next(pictureId: () => id));
  }

  @override
  Future<void> setAccess(ChatAccess access) async {
    _require(state.rights.accesses.contains(access));
    await call('setAccess ${access.name}');
    show(_next(access: access));
  }

  @override
  Future<void> setHistory(ChatHistory history) async {
    _require(state.rights.histories.contains(history));
    await call('setHistory ${history.name}');
    show(_next(history: history));
  }

  @override
  Future<void> turnOnEncryption() async {
    _require(state.rights.canTurnOnEncryption);
    await call('turnOnEncryption');
    _account.changeChat(_chatId, isEncrypted: true);
    final now = state.rights;
    show(
      _next(
        isEncrypted: true,
        rights: SettingsRights(
          canInvite: now.canInvite,
          canSetName: now.canSetName,
          canSetTopic: now.canSetTopic,
          canSetPicture: now.canSetPicture,
          accesses: now.accesses,
          histories: now.histories,
        ),
      ),
    );
  }

  @override
  Future<void> invite(String userId) async {
    if (!isUserId(userId)) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    final now = _member(userId);
    _require(now == null ? state.rights.canInvite : now.canInvite);
    await call('invite $userId');
    _put(userId, member(userId, state: MemberState.invited));
  }

  @override
  Future<void> remove(String userId, {String? reason}) async {
    _require(_member(userId)?.canRemove ?? false);
    await call('remove $userId $reason');
    _put(userId, null);
  }

  @override
  Future<void> ban(String userId, {String? reason}) async {
    _require(_member(userId)?.canBan ?? false);
    await call('ban $userId $reason');
    _put(userId, member(userId, state: MemberState.banned, reason: reason));
  }

  @override
  Future<void> unban(String userId) async {
    _require(_member(userId)?.canUnban ?? false);
    await call('unban $userId');
    _put(userId, null);
  }

  @override
  Future<void> setRole(String userId, ChatRole role) async {
    final now = _member(userId);
    _require(now?.roles.contains(role) ?? false);
    await call('setRole $userId ${role.name}');
    _put(userId, member(userId, state: now!.state, role: role, isMe: now.isMe));
  }

  /// Can be opened again.
  @override
  Future<void> close() async => closes++;

  /// For good, because the user has left the chat.
  Future<void> end() async {
    show(_next(isMember: false, rights: SettingsRights()));
    closes++;
    await _states.close();
  }
}
