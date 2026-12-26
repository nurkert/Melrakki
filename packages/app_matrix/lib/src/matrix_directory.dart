// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'matrix_client.dart';
import 'matrix_settings.dart';
import 'message_index.dart';
import 'quiet.dart';
import 'untrusted.dart';
import 'work_store.dart';

final class MatrixDirectory implements ChatDirectory {
  MatrixDirectory(this._signedIn, this._work, this._publish);

  static const _requestTimeout = Duration(seconds: 35);
  static const _maxPeople = 30;

  /// How often an invitation is tried again when the server asks to slow down.
  static const _maxTries = 5;
  static const _invalid = AccountException.refused(RefusalReason.invalidInput);
  static const _notFound = AccountException.refused(RefusalReason.notFound);

  /// Fails while nobody is signed in.
  final MatrixClient Function() _signedIn;
  final WorkStore _work;

  /// Shows the chats and entries as they are now.
  final void Function() _publish;
  final _updates = StreamController<Entries>.broadcast();

  /// Chats that are being started, by person. A second tap waits for the
  /// first one instead of inviting twice.
  final _starting = <String, Future<String>>{};

  @override
  Entries entries = Entries();

  @override
  Stream<Entries> get entryUpdates => _updates.stream;

  void close() => unawaited(_updates.close());

  /// Notes the chats the user has asked to join, on any device, and forgets
  /// those the user is not in any more. The SDK has deleted their messages.
  Future<void> onSync(SyncUpdate update) async {
    final rooms = update.rooms;
    if (rooms == null) return;
    final asked = rooms.knock ?? const <String, KnockRoomUpdate>{};
    try {
      for (final id in rooms.join?.keys ?? const <String>[]) {
        await _work.removeAsked(id);
        await _work.removeEnding(id);
      }
      for (final MapEntry(key: id, value: left)
          in (rooms.leave ?? const <String, LeftRoomUpdate>{}).entries) {
        // What the user wrote is not for others to delete. It is there again if
        // they let the user back in.
        final last = _lastOwn(_signedIn(), left);
        await _work.removeChat(
          id,
          keepsDraft: last != null && last.senderId != last.stateKey,
        );
      }
      for (final MapEntry(key: id, value: update) in asked.entries) {
        if (!isChatId(id)) continue;
        final name = update.knockState
            ?.where((e) => e.type == EventTypes.RoomName)
            .firstOrNull
            ?.content['name'];
        await _work.addAsked(id, _shownName(name) ?? _work.asked[id]);
      }
    } on Object {
      // The database failed. What is shown is in memory.
    }
  }

  /// Notes the chats out of which others have put the user, and the requests
  /// they have refused. The SDK forgets everything about them.
  Future<void> beforeSync(MatrixClient client, SyncUpdate update) async {
    for (final MapEntry(key: id, value: left)
        in (update.rooms?.leave ?? const <String, LeftRoomUpdate>{}).entries) {
      try {
        final ending = await _endingOf(client, id, left);
        if (ending != null) await _work.addEnding(ending);
      } on Object {
        // The database failed. The chat ends all the same.
      }
    }
  }

  static Iterable<MatrixEvent> _membersIn(LeftRoomUpdate left) => [
    ...?left.state,
    ...?left.timeline?.events,
  ].where((e) => e.type == EventTypes.RoomMember);

  /// How the user got out, as far as the server says it.
  static MatrixEvent? _lastOwn(MatrixClient client, LeftRoomUpdate left) =>
      _membersIn(left).where((e) => e.stateKey == client.userID).lastOrNull;

  Future<ChatEnding?> _endingOf(
    MatrixClient client,
    String id,
    LeftRoomUpdate left,
  ) async {
    final members = _membersIn(left);
    final last = _lastOwn(client, left);
    final sender = last?.senderId;
    if (last == null || sender == client.userID || !isUserId(sender)) {
      return null;
    }
    final room = client.getRoomById(RoomId(id));
    final wasMember = room?.membership == Membership.join;
    if (!wasMember && !_work.asked.containsKey(id)) return null;
    final isBan = last.content['membership'] == 'ban';
    if (room != null && room.getState(EventTypes.RoomMember, sender!) == null) {
      final user = await client.store.getUser(UserId(sender), room);
      // ignore: invalid_use_of_internal_member, as the SDK's own paging
      if (user != null) room.setState(user);
    }
    final said = members.where((e) => e.stateKey == sender).lastOrNull;
    final sent = last.originServerTs;
    // On a workplace device this goes after the days, whatever a server says.
    final now = client.limits?.now() ?? sent;
    return ChatEnding(
      chatId: id,
      kind: isBan
          ? EndingKind.banned
          : wasMember
          ? EndingKind.removed
          : EndingKind.refused,
      name: wasMember ? _nameOf(client, room!) : _work.asked[id],
      by: Person(
        sender!,
        said != null
            ? nameFrom(said.content['displayname'], sender)
            : room != null
            ? nameOf(room, sender)
            : nameFrom(null, sender),
      ),
      reason: cleanLines(last.content['reason'], maxReason),
      time: sent.isAfter(now) ? now : sent,
    );
  }

  /// As in the chat list, on one line.
  static String? _nameOf(MatrixClient client, Room room) =>
      _shownName(room.name) ??
      _shownName(
        [
          for (final id in {?room.directChatMatrixID, ...?room.summary.mHeroes})
            if (id != client.userID) nameOf(room, id),
        ].join(', '),
      );

  @override
  Future<void> dismissEnding(String chatId) => quietly(() async {
    final isWorkplace = _signedIn().limits != null;
    await (isWorkplace
        ? _work.dismissForGood(chatId)
        : _work.removeEnding(chatId));
    _publish();
  });

  /// Looks at what is waiting for an answer. Null while signed out.
  void refresh(MatrixClient? client) {
    final invited = <Room>[
      for (final room in client?.rooms ?? const <Room>[])
        if (room.membership == Membership.invite) room,
    ];
    final next = Entries(
      invitations: [for (final room in invited) ?_invitation(client!, room)],
      requests: [
        if (client != null)
          for (final MapEntry(key: id, value: name) in _work.asked.entries)
            if (!invited.any((r) => r.id == id)) JoinRequest(id, name: name),
      ],
      endings: [if (client != null) ..._work.endings.values],
    );
    unawaited(_loadPartial(client, invited));
    if (next == entries || _updates.isClosed) return;
    entries = next;
    _updates.add(next);
  }

  /// After a start the SDK has only the name of an invitation in memory.
  Future<void> _loadPartial(MatrixClient? client, List<Room> rooms) async {
    final partial = [
      for (final room in rooms)
        if (room.partial) room,
    ];
    if (partial.isEmpty) return;
    try {
      for (final room in partial) {
        // Members come from the database, and only before the rest is loaded.
        Future<User?> load(UserId id) => room.requestUser(
          id,
          ignoreErrors: true,
          requestState: false,
          requestProfile: false,
        );
        final inviter = (await load(client!.userID!))?.senderId;
        if (isUserId(inviter)) await load(inviter!);
        await room.postLoad();
      }
    } on Object {
      return; // closed meanwhile
    }
    refresh(client);
  }

  /// Null for one that names nobody who could be shown or ignored.
  Invitation? _invitation(MatrixClient client, Room room) {
    final invitation = room.getState(EventTypes.RoomMember, client.userID!);
    final inviter = invitation?.senderId;
    if (inviter == null ||
        !isUserId(inviter) ||
        client.ignored.contains(inviter)) {
      return null;
    }
    return Invitation(
      chatId: room.id,
      inviter: Person(inviter, nameOf(room, inviter)),
      name: _shownName(room.name),
      topic: cleanLines(room.topic, maxTopic),
      isDirect: invitation!.content['is_direct'] == true,
      isEncrypted: room.getState(EventTypes.Encryption) != null,
      isSpace: room.isSpace,
      wasAskedFor: _work.asked.containsKey(room.id),
    );
  }

  static String? _shownName(Object? name) {
    final clean = name is String ? cleanName(name) : '';
    return clean.isEmpty ? null : clean;
  }

  @override
  ChatLink? readLink(String text) => readMatrixLink(text);

  @override
  Uri writeLink(ChatLink link, {LinkForm form = LinkForm.web}) =>
      writeMatrixLink(link, form);

  @override
  Future<List<FoundPerson>> findPeople(String text) => quietly(() async {
    final client = _signedIn();
    final wanted = text.trim();
    if (wanted.isEmpty) return const [];
    if (readMatrixLink(wanted) case PersonLink(:final userId)) {
      return [await _profile(client, userId)];
    }
    final answer = await client.ask(
      'v3/user_directory/search',
      body: {'search_term': cleanText(wanted, 200), 'limit': _maxPeople},
    );
    final results = answer['results'];
    final found = <String, FoundPerson>{};
    for (final result in results is List ? results : const <Object?>[]) {
      if (result case {'user_id': final String id}
          when isUserId(id) && id != client.userID) {
        found[id] ??= FoundPerson(
          Person(id, nameFrom(result['display_name'], id)),
        );
        if (found.length == _maxPeople) break;
      }
    }
    return List.unmodifiable(found.values);
  });

  Future<FoundPerson> _profile(MatrixClient client, String id) async {
    try {
      final profile = await client.ask('v3/profile/${Uri.encodeComponent(id)}');
      return FoundPerson(Person(id, nameFrom(profile['displayname'], id)));
    } on MatrixException catch (e) {
      if (e.error == MatrixError.M_LIMIT_EXCEEDED) rethrow;
    } on AccountException {
      // The person's server did not answer the own one.
    }
    return FoundPerson(Person(id, nameFrom(null, id)), isConfirmed: false);
  }

  @override
  Future<String> startChat(String userId) => _starting[userId] ??=
      quietly(() async {
        final client = _signedIn();
        if (!isUserId(userId) || userId == client.userID) throw _invalid;
        for (final room in _directWith(client, userId)) {
          if (client.isEncrypted(room) &&
              await _isAlone(client, room, userId)) {
            return room.id;
          }
        }
        for (final invitation in entries.invitations) {
          if (invitation.inviter.id != userId ||
              !invitation.isDirect ||
              !invitation.isEncrypted) {
            continue;
          }
          try {
            final id = await _accept(client, invitation.chatId);
            final room = client.getRoomById(RoomId(id));
            if (room != null &&
                client.isEncrypted(room) &&
                await _isAlone(client, room, userId)) {
              return id;
            }
            // Not what it claimed to be, and the user has not agreed to that.
            await _leaveAgain(client, RoomId(id));
          } on MatrixException {
            // Not there any more. It stays in the list to be declined.
          }
        }
        return _createChat(client, [userId], null);
      }).whenComplete(() {
        // Not returned: it would wait for itself.
        unawaited(_starting.remove(userId));
      });

  Future<void> _leaveAgain(MatrixClient client, RoomId id) async {
    final room = client.getRoomById(id);
    await (room == null
            ? client.leaveRoom(id).timeout(_requestTimeout)
            : leave(client, room))
        .onError<Exception>((_, _) {});
  }

  /// Joined chats marked as direct with [userId], the newest first.
  static List<Room> _directWith(MatrixClient client, String userId) {
    final ids = {...?client.directChats[userId]};
    return [
      for (final room in client.rooms)
        if (room.membership == Membership.join && ids.contains(room.id)) room,
    ]..sort(
      (a, b) => b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
    );
  }

  /// The mark alone says little: it is not encrypted, anybody may have joined
  /// since, and the person may have left.
  Future<bool> _isAlone(MatrixClient client, Room room, String userId) async {
    await room.postLoad();
    try {
      await room.requestParticipants([Membership.join], true);
    } on Exception {
      // Offline. Goes on with those who are known here.
    }
    return client.isOnlyWith(room, userId) &&
        room
            .getParticipants([Membership.join, Membership.invite])
            .any((user) => user.id == userId);
  }

  /// See [ChatAccount.createChat].
  Future<String> createChat(List<String> userIds, {String? name}) =>
      quietly(() async {
        final client = _signedIn();
        if (!userIds.every(isUserId)) throw _invalid;
        return _createChat(client, userIds, checkedText(name, maxName));
      });

  Future<String> _createChat(
    MatrixClient client,
    List<String> userIds,
    String? name,
  ) async {
    final isDirect = userIds.length == 1 && name == null;
    final id = await client.createRoom(
      name: name,
      invite: [...userIds.map(UserId.new)],
      isDirect: isDirect,
      preset: isDirect
          ? CreateRoomPreset.trustedPrivateChat
          : CreateRoomPreset.privateChat,
    );
    // From here on no plain text goes there, whatever the server says.
    await client.trust.rememberEncryptedRoom(id);
    await _created(client, id, isEncrypted: true, name: name);
    if (isDirect && client.getRoomById(id) != null) {
      await client.markDirect(id, userIds.single).onError<Exception>((_, _) {});
    }
    return id;
  }

  /// Waits for a new chat. It exists now: an error would make the caller try
  /// again and invite people twice, so without news of it this just ends.
  Future<void> _created(
    MatrixClient client,
    RoomId id, {
    required bool isEncrypted,
    String? name,
    String? address,
  }) async {
    // Its state can arrive one by one: being there is not enough.
    bool isReady() {
      final room = client.getRoomById(id);
      return room?.membership == Membership.join &&
          (!isEncrypted || room!.getState(EventTypes.Encryption) != null);
    }

    await client.sees(() {
      final room = client.getRoomById(id);
      return isReady() &&
          (name == null || room!.name.isNotEmpty) &&
          (address == null || room!.canonicalAlias.isNotEmpty);
    });
    if (client.getRoomById(id) != null && !isReady()) {
      throw const AccountException.refused(RefusalReason.notEncrypted);
    }
  }

  @override
  Future<CreatedGroup> createGroup(NewGroup group) => quietly(() async {
    final client = _signedIn();
    final NewGroup(:isEncrypted, :address, :access) = group;
    final name = checkedText(group.name, maxName);
    final topic = checkedText(group.topic, maxTopic);
    final people = {...group.people};
    if (name == null ||
        !people.every(isUserId) ||
        people.contains(client.userID) ||
        address != null &&
            (address.contains(':') ||
                !isChatAddress('#$address:${client.userID!.domain}'))) {
      throw _invalid;
    }
    final state = [
      StateEvent(
        type: EventTypes.RoomJoinRules,
        stateKey: '',
        content: {'join_rule': accessWords[access]!.first},
      ),
      StateEvent(
        type: EventTypes.HistoryVisibility,
        stateKey: '',
        content: {'history_visibility': historyWords[group.history]},
      ),
      // Servers let guests without an account in otherwise.
      StateEvent(
        type: EventTypes.GuestAccess,
        stateKey: '',
        content: {'guest_access': GuestAccess.forbidden.text},
      ),
    ];
    final preset = access == ChatAccess.everybody
        ? CreateRoomPreset.publicChat
        : CreateRoomPreset.privateChat;
    final id = isEncrypted
        ? await client.createRoom(
            name: name,
            topic: topic,
            preset: preset,
            initialState: state,
            roomAliasName: address,
          )
        : await client.createUnencryptedRoom(
            name: name,
            topic: topic,
            preset: preset,
            initialState: state,
            roomAliasName: address,
          );
    if (isEncrypted) await client.trust.rememberEncryptedRoom(id);
    await _created(
      client,
      id,
      isEncrypted: isEncrypted,
      name: name,
      address: address,
    );
    _publish();
    // One by one and after the chat: a person who cannot be invited would
    // otherwise leave a chat behind of which only an error is known.
    final failed = <String, AccountException>{};
    for (final person in people) {
      try {
        await _invite(client, id, UserId(person));
      } on Exception catch (e) {
        failed[person] = AccountException(failureOf(e), reasonOf(e));
      }
    }
    return CreatedGroup(id, failed);
  });

  static Future<void> _invite(
    MatrixClient client,
    RoomId id,
    UserId person,
  ) async {
    for (var tries = 1; ; tries++) {
      try {
        return await client.inviteUser(id, person).timeout(_requestTimeout);
      } on MatrixException catch (e) {
        if (e.error != MatrixError.M_LIMIT_EXCEEDED || tries == _maxTries) {
          rethrow;
        }
        await Future<void>.delayed(
          Duration(milliseconds: (e.retryAfterMs ?? 1000).clamp(100, 10000)),
        );
      }
    }
  }

  static Room _joined(MatrixClient client, String chatId) {
    final room = client.getRoomById(RoomId(chatId));
    if (room?.membership != Membership.join) throw _notFound;
    return room!;
  }

  @override
  Future<RoomLink> linkTo(String chatId, {String? messageId}) =>
      quietly(() async {
        final client = _signedIn();
        final room = _joined(client, chatId);
        if (messageId != null && !isEventId(messageId)) throw _invalid;
        await room.postLoad();
        final alias = room.canonicalAlias;
        // An address can move to another chat, and the message would be lost.
        if (messageId == null && isChatAddress(alias)) return RoomLink(alias);
        return RoomLink(
          chatId,
          servers: _serversOf(client, await client.store.getUsers(room)),
          messageId: messageId,
        );
      });

  /// Servers through which others can find a chat: that of the person with the
  /// highest role, then those with the most people. As the SDK does it, but
  /// without asking for all members, and only names that can be servers.
  static List<String> _serversOf(MatrixClient client, List<User> members) {
    final counts = <String, int>{};
    String? first;
    var highest = PowerLevel.defaultModeratorLevel - 1;
    for (final user in members) {
      final server = user.id.domain;
      if (user.membership != Membership.join ||
          !isUserId(user.id) ||
          server == null ||
          _isIpAddress(server)) {
        continue;
      }
      counts[server] = (counts[server] ?? 0) + 1;
      if (user.powerLevel.level > highest) {
        highest = user.powerLevel.level;
        first = server;
      }
    }
    final own = client.userID!.domain!;
    counts[own] = (counts[own] ?? 0) + 1;
    final byCount = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return [
      ...{?first, ...byCount}.take(3),
    ];
  }

  static bool _isIpAddress(String server) =>
      server.startsWith('[') ||
      RegExp(r'^\d+\.\d+\.\d+\.\d+(:\d+)?$').hasMatch(server);

  @override
  Future<ChatPreview> preview(RoomLink link) => quietly(() async {
    final client = _signedIn();
    if (!isChatId(link.address) && !isChatAddress(link.address)) throw _invalid;
    if (client.getRoomById(RoomId(link.address)) case final room?) {
      await room.postLoad();
      return _known(client, link, room);
    }
    final Map<String, Object?> summary;
    try {
      summary = await client.ask(
        'v1/room_summary/${Uri.encodeComponent(link.address)}',
        query: {if (link.servers.isNotEmpty) 'via': link.servers},
      );
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_UNRECOGNIZED) rethrow;
      // An older server. It knows at least whether there is such an address.
      final id = isChatId(link.address)
          ? link.address
          : (await client
                    .getRoomIdByAlias(RoomAlias(link.address))
                    .timeout(_requestTimeout))
                .roomId;
      return ChatPreview(
        link: link,
        entry: _work.asked.containsKey(id)
            ? ChatEntry.asked
            : ChatEntry.unknown,
        chatId: isChatId(id) ? id : null,
      );
    }
    final id = summary['room_id'];
    final chatId = isChatId(id) ? id! as String : null;
    final known = chatId == null ? null : client.getRoomById(RoomId(chatId));
    if (known != null) {
      await known.postLoad();
      return _known(client, link, known);
    }
    final alias = summary['canonical_alias'];
    final count = summary['num_joined_members'];
    final isReadable = summary['world_readable'];
    return ChatPreview(
      link: link,
      entry: _entryOf(client, summary, chatId),
      chatId: chatId,
      name: _shownName(summary['name']),
      topic: cleanLines(summary['topic'], maxTopic),
      address: isChatAddress(alias) ? alias! as String : null,
      memberCount: count is int && count >= 0 ? count : null,
      // Left out means both "not encrypted" and "the server does not say".
      isEncrypted:
          summary['encryption'] is String ||
              summary['im.nheko.summary.encryption'] is String
          ? true
          : null,
      isReadableByEverybody: isReadable is bool ? isReadable : null,
      isSpace: summary['room_type'] == RoomCreationTypes.mSpace,
    );
  });

  ChatPreview _known(MatrixClient client, RoomLink link, Room room) {
    final alias = room.canonicalAlias;
    final isMember = room.membership == Membership.join;
    return ChatPreview(
      link: link,
      entry: isMember ? ChatEntry.member : ChatEntry.invited,
      chatId: room.id,
      name: _shownName(room.name),
      topic: cleanLines(room.topic, maxTopic),
      address: isChatAddress(alias) ? alias : null,
      memberCount: room.summary.mJoinedMemberCount,
      isEncrypted: isMember
          ? client.isEncrypted(room)
          : room.getState(EventTypes.Encryption) != null,
      isSpace: room.isSpace,
    );
  }

  ChatEntry _entryOf(
    MatrixClient client,
    Map<String, Object?> summary,
    String? chatId,
  ) {
    switch (summary['membership']) {
      case 'ban':
        return ChatEntry.banned;
      case 'knock':
        return ChatEntry.asked;
      case 'join':
        return ChatEntry.member;
      case 'invite':
        return ChatEntry.invited;
    }
    if (_work.asked.containsKey(chatId)) return ChatEntry.asked;
    final allowed = summary['allowed_room_ids'];
    final isAllowed =
        allowed is List &&
        client.rooms.any(
          (r) => r.membership == Membership.join && allowed.contains(r.id),
        );
    return switch (summary['join_rule']) {
      'public' => ChatEntry.open,
      'knock' => ChatEntry.ask,
      'knock_restricted' => isAllowed ? ChatEntry.open : ChatEntry.ask,
      'restricted' => isAllowed ? ChatEntry.open : ChatEntry.invitationNeeded,
      'invite' || 'private' => ChatEntry.invitationNeeded,
      _ => ChatEntry.unknown,
    };
  }

  @override
  Future<String> join(RoomLink link) => quietly(() async {
    final client = _signedIn();
    _requireChat(link);
    final known = client.getRoomById(RoomId(link.address));
    if (known?.membership == Membership.join) return known!.id;
    if (known?.membership == Membership.invite) {
      return _accept(client, known!.id);
    }
    return _join(client, link);
  });

  static void _requireChat(RoomLink link) {
    if (!isChatId(link.address) && !isChatAddress(link.address) ||
        !link.servers.every(isServerName)) {
      throw _invalid;
    }
  }

  Future<String> _join(MatrixClient client, RoomLink link) async {
    final id = await client.joinRoom(
      link.address,
      via: link.servers.isEmpty ? null : link.servers,
    );
    if (!isChatId(id)) throw const AccountException(AccountFailure.unexpected);
    await client.sees(
      () => client.getRoomById(id)?.membership == Membership.join,
    );
    if (client.getRoomById(id)?.membership == Membership.join) {
      await _work.removeAsked(id);
    }
    _publish();
    return id;
  }

  @override
  Future<void> askToJoin(RoomLink link, {String? reason}) => quietly(() async {
    final client = _signedIn();
    _requireChat(link);
    final words = checkedText(reason, maxReason);
    final id = await client.knockRoom(
      link.address,
      via: link.servers.isEmpty ? null : link.servers,
      reason: words,
    );
    if (!isChatId(id)) throw const AccountException(AccountFailure.unexpected);
    await _work.removeEnding(id);
    await _work.addAsked(
      id,
      _work.asked[id] ?? (isChatAddress(link.address) ? link.address : null),
    );
    _publish();
  });

  @override
  Future<void> withdraw(String chatId) => quietly(() async {
    final client = _signedIn();
    if (!_work.asked.containsKey(chatId)) throw _notFound;
    try {
      await client.leaveRoom(RoomId(chatId)).timeout(_requestTimeout);
    } on MatrixException catch (e) {
      // Answered or taken back already.
      if (e.error == MatrixError.M_LIMIT_EXCEEDED) rethrow;
    }
    await _work.removeAsked(chatId);
    _publish();
  });

  static Room _invited(MatrixClient client, String chatId) {
    final room = client.getRoomById(RoomId(chatId));
    if (room?.membership != Membership.invite) throw _notFound;
    return room!;
  }

  @override
  Future<String> accept(String chatId) =>
      quietly(() => _accept(_signedIn(), chatId));

  Future<String> _accept(MatrixClient client, String chatId) async {
    final room = _invited(client, chatId);
    final invitation = room.getState(EventTypes.RoomMember, client.userID!);
    final inviter = invitation?.senderId;
    final isDirect = invitation?.content['is_direct'] == true;
    final server = inviter?.domain;
    final id = await _join(
      client,
      RoomLink(
        chatId,
        servers: [if (server != null && isServerName(server)) server],
      ),
    );
    final joined = client.getRoomById(RoomId(id));
    if (isDirect &&
        isUserId(inviter) &&
        joined?.membership == Membership.join &&
        await _isAlone(client, joined!, inviter!)) {
      // Joined it is, and the mark can be missing.
      await client.markDirect(id, inviter).onError<Exception>((_, _) {});
      _publish();
    }
    return id;
  }

  @override
  Future<void> decline(String chatId, {bool ignoreInviter = false}) =>
      quietly(() async {
        final client = _signedIn();
        final room = _invited(client, chatId);
        final inviter = room
            .getState(EventTypes.RoomMember, client.userID!)
            ?.senderId;
        // First, so that no new one comes in between.
        if (ignoreInviter && isUserId(inviter) && inviter != client.userID) {
          await client.setIgnored(inviter!, isIgnored: true);
        }
        await leave(client, room);
      });

  /// Leaves a chat or an invitation, and has it forgotten here and there.
  Future<void> leave(MatrixClient client, Room room) async {
    final id = room.id;
    try {
      await client.leaveRoom(id).timeout(_requestTimeout);
      await client.sees(() => client.getRoomById(id) == null);
    } on MatrixException catch (e) {
      if (!await _isGone(client, room, e)) rethrow;
    }
    if (client.getRoomById(id) case final left?) await client.applyLeave(left);
    await _work.removeChat(id);
    _publish();
    await client
        .forgetRoom(id)
        .timeout(_requestTimeout)
        .onError<Exception>((_, _) {});
    await client.markDirect(id, null).onError<Exception>((_, _) {});
  }

  /// Whether the server refuses to leave because the user is out already.
  static Future<bool> _isGone(
    MatrixClient client,
    Room room,
    MatrixException error,
  ) async => switch (error.error) {
    MatrixError.M_NOT_FOUND || MatrixError.M_UNKNOWN || MatrixError.M_FORBIDDEN
        when room.membership == Membership.join =>
      !(await client.getJoinedRooms().timeout(_requestTimeout))
          .contains(room.id),
    MatrixError.M_NOT_FOUND || MatrixError.M_UNKNOWN => true,
    _ => false,
  };
}
