// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_account.dart';

/// The choice of a workplace device without a server. Chats that are chosen
/// come into the list of [account], and go from there.
final class FakeKeptChats with FakeCalls implements KeptChats {
  FakeKeptChats(
    this.account, {
    List<ChatName>? names,
    Set<String> chosen = const {},
    this.days = KeptDays.seven,
  }) : names = names ?? [],
       _chosen = {...chosen};

  final FakeAccount account;

  /// What the server says.
  List<ChatName> names;
  final unsent = <String, UnsentWork>{};
  Set<String> _chosen;
  final _changes = StreamController<Set<String>>.broadcast();

  @override
  final KeptDays days;

  @override
  DateTime get oldest => DateTime.now().subtract(Duration(days: days.days));

  @override
  Set<String> get chosen => _chosen;
  set chosen(Set<String> value) => _changes.add(_chosen = value);

  @override
  Stream<Set<String>> get changes => _changes.stream;

  @override
  Future<List<ChatName>> available() async {
    await call('names');
    return names;
  }

  @override
  Future<void> add(String chatId) async {
    await call('add $chatId');
    final chosen = names.firstWhere((chat) => chat.id == chatId);
    this.chosen = {..._chosen, chatId};
    account.chats = [
      ...account.chats,
      chat(chatId, name: chosen.name, people: chosen.people),
    ];
  }

  @override
  Future<UnsentWork> unsentIn(String chatId) async =>
      unsent[chatId] ?? const UnsentWork();

  @override
  Future<void> remove(String chatId, {bool loseUnsent = false}) async {
    await call('remove $chatId');
    if (!loseUnsent && unsent.containsKey(chatId)) {
      throw const AccountException(AccountFailure.unsentMessages);
    }
    chosen = {..._chosen}..remove(chatId);
    account.chats = [
      for (final chat in account.chats)
        if (chat.id != chatId) chat,
    ];
  }
}
