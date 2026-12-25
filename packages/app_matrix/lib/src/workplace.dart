// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart' show isUserId;
import 'media_previews.dart';

/// What a workplace device may take from the server: the chats that the user
/// has chosen there and nothing else. Until one is chosen that is no chat.
///
/// Several barriers use it. [filter] asks the server for less, which protects
/// nothing: servers send invitations and message keys of other chats all the
/// same. [cut] drops the rest before the SDK sees it, and the store refuses to
/// write it, whatever way it came, and to read it, should it be there from
/// before. What does not come with a sync has to be asked for, and [refuses]
/// lets no request about another chat out.
///
/// What is not known here is not kept: a new part of an answer has to be added
/// before it gets through.
final class WorkplaceLimits {
  WorkplaceLimits(
    this.profile, {
    Iterable<String> chosen = const [],
    this.hidesSpaces = false,
  }) : _chosen = Set.unmodifiable(chosen);

  final WorkplaceProfile profile;

  /// Whether the ID of the space that a chosen chat belongs to is cut as well.
  /// Off until the maintainer has decided it. [_withoutSpaces] is the one place
  /// that does it.
  final bool hidesSpaces;

  Set<String> _chosen;

  /// Who is or was in each chosen chat, with the last membership.
  final _members = <String, Map<String, String>>{};

  /// The account's own ID, null while nobody is signed in.
  String? Function() owner = () => null;

  KeptDays get days => profile.days;

  Set<String> get chosen => _chosen;

  /// Holds from the next answer of the server on, also for a request that is
  /// running. Deletes and fetches nothing.
  void choose(Iterable<String> chats) {
    _chosen = Set.unmodifiable(chats);
    _members.removeWhere((chat, _) => !_chosen.contains(chat));
  }

  bool allows(Object? chatId) => _chosen.contains(chatId);

  /// Whether [userId] is the user or somebody who is or was in a chosen chat.
  bool knows(String userId) =>
      userId == owner() || _members.values.any((m) => m.containsKey(userId));

  /// [content] is that of the membership of [userId] in [chatId].
  void noteMember(String chatId, String userId, Map<String, Object?> content) {
    if (!allows(chatId)) return;
    (_members[chatId] ??= {})[userId] = '${content['membership']}';
  }

  void forget(String chatId) => _members.remove(chatId);

  /// The first two are cut down to the chosen chats.
  static const accountData = {
    'm.direct',
    EventTypes.PushRules,
    'm.ignored_user_list',
    ...previewSettings,
  };

  /// For the first request of a session it asks for one message of each chat,
  /// as elsewhere.
  ///
  /// An empty list of chats has to be there: left out, it means all of them.
  /// Members are not loaded late, because with that option the server also
  /// tells of chats without a name that were not asked for.
  Filter filter({required bool isFirst}) => Filter(
    presence: EventFilter(notTypes: ['*']),
    accountData: EventFilter(types: [...accountData]),
    room: RoomFilter(
      rooms: [for (final id in _chosen) RoomId(id)],
      timeline: isFirst ? StateFilter(limit: 1) : null,
    ),
  );

  /// Made anew from the parts that are listed here. [update] stays as it is.
  ///
  /// With [isAnswer] it came from the server just now, and people are counted.
  /// A page of older messages would count those who were there then.
  SyncUpdate cut(SyncUpdate update, {bool isAnswer = false}) {
    final join = <String, JoinedRoomUpdate>{};
    final leave = <String, LeftRoomUpdate>{};
    update.rooms?.join?.forEach((id, room) {
      if (allows(id)) join[id] = _joined(id, room, isAnswer);
    });
    update.rooms?.leave?.forEach((id, room) {
      if (!allows(id)) return;
      leave[id] = LeftRoomUpdate(
        state: _withoutSpaces(room.state),
        timeline: _timeline(room.timeline),
        accountData: room.accountData,
      );
    });
    // Those of this answer are stored only after it.
    final arriving = {
      for (final room in join.values)
        for (final event in _memberships(room)) event.stateKey!,
    };
    bool isKnown(String user) => arriving.contains(user) || knows(user);
    return SyncUpdate(
      nextBatch: update.nextBatch,
      // Never an invitation or a request to join.
      rooms: update.rooms == null
          ? null
          : RoomsUpdate(join: join, leave: leave),
      accountData: update.accountData == null
          ? null
          : [
              for (final data in update.accountData!)
                ?cutAccountData(data, isKnown: isKnown),
            ],
      toDevice: update.toDevice?.where((e) => _takesClosed(e.type)).toList(),
      deviceLists: update.deviceLists == null
          ? null
          : DeviceListsUpdate(
              changed: update.deviceLists!.changed?.where(isKnown).toList(),
              left: update.deviceLists!.left?.where(isKnown).toList(),
            ),
      deviceOneTimeKeysCount: update.deviceOneTimeKeysCount,
      deviceUnusedFallbackKeyTypes: update.deviceUnusedFallbackKeyTypes,
    );
  }

  JoinedRoomUpdate _joined(String id, JoinedRoomUpdate room, bool isAnswer) =>
      JoinedRoomUpdate(
        summary: isAnswer ? _summary(id, room) : room.summary,
        state: _withoutSpaces(room.state),
        timeline: _timeline(room.timeline),
        ephemeral: room.ephemeral,
        accountData: room.accountData,
        unreadNotifications: room.unreadNotifications,
      );

  TimelineUpdate? _timeline(TimelineUpdate? timeline) => timeline == null
      ? null
      : TimelineUpdate(
          events: _withoutSpaces(timeline.events),
          limited: timeline.limited,
          prevBatch: timeline.prevBatch,
        );

  List<MatrixEvent>? _withoutSpaces(List<MatrixEvent>? events) {
    if (!hidesSpaces || events == null) return events;
    final left = <MatrixEvent>[];
    for (final event in events) {
      if (event.type == 'm.space.parent') continue;
      if (event.type != EventTypes.RoomJoinRules) {
        left.add(event);
        continue;
      }
      // Also names the rooms whose members may join, here and as it was before.
      final copy = MatrixEvent.fromJson(event.toJson());
      copy.content = {...copy.content}..remove('allow');
      copy.unsigned = copy.unsigned == null
          ? null
          : ({...copy.unsigned!}..remove('prev_content'));
      left.add(copy);
    }
    return left;
  }

  static Iterable<MatrixEvent> _memberships(JoinedRoomUpdate room) => [
    ...?room.state,
    ...?room.timeline?.events,
  ].where((e) => e.type == EventTypes.RoomMember && e.stateKey != null);

  /// The server counts and names the people of a chat only for those who load
  /// members late. A chat without a name is called after them.
  RoomSummary? _summary(String id, JoinedRoomUpdate room) {
    final given = room.summary;
    final news = _memberships(room);
    if (news.isEmpty ||
        given?.mHeroes != null ||
        given?.mJoinedMemberCount != null ||
        given?.mInvitedMemberCount != null) {
      return given;
    }
    final members = {...?_members[id]};
    for (final event in news) {
      members[event.stateKey!] = '${event.content['membership']}';
    }
    List<String> all(Set<String> memberships) => [
      for (final MapEntry(key: user, value: membership) in members.entries)
        if (memberships.contains(membership)) user,
    ]..sort();
    final joined = all({'join'});
    final invited = all({'invite'});
    var heroes = [...joined, ...invited]..remove(owner());
    if (heroes.isEmpty) heroes = all({'leave', 'ban'})..remove(owner());
    return RoomSummary.fromJson({
      'm.heroes': heroes.take(5).toList(),
      'm.joined_member_count': joined.length,
      'm.invited_member_count': invited.length,
    });
  }

  /// What may be stored of [data], or null if nothing of its kind may be.
  BasicEvent? cutAccountData(
    BasicEvent data, {
    bool Function(String user)? isKnown,
  }) {
    if (!accountData.contains(data.type)) return null;
    final Map<Object?, Object?> content = data.content;
    return BasicEvent(
      type: data.type,
      content: switch (data.type) {
        'm.direct' => {
          for (final MapEntry(key: user, value: chats) in content.entries)
            if (user is String && chats is List && chats.any(allows))
              user: chats.where(allows).toList(),
        },
        EventTypes.PushRules => _rules(content['global'], isKnown ?? knows),
        'm.ignored_user_list' => {
          'ignored_users': {
            if (content['ignored_users'] case final Map<Object?, Object?> users)
              for (final user in users.keys)
                if (isUserId(user)) user! as String: <String, Object?>{},
          },
        },
        _ => {
          for (final name in const ['media_previews', 'invite_avatars'])
            // Whatever else it says is not a yes, and stays none.
            if (content[name] case final value?)
              name: value is String ? value : 'off',
        },
      },
    );
  }

  static const _ruleKinds = [
    'override',
    'content',
    'room',
    'sender',
    'underride',
  ];

  Map<String, Object?> _rules(
    Object? global,
    bool Function(String user) isKnown,
  ) => global is! Map
      ? const {}
      : {
          'global': {
            for (final kind in _ruleKinds)
              if (global[kind] case final List<Object?> rules)
                kind: [
                  for (final rule in rules)
                    if (rule is Map && _namesNobodyElse(rule, isKnown)) rule,
                ],
          },
        };

  /// Whether every chat and person that is named anywhere in a rule belongs
  /// here. A chat can be named by its rule, or by a condition of any other.
  bool _namesNobodyElse(
    Object? part,
    bool Function(String user) isKnown,
  ) => switch (part) {
    {'key': 'room_id', 'pattern': final chat} when !allows(chat) => false,
    {'key': 'sender', 'pattern': final user}
        when user is! String || !isKnown(user) =>
      false,
    final Map<Object?, Object?> map => map.entries.every(
      (e) =>
          _namesNobodyElse(e.key, isKnown) &&
          _namesNobodyElse(e.value, isKnown),
    ),
    final List<Object?> list => list.every((e) => _namesNobodyElse(e, isKnown)),
    final String text when text.startsWith('!') => allows(text),
    final String text when text.startsWith('@') && text.contains(':') =>
      isKnown(text),
    final String text when text.startsWith('#') && text.contains(':') => false,
    _ => true,
  };

  static bool _isComparison(String type) =>
      type.startsWith('m.key.verification.');

  /// As it came. What is inside shows only once it is opened, see [takes].
  static bool _takesClosed(String type) =>
      type == EventTypes.Encrypted || _isComparison(type);

  /// Whether something that a device has sent to this one is handled at all: a
  /// message key only for a chosen chat, and no old one. No secret, whether
  /// somebody has asked for it or not, and no question for one.
  bool takes(ToDeviceEvent event) => switch (event.type) {
    EventTypes.RoomKey => allows(event.content['room_id']),
    EventTypes.Encrypted || EventTypes.Dummy => true,
    final type => _isComparison(type),
  };

  /// Whether a request to [address] is about another chat, the backup of the
  /// message keys or data of the account that is not for this device.
  bool refuses(Uri address) {
    final parts = address.pathSegments;
    String? after(String name) =>
        parts.skipWhile((part) => part != name).elementAtOrNull(1);
    if (parts.contains('room_keys')) return true;
    if (after('rooms') case final chat?) return !allows(chat);
    final data = after('account_data');
    return data != null && !accountData.contains(data);
  }

  /// What this device never sends to others: questions for secrets and old
  /// keys, and answers to them.
  static const unsent = {
    EventTypes.SecretRequest,
    EventTypes.SecretSend,
    EventTypes.RoomKeyRequest,
    EventTypes.ForwardedRoomKey,
  };
}
