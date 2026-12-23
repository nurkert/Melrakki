// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// These are compared to find out whether something has changed: a field that
/// is left out would keep an old value on the screen.
void main() {
  const ben = Person('@ben:example.org', 'Ben');
  const kim = Person('@kim:example.org', 'Kim');

  /// All different, and each equal to itself made again.
  void differs(String name, List<Object> Function() make) => test(name, () {
    final values = make();
    final again = make();
    for (var i = 0; i < values.length; i++) {
      for (var j = 0; j < values.length; j++) {
        expect(values[i] == again[j], i == j, reason: '$i and $j');
      }
      expect(values[i].hashCode, again[i].hashCode, reason: '$i');
    }
  });

  differs('a member', () {
    ChatMember member({
      Person person = ben,
      MemberState state = MemberState.joined,
      ChatRole role = ChatRole.member,
      Set<ChatRole> roles = const {},
    }) => ChatMember(person: person, state: state, role: role, roles: roles);
    ChatMember can({
      bool isMe = false,
      String? reason,
      bool invite = false,
      bool remove = false,
      bool ban = false,
      bool unban = false,
    }) => ChatMember(
      person: ben,
      state: MemberState.joined,
      role: ChatRole.member,
      isMe: isMe,
      reason: reason,
      canInvite: invite,
      canRemove: remove,
      canBan: ban,
      canUnban: unban,
    );
    return [
      member(),
      member(person: kim),
      member(state: MemberState.banned),
      member(role: ChatRole.admin),
      member(roles: {ChatRole.admin}),
      member(roles: {ChatRole.moderator}),
      can(isMe: true),
      can(reason: 'x'),
      can(invite: true),
      can(remove: true),
      can(ban: true),
      can(unban: true),
    ];
  });

  differs(
    'rights',
    () => [
      SettingsRights(),
      SettingsRights(canInvite: true),
      SettingsRights(canSetName: true),
      SettingsRights(canSetTopic: true),
      SettingsRights(canSetPicture: true),
      SettingsRights(canTurnOnEncryption: true),
      SettingsRights(accesses: {ChatAccess.invited}),
      SettingsRights(accesses: {ChatAccess.everybody}),
      SettingsRights(histories: {ChatHistory.everything}),
      SettingsRights(histories: {ChatHistory.sinceJoined}),
    ],
  );

  differs(
    'settings',
    () => [
      ChatSettingsState(),
      ChatSettingsState(isMember: false),
      ChatSettingsState(name: 'x'),
      ChatSettingsState(topic: 'x'),
      ChatSettingsState(address: 'x'),
      ChatSettingsState(pictureId: 'x'),
      ChatSettingsState(isEncrypted: true),
      ChatSettingsState(access: ChatAccess.everybody),
      ChatSettingsState(history: ChatHistory.sinceJoined),
      ChatSettingsState(role: ChatRole.admin),
      ChatSettingsState(isOnlyAdmin: true),
      ChatSettingsState(memberCount: 1),
      ChatSettingsState(hasAllMembers: true),
      ChatSettingsState(rights: SettingsRights(canInvite: true)),
      ChatSettingsState(
        members: [
          ChatMember(
            person: ben,
            state: MemberState.joined,
            role: ChatRole.member,
          ),
        ],
      ),
    ],
  );

  differs('an invitation', () {
    Invitation invitation({
      String chat = 'a',
      Person inviter = ben,
      String? name,
      String? topic,
      bool isDirect = false,
      bool isEncrypted = false,
      bool isSpace = false,
      bool wasAskedFor = false,
    }) => Invitation(
      chatId: chat,
      inviter: inviter,
      name: name,
      topic: topic,
      isDirect: isDirect,
      isEncrypted: isEncrypted,
      isSpace: isSpace,
      wasAskedFor: wasAskedFor,
    );
    ChatEnding ending({
      String chat = 'a',
      EndingKind kind = EndingKind.removed,
      String? name,
      Person by = ben,
      String? reason,
      int year = 2026,
    }) => ChatEnding(
      chatId: chat,
      kind: kind,
      name: name,
      by: by,
      reason: reason,
      time: DateTime.utc(year),
    );
    return [
      invitation(),
      invitation(chat: 'b'),
      invitation(inviter: kim),
      invitation(name: 'x'),
      invitation(topic: 'x'),
      invitation(isDirect: true),
      invitation(isEncrypted: true),
      invitation(isSpace: true),
      invitation(wasAskedFor: true),
      Entries(invitations: [invitation()]),
      Entries(requests: const [JoinRequest('a')]),
      Entries(requests: const [JoinRequest('a', name: 'x')]),
      Entries(endings: [ending()]),
      ending(),
      ending(chat: 'b'),
      ending(kind: EndingKind.banned),
      ending(name: 'x'),
      ending(by: kim),
      ending(reason: 'x'),
      ending(year: 2027),
      Entries(),
    ];
  });

  differs(
    'people and links',
    () => [
      const FoundPerson(ben),
      const FoundPerson(kim),
      const FoundPerson(ben, isConfirmed: false),
      PersonLink(ben.id),
      PersonLink(kim.id),
      RoomLink('#a:b.org'),
      RoomLink('#a:b.org', servers: const ['b.org']),
      RoomLink('#a:b.org', messageId: r'$x'),
    ],
  );

  test('links and errors do not print an address', () {
    expect(
      '${PersonLink(ben.id)} ${RoomLink('#a:b.org')}',
      'PersonLink RoomLink',
    );
    expect(
      '${const AccountException.refused(RefusalReason.notFound)}',
      'AccountException(refused, notFound)',
    );
  });

  test('a public group says whether it is encrypted, others are', () {
    const group = NewGroup(name: 'x', canAsk: true);
    expect(group.isEncrypted, isTrue);
    expect(group.access, ChatAccess.askOrInvited);
    expect(const NewGroup(name: 'x').access, ChatAccess.invited);
    const public = NewGroup.public(name: 'x', isEncrypted: false);
    expect(public.access, ChatAccess.everybody);
    expect(public.isEncrypted, isFalse);
  });
}
