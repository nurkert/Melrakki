// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../start/local_store.dart';
import 'drafts.dart';

// These exist only in the container of an open vault, see AppController.

final accountProvider = Provider<ChatAccount>(
  (_) => throw StateError('the vault is locked'),
);

final localStoreProvider = Provider<LocalStore>(
  (_) => throw StateError('the vault is locked'),
);

final accountStateProvider = NotifierProvider<_AccountState, AccountState>(
  _AccountState.new,
);

final class _AccountState extends Notifier<AccountState> {
  @override
  AccountState build() {
    final account = ref.watch(accountProvider);
    final updates = account.states.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return account.state;
  }
}

/// Opens an address in the browser of the system. False if that fails.
final openLinkProvider = Provider<Future<bool> Function(Uri)>(
  (_) => throw StateError('the vault is locked'),
);

/// Whether everything here is closed as soon as the app is left, as on phones.
final closesWhenLeftProvider = Provider<bool>(
  (_) => throw StateError('the vault is locked'),
);

/// Who is signed in. What a person typed or opened ends with the account.
final userIdProvider = Provider<String?>((ref) {
  ref.watch(accountStateProvider);
  return ref.watch(accountProvider).identity?.userId;
});

/// Newest activity first.
final chatsProvider = NotifierProvider<_Chats, List<Chat>>(_Chats.new);

final class _Chats extends Notifier<List<Chat>> {
  @override
  List<Chat> build() {
    final account = ref.watch(accountProvider);
    final updates = account.chatUpdates.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return account.chats;
  }
}

/// What was typed into the search field above the list.
final chatSearchProvider = NotifierProvider<ChatSearch, String>(ChatSearch.new);

final class ChatSearch extends Notifier<String> {
  @override
  String build() {
    ref.watch(userIdProvider);
    return '';
  }

  void search(String text) => state = text;
}

/// The chats whose name or people match the search.
final shownChatsProvider = Provider<List<Chat>>((ref) {
  final words = ref
      .watch(chatSearchProvider)
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  final chats = ref.watch(chatsProvider);
  if (words.isEmpty) return chats;
  return [
    for (final chat in chats)
      if ([?chat.name, ...chat.people].join(' ').toLowerCase() case final names
          when words.every(names.contains))
        chat,
  ];
});

/// The ID of the open chat. It can be ahead of the list for a new chat.
final openChatProvider = NotifierProvider<OpenChat, String?>(OpenChat.new);

final class OpenChat extends Notifier<String?> {
  static const _name = 'open_chat';

  @override
  String? build() {
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name];
  }

  void open(String? id) {
    if (id != null) ref.read(chatSearchProvider.notifier).search('');
    state = id;
    ref.read(localStoreProvider)[_name] = id;
  }

  /// Opens the chat [by] places further down the list, without going round.
  void move(int by) {
    final chats = ref.read(shownChatsProvider);
    if (chats.isEmpty) return;
    final at = chats.indexWhere((chat) => chat.id == state);
    final next = at < 0
        ? (by > 0 ? 0 : chats.length - 1)
        : (at + by).clamp(0, chats.length - 1);
    open(chats[next].id);
  }
}

final draftsProvider = Provider((ref) {
  final drafts = Drafts(ref.watch(localStoreProvider));
  ref.onDispose(drafts.close);
  return drafts;
});

/// The chat whose newest message somebody is looking at right now. It has
/// nothing unread, even before the server knows.
final watchedChatProvider = NotifierProvider<WatchedChat, String?>(
  WatchedChat.new,
);

final class WatchedChat extends Notifier<String?> {
  @override
  String? build() => null;

  void watch(String chatId) => state = chatId;

  void leave(String chatId) {
    if (ref.mounted && state == chatId) state = null;
  }
}

/// Waits for [action] and returns why it failed, or null.
Future<AccountFailure?> failureIn(Future<void> Function() action) async {
  try {
    await action();
    return null;
  } on AccountException catch (e) {
    return e.failure;
  }
}
