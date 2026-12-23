// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_account.dart';

final _id = RegExp(r'^[@#!][^\s:/]+:[^\s:/]+(:\d+)?$');

bool isUserId(String text) => text.startsWith('@') && _id.hasMatch(text);

/// Finds only what a test has put into [people] and [previews].
final class FakeDirectory with FakeCalls implements ChatDirectory {
  FakeDirectory(this._account);

  final FakeAccount _account;
  final _updates = StreamController<Entries>.broadcast();
  Entries _entries = Entries();

  /// Whom the server knows.
  List<Person> people = [person(ben), person(mira)];

  /// The chats a server knows, by the address or ID in the link.
  final previews = <String, ChatPreview>{};

  /// Who cannot be invited to the next group, and why.
  final notInvited = <String, AccountException>{};

  /// Addresses that a new group cannot have.
  final takenAddresses = <String>{};

  @override
  Entries get entries => _entries;
  set entries(Entries value) {
    if (value == _entries) return;
    _entries = value;
    if (!_updates.isClosed) _updates.add(value);
  }

  @override
  Stream<Entries> get entryUpdates => _updates.stream;

  void _change({
    List<Invitation>? invitations,
    List<JoinRequest>? requests,
    List<ChatEnding>? endings,
  }) => entries = Entries(
    invitations: invitations ?? _entries.invitations,
    requests: requests ?? _entries.requests,
    endings: endings ?? _entries.endings,
  );

  void hideIgnored() => _change(
    invitations: [
      for (final i in _entries.invitations)
        if (!_account.ignoredPeople.contains(i.inviter.id)) i,
    ],
  );

  /// The user is in the chat, so nothing waits for an answer there any more.
  String _enter(Chat chat) {
    _change(
      invitations: [..._entries.invitations.where((e) => e.chatId != chat.id)],
      requests: [..._entries.requests.where((e) => e.chatId != chat.id)],
      endings: [..._entries.endings.where((e) => e.chatId != chat.id)],
    );
    _account.addChat(chat);
    return chat.id;
  }

  Invitation _invitation(String chatId) => _entries.invitations.firstWhere(
    (i) => i.chatId == chatId,
    orElse: () => throw const AccountException.refused(RefusalReason.notFound),
  );

  @override
  Future<List<FoundPerson>> findPeople(String text) async {
    await call('findPeople $text');
    final link = readLink(text);
    final words = text.trim().toLowerCase();
    final id = link is PersonLink ? link.userId : null;
    return [
      if (id != null)
        FoundPerson(
          people.where((p) => p.id == id).firstOrNull ?? person(id),
          isConfirmed: people.any((p) => p.id == id),
        ),
      if (words.isNotEmpty)
        for (final p in people)
          if (p.id != id && '${p.name} ${p.id}'.toLowerCase().contains(words))
            FoundPerson(p),
    ];
  }

  @override
  Future<String> startChat(String userId) async {
    await call('startChat $userId');
    require(
      isUserId(userId) && userId != _account.userId,
      RefusalReason.invalidInput,
    );
    for (final chat in _account.chats) {
      if (chat.isDirect && chat.isEncrypted && chat.contactId == userId) {
        return chat.id;
      }
    }
    final invitation = _entries.invitations
        .where((i) => i.inviter.id == userId && i.isDirect && i.isEncrypted)
        .firstOrNull;
    if (invitation != null) return _enter(_fromInvitation(invitation));
    return _enter(
      chat(newId('direct'), people: [person(userId).name], contactId: userId),
    );
  }

  @override
  Future<CreatedGroup> createGroup(NewGroup group) async {
    await call(
      'createGroup ${group.name} ${group.access.name} '
      '${group.isEncrypted ? 'encrypted' : 'open'} ${group.people.join(' ')}',
    );
    require(group.people.every(isUserId), RefusalReason.invalidInput);
    require(
      !takenAddresses.contains(group.address),
      RefusalReason.addressTaken,
    );
    final failed = {...notInvited}
      ..removeWhere((id, _) => !group.people.contains(id));
    final id = _enter(
      chat(
        newId('group'),
        name: group.name,
        people: [
          for (final id in group.people)
            if (!failed.containsKey(id)) person(id).name,
        ],
        isDirect: false,
        isEncrypted: group.isEncrypted,
      ),
    );
    return CreatedGroup(id, failed);
  }

  static const _web = 'https://matrix.to/#/';

  /// Simpler than the real one, which is tested with odd links.
  @override
  ChatLink? readLink(String text) {
    var link = text.trim();
    var servers = const <String>[];
    if (link.startsWith(_web)) {
      final [path, ...query] = link.substring(_web.length).split('?');
      servers = Uri(query: query.join()).queryParametersAll['via'] ?? const [];
      link = Uri.decodeComponent(path);
    }
    final [address, ...rest] = link.split('/');
    if (!_id.hasMatch(address) || rest.length > 1) return null;
    if (isUserId(address)) return rest.isEmpty ? PersonLink(address) : null;
    return RoomLink(address, servers: servers, messageId: rest.firstOrNull);
  }

  @override
  Uri writeLink(ChatLink link, {LinkForm form = LinkForm.web}) {
    final (address, messageId, servers) = switch (link) {
      PersonLink(:final userId) => (userId, null, const <String>[]),
      RoomLink(:final address, :final messageId, :final servers) => (
        address,
        messageId,
        servers,
      ),
    };
    final via = servers.isEmpty
        ? ''
        : '?${servers.map((s) => 'via=$s').join('&')}';
    String escaped(String text) =>
        Uri.encodeComponent(text).replaceAll('%3A', ':');
    if (form == LinkForm.web) {
      return Uri.parse(
        [
          '$_web${escaped(address)}',
          if (messageId != null) '/${escaped(messageId)}',
          via,
        ].join(),
      );
    }
    final kind = switch (address[0]) {
      '@' => 'u',
      '#' => 'r',
      _ => 'roomid',
    };
    return Uri.parse(
      [
        'matrix:$kind/${escaped(address.substring(1))}',
        if (messageId != null) '/e/${escaped(messageId.substring(1))}',
        via,
      ].join(),
    );
  }

  @override
  Future<RoomLink> linkTo(String chatId, {String? messageId}) async {
    await call('linkTo $chatId $messageId');
    require(_isMember(chatId), RefusalReason.notFound);
    return RoomLink(chatId, servers: ['example.org'], messageId: messageId);
  }

  bool _isMember(String? chatId) => _account.chats.any((c) => c.id == chatId);

  ChatPreview _known(RoomLink link) =>
      previews[link.address] ??
      (throw const AccountException.refused(RefusalReason.notFound));

  /// How the user gets in now, after what has happened since.
  ChatEntry _entryTo(ChatPreview chat) {
    final id = chat.chatId ?? chat.link.address;
    return _isMember(id)
        ? ChatEntry.member
        : _entries.invitations.any((i) => i.chatId == id)
        ? ChatEntry.invited
        : _entries.requests.any((r) => r.chatId == id)
        ? ChatEntry.asked
        : chat.entry;
  }

  @override
  Future<ChatPreview> preview(RoomLink link) async {
    await call('preview ${link.address}');
    final known = _known(link);
    return ChatPreview(
      link: link,
      entry: _entryTo(known),
      chatId: known.chatId,
      name: known.name,
      topic: known.topic,
      address: known.address,
      memberCount: known.memberCount,
      isEncrypted: known.isEncrypted,
      isReadableByEverybody: known.isReadableByEverybody,
      isSpace: known.isSpace,
    );
  }

  @override
  Future<String> join(RoomLink link) async {
    await call('join ${link.address}');
    final known = _known(link);
    final id = known.chatId ?? link.address;
    final entry = _entryTo(known);
    if (entry == ChatEntry.member) return id;
    require(switch (entry) {
      ChatEntry.open || ChatEntry.invited || ChatEntry.unknown => true,
      _ => false,
    });
    return _enter(
      chat(
        id,
        name: known.name,
        people: const [],
        isDirect: false,
        isEncrypted: known.isEncrypted ?? false,
      ),
    );
  }

  @override
  Future<void> askToJoin(RoomLink link, {String? reason}) async {
    await call('askToJoin ${link.address} $reason');
    final known = _known(link);
    final entry = _entryTo(known);
    if (entry == ChatEntry.asked) return;
    require(entry == ChatEntry.ask);
    final id = known.chatId ?? link.address;
    _change(
      requests: [
        ..._entries.requests,
        JoinRequest(id, name: known.name),
      ],
      endings: [..._entries.endings.where((e) => e.chatId != id)],
    );
  }

  @override
  Future<void> withdraw(String chatId) async {
    await call('withdraw $chatId');
    _change(requests: [..._entries.requests.where((r) => r.chatId != chatId)]);
  }

  static Chat _fromInvitation(Invitation invitation) => chat(
    invitation.chatId,
    name: invitation.name,
    people: [invitation.inviter.name],
    isDirect: invitation.isDirect,
    contactId: invitation.isDirect ? invitation.inviter.id : null,
    isEncrypted: invitation.isEncrypted,
  );

  @override
  Future<String> accept(String chatId) async {
    await call('accept $chatId');
    return _enter(_fromInvitation(_invitation(chatId)));
  }

  @override
  Future<void> decline(String chatId, {bool ignoreInviter = false}) async {
    await call('decline $chatId $ignoreInviter');
    final invitation = _invitation(chatId);
    _change(
      invitations: [..._entries.invitations.where((i) => i != invitation)],
    );
    if (ignoreInviter) await _account.ignore(invitation.inviter.id);
  }

  @override
  Future<void> dismissEnding(String chatId) async {
    await call('dismissEnding $chatId');
    _change(endings: [..._entries.endings.where((e) => e.chatId != chatId)]);
  }

  Future<void> close() => _updates.close();
}
