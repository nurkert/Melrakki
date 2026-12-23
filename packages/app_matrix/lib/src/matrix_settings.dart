// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_client.dart';
import 'message_index.dart';
import 'quiet.dart';
import 'untrusted.dart';

/// Draws a picture again, so that nothing hidden in the file leaves the device.
typedef PreparePicture = Future<Uint8List> Function(Uint8List file);

const maxName = 255;
const maxTopic = 4000;

/// How the choices are called in Matrix. More than one word for the same
/// choice: the first one is written.
const accessWords = {
  ChatAccess.invited: ['invite', 'private'],
  ChatAccess.askOrInvited: ['knock'],
  ChatAccess.membersElsewhere: ['restricted', 'knock_restricted'],
  ChatAccess.everybody: ['public'],
};

const historyWords = {
  ChatHistory.sinceJoined: 'joined',
  ChatHistory.sinceInvited: 'invited',
  ChatHistory.everything: 'shared',
  ChatHistory.readableByEverybody: 'world_readable',
};

ChatAccess _accessOf(Room room) {
  final word =
      room.getState(EventTypes.RoomJoinRules)?.content['join_rule'] ?? 'invite';
  return accessWords.entries
          .where((e) => e.value.contains(word))
          .firstOrNull
          ?.key ??
      ChatAccess.unknown;
}

ChatHistory _historyOf(Room room) {
  final word = room
      .getState(EventTypes.HistoryVisibility)
      ?.content['history_visibility'];
  return historyWords.entries.where((e) => e.value == word).firstOrNull?.key ??
      ChatHistory.everything; // what servers do then
}

ChatRole _roleOf(int level) => switch (PowerLevel(level).role) {
  PowerLevelRole.owner => ChatRole.owner,
  PowerLevelRole.admin => ChatRole.admin,
  PowerLevelRole.moderator => ChatRole.moderator,
  PowerLevelRole.user => ChatRole.member,
};

/// The roles that can be given. Nobody can be made an owner.
const _levels = {
  ChatRole.admin: PowerLevel.defaultAdminLevel,
  ChatRole.moderator: PowerLevel.defaultModeratorLevel,
  ChatRole.member: PowerLevel.defaultUserLevel,
};

/// The address of a picture on a Matrix server.
Uri? _pictureOf(Room room) {
  final url = room.getState(EventTypes.RoomAvatar)?.content['url'];
  final uri = url is String && url.length <= 500 ? Uri.tryParse(url) : null;
  return uri != null &&
          uri.isScheme('mxc') &&
          isServerName(uri.authority) &&
          RegExp(r'^/[\w-]+$').hasMatch(uri.path) &&
          !uri.hasQuery &&
          !uri.hasFragment
      ? uri
      : null;
}

typedef _Member = ({Object? name, MemberState state, String? reason});

final class MatrixSettings implements ChatSettings {
  MatrixSettings._(
    this._client,
    this.chatId,
    this._preparePicture,
    this._onClosed,
  );

  static const _requestTimeout = Duration(seconds: 35);
  static const _pictureSize = 320;

  final MatrixClient _client;
  final String chatId;
  final PreparePicture? _preparePicture;
  final void Function(MatrixSettings) _onClosed;
  final _members = <String, _Member>{};

  /// Whose membership the sync has changed while the list was on its way.
  Set<String>? _changed;
  var _hasAll = false;

  /// Something has been left out since the list was asked for.
  var _hasGap = false;
  StreamSubscription<void>? _subscription;
  final _states = StreamController<ChatSettingsState>.broadcast();

  @override
  ChatSettingsState state = ChatSettingsState();

  static Future<MatrixSettings> open(
    MatrixClient client,
    Room room, {
    required PreparePicture? preparePicture,
    required void Function(MatrixSettings) onClosed,
  }) async {
    final result = MatrixSettings._(client, room.id, preparePicture, onClosed);
    await room.postLoad();
    for (final user in await client.store.getUsers(room)) {
      result._take(user);
    }
    room.states[EventTypes.RoomMember]?.values.forEach(result._take);
    result
      .._subscription = client.onSync.stream.listen(result._onSync)
      ..state = result._read();
    return result;
  }

  @override
  Stream<ChatSettingsState> get states => _states.stream;

  Room? get _room {
    final room = _client.getRoomById(RoomId(chatId));
    return room?.membership == Membership.join ? room : null;
  }

  void _onSync(SyncUpdate update) {
    final joined = update.rooms?.join?[chatId];
    if (joined == null &&
        !(update.rooms?.leave?.containsKey(chatId) ?? false)) {
      return;
    }
    final changes = [
      for (final event in [...?joined?.state, ...?joined?.timeline?.events])
        if (event.stateKey != null) event,
    ];
    for (final event in changes) {
      if (event.type != EventTypes.RoomMember) continue;
      _take(event);
      _changed?.add(event.stateKey!);
    }
    // Servers may leave out there who came and went.
    if (joined?.timeline?.limited ?? false) {
      _hasGap = true;
      if (_hasAll && _changed == null) {
        _hasAll = false;
        unawaited(loadMembers().onError((_, _) {}));
      }
    }
    // Not for every message: a chat can have thousands of members.
    if (joined == null || changes.isNotEmpty || joined.summary != null) {
      _publish();
    }
  }

  void _take(StrippedStateEvent event) {
    final id = event.stateKey;
    if (!isUserId(id)) return;
    final state = switch (event.content['membership']) {
      'join' => MemberState.joined,
      'invite' => MemberState.invited,
      'knock' => MemberState.asking,
      'ban' => MemberState.banned,
      _ => null,
    };
    if (state == null) {
      _members.remove(id);
      return;
    }
    _members[id!] = (
      name: event.content['displayname'],
      state: state,
      reason: state == MemberState.asking || state == MemberState.banned
          ? cleanLines(event.content['reason'], maxReason)
          : null,
    );
  }

  void _publish() {
    if (_states.isClosed) return;
    final next = _read();
    if (next == state) return;
    state = next;
    _states.add(next);
  }

  ChatSettingsState _read() {
    final room = _room;
    if (room == null) return ChatSettingsState(isMember: false);
    final members = [
      for (final MapEntry(key: id, value: member) in _members.entries)
        _member(room, id, member),
    ];
    final names = {
      for (final m in members) m.person.id: m.person.name.toLowerCase(),
    };
    members.sort((a, b) {
      final order = a.role.index - b.role.index;
      if (order != 0) return order;
      final byName = names[a.person.id]!.compareTo(names[b.person.id]!);
      return byName != 0 ? byName : a.person.id.compareTo(b.person.id);
    });
    bool manages(ChatMember m) =>
        m.state == MemberState.joined && m.role.index <= ChatRole.admin.index;
    final name = cleanName(room.name);
    final alias = room.canonicalAlias;
    return ChatSettingsState(
      name: name.isEmpty ? null : name,
      topic: cleanLines(room.topic, maxTopic),
      address: isChatAddress(alias) ? alias : null,
      pictureId: _pictureOf(room)?.toString(),
      isEncrypted: _client.isEncrypted(room),
      access: _accessOf(room),
      history: _historyOf(room),
      role: _roleOf(room.ownPowerLevel.level),
      isOnlyAdmin:
          _hasAll &&
          members.any((m) => m.isMe && manages(m)) &&
          !members.any((m) => !m.isMe && manages(m)),
      memberCount: room.summary.mJoinedMemberCount,
      members: members,
      hasAllMembers: _hasAll,
      rights: _rights(room),
    );
  }

  SettingsRights _rights(Room room) {
    final version = int.tryParse(room.roomVersion ?? '1') ?? 0;
    final access = _accessOf(room);
    final history = _historyOf(room);
    return SettingsRights(
      canInvite: room.canInvite,
      canSetName: room.canChangeStateEvent(EventTypes.RoomName),
      canSetTopic: room.canChangeStateEvent(EventTypes.RoomTopic),
      canSetPicture:
          _preparePicture != null &&
          room.canChangeStateEvent(EventTypes.RoomAvatar),
      canTurnOnEncryption:
          !_client.isEncrypted(room) &&
          room.canChangeStateEvent(EventTypes.Encryption),
      accesses: {
        if (room.canChangeJoinRules) ...[
          ChatAccess.invited,
          if (version >= 7) ChatAccess.askOrInvited,
          ChatAccess.everybody,
        ],
      },
      histories: {
        if (room.canChangeHistoryVisibility) ...[
          ChatHistory.sinceJoined,
          ChatHistory.sinceInvited,
          ChatHistory.everything,
          // For people outside only where they can come in anyway.
          if (access == ChatAccess.everybody ||
              history == ChatHistory.readableByEverybody)
            ChatHistory.readableByEverybody,
        ],
      },
    );
  }

  ChatMember _member(Room room, String id, _Member member) {
    final own = room.ownPowerLevel.level;
    final level = room.getPowerLevelByUserId(UserId(id)).level;
    final isMe = id == _client.userID;
    final isBelow = !isMe && level < own;
    final isBanned = member.state == MemberState.banned;
    return ChatMember(
      person: Person(id, nameFrom(member.name, id)),
      state: member.state,
      role: _roleOf(level),
      isMe: isMe,
      reason: member.reason,
      canInvite: member.state == MemberState.asking && room.canInvite,
      canRemove: isBelow && !isBanned && room.canKick,
      canBan: isBelow && !isBanned && room.canBan,
      // Servers want both for this; the SDK's own answer forgets the second.
      canUnban: isBelow && isBanned && room.canBan && room.canKick,
      roles: {
        // Somebody of the same role can only make themselves smaller.
        if (room.canChangePowerLevel &&
            _roleOf(level) != ChatRole.owner &&
            (isMe || isBelow))
          for (final MapEntry(key: role, :value) in _levels.entries)
            if (role != _roleOf(level) && (isMe ? value < own : value <= own))
              role,
      },
    );
  }

  static const _notAllowed = AccountException.refused(RefusalReason.notAllowed);
  static const _invalid = AccountException.refused(RefusalReason.invalidInput);

  Room _open([bool Function(SettingsRights rights)? may]) {
    if (_states.isClosed) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final room = _room;
    if (room == null || may != null && !may(_rights(room))) throw _notAllowed;
    return room;
  }

  @override
  Future<void> loadMembers() => quietly(() async {
    final room = _open();
    final changed = _changed = {};
    _hasGap = false;
    try {
      final all = await _client
          .getMembersByRoom(room.id, notMembership: Membership.leave)
          .timeout(_requestTimeout);
      _members.removeWhere((id, _) => !changed.contains(id));
      for (final event in all ?? const <MatrixEvent>[]) {
        if (event.type == EventTypes.RoomMember &&
            !changed.contains(event.stateKey)) {
          _take(event);
        }
      }
      _hasAll = !_hasGap;
    } finally {
      _changed = null;
    }
    _publish();
  });

  @override
  Future<Uint8List?> loadPicture() => quietly(() async {
    final picture = _pictureOf(_open());
    return picture == null ? null : _client.thumbnail(picture, _pictureSize);
  });

  @override
  Future<void> setName(String? name) => quietly(() async {
    final room = _open((r) => r.canSetName);
    await _client.setState(room, EventTypes.RoomName, {
      'name': checkedText(name, maxName) ?? '',
    });
  });

  @override
  Future<void> setTopic(String? topic) => quietly(() async {
    final room = _open((r) => r.canSetTopic);
    await _client.setState(room, EventTypes.RoomTopic, {
      'topic': checkedText(topic, maxTopic) ?? '',
    });
  });

  @override
  Future<void> setPicture(Uint8List? file) => quietly(() async {
    final room = _open((r) => r.canSetPicture);
    Uri? address;
    if (file != null) {
      address = await _client
          .uploadContent(await _preparePicture!(file), contentType: 'image/png')
          .timeout(_requestTimeout);
    }
    await _client.setState(room, EventTypes.RoomAvatar, {
      'url': ?address?.toString(),
    });
  });

  @override
  Future<void> setAccess(ChatAccess access) => quietly(() async {
    final room = _open((r) => r.accesses.contains(access));
    await _client.setState(room, EventTypes.RoomJoinRules, {
      'join_rule': accessWords[access]!.first,
    });
  });

  @override
  Future<void> setHistory(ChatHistory history) => quietly(() async {
    final room = _open((r) => r.histories.contains(history));
    await _client.setState(room, EventTypes.HistoryVisibility, {
      'history_visibility': historyWords[history],
    });
  });

  @override
  Future<void> turnOnEncryption() => quietly(() async {
    final room = _open((r) => r.canTurnOnEncryption);
    await _client
        .setRoomStateWithKey(room.id, EventTypes.Encryption, '', {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
        })
        .timeout(_requestTimeout);
    // From here on no plain text goes there, whatever the server says.
    await _client.trust.rememberEncryptedRoom(room.id);
    await _client.sees(() => room.encrypted);
    _publish();
  });

  /// The person as the user sees them now, also one who is not in the list.
  ChatMember _person(Room room, String userId, MemberState otherwise) {
    if (!isUserId(userId)) throw _invalid;
    return _member(
      room,
      userId,
      _members[userId] ?? (name: null, state: otherwise, reason: null),
    );
  }

  Future<void> _change(
    String userId,
    Future<void> Function() request,
    bool Function(MemberState? state) isDone,
  ) async {
    await request().timeout(_requestTimeout);
    await _client.sees(() => isDone(_members[userId]?.state));
  }

  @override
  Future<void> invite(String userId) => quietly(() async {
    final room = _open((r) => r.canInvite);
    final person = _person(room, userId, MemberState.asking);
    if (person.state == MemberState.banned) throw _notAllowed;
    if (person.state != MemberState.asking) return; // is in it already
    await _change(
      userId,
      () => _client.inviteUser(room.id, UserId(userId)),
      (s) => s == MemberState.invited || s == MemberState.joined,
    );
  });

  @override
  Future<void> remove(String userId, {String? reason}) => quietly(() async {
    final room = _open();
    if (!_person(room, userId, MemberState.joined).canRemove) {
      throw _notAllowed;
    }
    await _change(
      userId,
      () => _client.kick(
        room.id,
        UserId(userId),
        reason: checkedText(reason, maxReason),
      ),
      (s) => s == null,
    );
  });

  @override
  Future<void> ban(String userId, {String? reason}) => quietly(() async {
    final room = _open();
    if (!_person(room, userId, MemberState.joined).canBan) throw _notAllowed;
    await _change(
      userId,
      () => _client.ban(
        room.id,
        UserId(userId),
        reason: checkedText(reason, maxReason),
      ),
      (s) => s == MemberState.banned,
    );
  });

  @override
  Future<void> unban(String userId) => quietly(() async {
    final room = _open();
    if (!_person(room, userId, MemberState.banned).canUnban) throw _notAllowed;
    await _change(
      userId,
      () => _client.unban(room.id, UserId(userId)),
      (s) => s != MemberState.banned,
    );
  });

  @override
  Future<void> setRole(String userId, ChatRole role) => quietly(() async {
    final room = _open();
    final person = _person(room, userId, MemberState.joined);
    if (person.role == role) return;
    if (!person.roles.contains(role)) throw _notAllowed;
    final level = _levels[role]!;
    await _client.changeState(room, EventTypes.RoomPowerLevels, (now) {
      final users = now?['users'];
      final others = now?['users_default'];
      return {
        ...?now,
        'users':
            {
              if (users is Map<String, Object?>) ...users,
              // Without any levels the creator has them all, and would lose them
              // with the first entry. The SDK does not think of that. An owner
              // must not be listed.
              if (now == null)
                for (final id in room.creatorUserIds)
                  if (_roleOf(room.getPowerLevelByUserId(id).level) !=
                      ChatRole.owner)
                    id: _levels[ChatRole.admin],
              userId: level,
            }..removeWhere(
              (id, _) => id == userId && level == (others is int ? others : 0),
            ),
      };
    });
    _publish();
  });

  @override
  Future<void> close() async {
    if (_states.isClosed) return;
    await _subscription?.cancel();
    unawaited(_states.close());
    _onClosed(this);
  }
}

/// Something the user wrote about a chat, or null if it is empty.
String? checkedText(String? text, int max) {
  final checked = text?.trim() ?? '';
  if (checked.length > max) {
    throw const AccountException.refused(RefusalReason.tooLong);
  }
  return checked.isEmpty ? null : checked;
}
