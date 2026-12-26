// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../commands/recent_commands.dart';
import '../media/chosen_files.dart';
import '../media/file_drops.dart';
import '../media/system_files.dart';
import '../polls/poll_drafts.dart';
import '../shared/chat_names.dart';
import '../shared/failure_text.dart';
import '../start/local_store.dart';
import '../start/system_links.dart';
import '../start/waiting_picture.dart';
import 'deletions.dart';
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

/// What this device may keep. It never changes while the vault exists.
final deviceProfileProvider = Provider<DeviceProfile>(
  (_) => throw StateError('the vault is locked'),
);

/// Opens an address in the browser of the system. False if that fails.
final openLinkProvider = Provider<Future<bool> Function(Uri)>(
  (_) => throw StateError('the vault is locked'),
);

/// Lets somebody choose a picture. Null if they did not.
final pickPictureProvider = Provider<Future<Uint8List?> Function()>(
  (_) => throw StateError('the vault is locked'),
);

/// Plays and records. It belongs to no chat, so sound goes on when another one
/// is opened, and ends with the lock.
final playerProvider = Provider<AppPlayer>(
  (_) => throw StateError('the vault is locked'),
);

/// Matrix links that the system gives to the app.
final systemLinksProvider = Provider<SystemLinks>(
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

/// The chats whose name or people match the search, with or without the points
/// and accents of their letters.
final shownChatsProvider = Provider<List<Chat>>((ref) {
  final text = ref.watch(chatSearchProvider);
  final query = SearchQuery(text);
  final words = SearchText.fold(text)
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  final chats = ref.watch(chatsProvider);
  if (words.isEmpty) return chats;
  return [
    for (final chat in chats)
      if ([?chat.name, ...chat.people].join(' ') case final names
          when words.every(SearchText.fold(names).contains) ||
              query.matches(names))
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

  /// Ends the search in the list, unless it [keepsSearch].
  void open(String? id, {bool keepsSearch = false}) {
    if (id != null) {
      ref.read(recentUseProvider).addChat(id);
      if (!keepsSearch) ref.read(chatSearchProvider.notifier).search('');
    }
    state = id;
    ref.read(localStoreProvider)[_name] = id;
    // Whoever comes back to a chat reads it. Last, so that the one that is
    // left is not taken for open.
    ref.read(heldUnreadProvider.notifier).releaseAny();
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

/// The open chat, if it was marked as unread while it was open. It is not read
/// by itself then, until somebody goes to it again.
final heldUnreadProvider = NotifierProvider<HeldUnread, String?>(
  HeldUnread.new,
);

final class HeldUnread extends Notifier<String?> {
  static const _name = 'held_unread';

  @override
  String? build() {
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name];
  }

  void hold(String chatId) => _set(chatId);

  void release(String chatId) {
    if (ref.mounted && state == chatId) _set(null);
  }

  void releaseAny() => _set(null);

  void _set(String? chatId) {
    state = chatId;
    // Locking the app is no reason to read it.
    ref.read(localStoreProvider)[_name] = chatId;
  }
}

final draftsProvider = Provider((ref) {
  final drafts = Drafts(
    ref.watch(accountProvider),
    ref.watch(localStoreProvider),
  );
  ref
    ..onDispose(drafts.close)
    ..listen(chatsProvider, (last, next) {
      final now = {for (final chat in next) chat.id};
      // One that is open can be missing for a moment.
      final open = ref.read(openChatProvider);
      for (final Chat(:id) in last ?? const <Chat>[]) {
        if (id != open && !now.contains(id)) {
          drafts.leaveChat(id);
          ref.read(pollDraftsProvider).leaveChat(id);
        }
      }
    });
  return drafts;
});

/// The forms of polls that are not finished.
final pollDraftsProvider = Provider(
  (ref) => PollDrafts(ref.watch(localStoreProvider)),
);

/// The unsent text of a chat for the list, on one line. Follows what changes
/// while the chat is not open.
final draftPreviewProvider = NotifierProvider.autoDispose
    .family<DraftPreview, String, String>(DraftPreview.new);

final class DraftPreview extends Notifier<String> {
  DraftPreview(this.chatId);

  final String chatId;

  @override
  String build() {
    final drafts = ref.watch(draftsProvider);
    // The open one shows its text in the field.
    if (ref.watch(openChatProvider.select((id) => id == chatId))) return '';
    String read() => drafts.of(chatId).replaceAll(RegExp(r'\s+'), ' ').trim();
    final updates = drafts.changes
        .where((id) => id == chatId)
        .listen((_) => state = read());
    ref.onDispose(updates.cancel);
    return read();
  }
}

final deletionsProvider = Provider(
  (ref) => Deletions(ref.watch(localStoreProvider)),
);

/// Invitations, requests, and what others have ended.
final entriesProvider = NotifierProvider<_CurrentEntries, Entries>(
  _CurrentEntries.new,
);

final class _CurrentEntries extends Notifier<Entries> {
  @override
  Entries build() {
    final directory = ref.watch(accountProvider).directory;
    final updates = directory.entryUpdates.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return directory.entries;
  }
}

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

/// IDs of the people of whom nothing is shown.
final ignoredProvider = NotifierProvider<_Ignored, Set<String>>(_Ignored.new);

final class _Ignored extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final account = ref.watch(accountProvider);
    final updates = account.ignoredUpdates.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return account.ignoredPeople;
  }
}

/// How a chat is called in the list, to compare it with others.
String _nameToCompare(Chat chat) {
  final name = comparableName(chat.shownName);
  return name.isNotEmpty ? name : comparableName(chat.shownPeople.join(', '));
}

/// For chats that are called the same as another one: what tells them apart,
/// by the ID of the chat. The ID of the other person, or else the ID of the
/// chat itself. Never a name of somebody in it: whoever sends an invitation
/// could take the name or the ID of a friend.
final namesakesProvider = Provider<Map<String, String>>((ref) {
  final byName = <String, List<Chat>>{};
  for (final chat in ref.watch(chatsProvider)) {
    (byName[_nameToCompare(chat)] ??= []).add(chat);
  }
  return {
    for (final chats in byName.values)
      if (chats.length > 1)
        for (final chat in chats)
          chat.id: switch (chat.contactId) {
            final id? when chats.where((c) => c.contactId == id).length == 1 =>
              foreignId(id),
            _ => foreignId(chat.id),
          },
  };
});

/// The chat in the list that the keyboard is at.
final focusedChatProvider = NotifierProvider<FocusedChat, String?>(
  FocusedChat.new,
);

final class FocusedChat extends Notifier<String?> {
  @override
  String? build() => null;

  void focus(String chatId) => state = chatId;

  void leave(String chatId) {
    if (ref.mounted && state == chatId) state = null;
  }
}

/// The people the user has a chat with, by their ID.
final contactsProvider = Provider<Map<String, Person>>(
  (ref) => {
    for (final chat in ref.watch(chatsProvider).reversed)
      if (chat.contactId case final id?)
        id: Person(id, chat.people.firstOrNull ?? chat.name ?? id),
  },
);

/// The message to go to in a chat that is being opened.
final jumpProvider = NotifierProvider<Jump, ({String chatId, String id})?>(
  Jump.new,
);

final class Jump extends Notifier<({String chatId, String id})?> {
  @override
  ({String chatId, String id})? build() {
    ref.watch(userIdProvider);
    return null;
  }

  /// Opens the chat, at a message if one is named.
  void open(String chatId, {String? messageId, bool keepsSearch = false}) {
    state = messageId == null ? null : (chatId: chatId, id: messageId);
    ref.read(openChatProvider.notifier).open(chatId, keepsSearch: keepsSearch);
  }

  /// Only one view goes there, and only once.
  String? take(String chatId) {
    if (state?.chatId != chatId) return null;
    final id = state!.id;
    state = null;
    return id;
  }
}

/// The reactions that the user has chosen last, the newest first.
final recentEmojiProvider = Provider(
  (ref) => RecentEmoji(ref.watch(localStoreProvider)),
);

final class RecentEmoji {
  RecentEmoji(this._store);

  static const _name = 'recent_emoji';
  static const _most = 24;
  final LocalStore _store;

  List<String> get all => _store[_name]?.split(' ') ?? const [];

  void add(String symbol) => _store[_name] = [
    symbol,
    ...all.where((other) => other != symbol).take(_most - 1),
  ].join(' ');
}

/// A picture that was chosen for a chat while the app was covered: on a phone
/// the system's chooser can lie on it like another app.
final waitingPictureProvider = Provider<WaitingPicture>(
  (_) => throw StateError('the vault is locked'),
);

/// Files that come from the system or go to it.
final systemFilesProvider = Provider<SystemFiles>(
  (_) => throw StateError('the vault is locked'),
);

/// Files that somebody drags over the window.
final fileDropsProvider = Provider<FileDrops>(
  (_) => throw StateError('the vault is locked'),
);

/// Chosen files that are not sent yet.
final waitingFilesProvider = Provider<WaitingFiles>(
  (_) => throw StateError('the vault is locked'),
);

/// What was typed about a chat and not saved, as long as the app is unlocked.
final chatEditsProvider = Provider<Map<String, ChatEdit>>((ref) {
  ref.watch(userIdProvider);
  return {};
});

final class ChatEdit {
  final name = EditedText();
  final topic = EditedText();

  /// Why somebody is put out, by their ID.
  final reasons = <String, String>{};
}

/// One text that the server has too.
final class EditedText {
  /// Null while the user has not changed it.
  String? text;

  /// What the server had when the user began.
  String? _before;

  void type(String next, {required String now}) {
    if (text == null) {
      if (next == now) return;
      _before = now;
    }
    text = next == now || next == _before ? null : next;
  }

  /// Whether somebody else has changed it since.
  bool isOvertaken(String now) =>
      text != null && now != _before && now.trim() != text!.trim();
}

/// Waits for [action] and returns why it failed, or null.
Future<AccountFailure?> failureIn(Future<void> Function() action) async =>
    (await problemIn(action))?.failure;

/// The same with the reason, where one is known.
Future<AccountException?> problemIn(Future<void> Function() action) async {
  try {
    await action();
    return null;
  } on AccountException catch (e) {
    return e;
  }
}
