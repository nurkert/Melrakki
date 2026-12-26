// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../start/local_store.dart';
import 'system_notices.dart';

// Like the providers of the chats, these exist only while the vault is open.

final systemNoticesProvider = Provider<SystemNotices>(
  (_) => throw StateError('the vault is locked'),
);

/// What this device shows outside the app.
final noticeLevelProvider = NotifierProvider<NoticeLevelSetting, NoticeLevel>(
  NoticeLevelSetting.new,
);

final class NoticeLevelSetting extends Notifier<NoticeLevel> {
  static const _name = 'notice_level';

  @override
  NoticeLevel build() {
    ref.watch(userIdProvider);
    return NoticeLevel.values.asNameMap()[ref.watch(
          localStoreProvider,
        )[_name]] ??
        NoticeLevel.neutral;
  }

  void set(NoticeLevel level) {
    state = level;
    ref.read(localStoreProvider)[_name] = level.name;
  }
}

/// What the system says about notices, null until it has answered.
final noticePermissionProvider =
    NotifierProvider<NoticePermissionState, NoticePermission?>(
      NoticePermissionState.new,
    );

final class NoticePermissionState extends Notifier<NoticePermission?> {
  static const _name = 'notice_asked';

  @override
  NoticePermission? build() {
    ref.watch(userIdProvider);
    // Somebody may come back from the settings of the system.
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(_look()));
    ref.onDispose(lifecycle.dispose);
    unawaited(_look());
    return null;
  }

  SystemNotices get _system => ref.read(systemNoticesProvider);
  LocalStore get _store => ref.read(localStoreProvider);

  Future<void> _look() => _take(_system.permission());

  Future<void> _take(Future<NoticePermission> answer) async {
    final next = await answer;
    if (!ref.mounted) return;
    // Android does not tell "never asked" from "refused for good".
    state = next == NoticePermission.open && _store[_name] == _asked
        ? NoticePermission.refused
        : next;
  }

  static const _asked = 'asked';
  static const _later = 'later';

  /// Whether to offer it above the chats.
  bool get isDue => state == NoticePermission.open && _store[_name] == null;

  /// The system asks, which it does only once.
  Future<void> ask() {
    _store[_name] = _asked;
    return _take(_system.ask());
  }

  Future<void> openSettings() => _system.openSettings();

  /// Not now. It stays possible in the settings.
  void later() {
    _store[_name] = _later;
    ref.notifyListeners();
  }
}

/// Shows and withdraws notices as long as it lives, which is while somebody is
/// signed in and the vault is open.
final noticeCenterProvider = Provider<NoticeCenter?>((ref) {
  final isOver = ref.watch(
    accountStateProvider.select(
      (state) => state == AccountState.signedOut || state == AccountState.ended,
    ),
  );
  if (ref.watch(userIdProvider) == null || isOver) return null;
  final center = NoticeCenter._(ref);
  ref.onDispose(center._close);
  return center;
});

final class NoticeCenter {
  NoticeCenter._(this._ref) {
    _system;
    void watch<T>(ProviderListenable<T> provider, void Function(T) action) =>
        _ref.listen(provider, (_, next) => action(next), fireImmediately: true);
    watch(chatsProvider, (chats) => _keeper.chats = chats);
    watch(
      entriesProvider,
      (entries) => _keeper.invitations = entries.invitations,
    );
    watch(openChatProvider, (_) => _updateWatched());
    watch(identityPageProvider, (_) => _updateWatched());
    watch(noticeLevelProvider, (_) => _updateLevel());
    watch(noticePermissionProvider, (_) => _updateLevel());
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _updateWatched());
    _news = _ref.read(accountProvider).news.listen(_keeper.take);
  }

  final Ref _ref;
  late final SystemNotices _system = _ref.read(systemNoticesProvider);
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<void> _news;
  late final _keeper = NoticeKeeper(show: _show, withdraw: _withdraw);
  late final _ids = _NoticeIds(_ref.read(localStoreProvider));

  /// The words of the language that the app shows.
  AppLocalizations? texts;

  /// The open chat is on the screen, or right behind what lies on it.
  void _updateWatched() {
    final isInFront = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || null => true,
      _ => false,
    };
    _keeper.watched = isInFront && !_ref.read(identityPageProvider)
        ? _ref.read(openChatProvider)
        : null;
  }

  void _updateLevel() => _keeper.level =
      _ref.read(noticePermissionProvider) == NoticePermission.granted
      ? _ref.read(noticeLevelProvider)
      : NoticeLevel.off;

  void _show(Notice notice, NoticeAlert alert) {
    final texts = this.texts;
    if (texts == null) return;
    final names = notice is ChatNotice && notice.chat != null
        ? _ref.read(namesakesProvider)
        : const <String, String>{};
    unawaited(
      _system.show(_ids.show(notice.key), texts.notice(notice, names), alert),
    );
  }

  void _withdraw(String key) {
    if (_ids.end(key) case final id?) unawaited(_system.withdraw(id));
  }

  /// What the notice with this [id] was for: the ID of a chat,
  /// [InvitationNotice.only], [ManyNotice.only], or null if it is unknown.
  String? open(String id) {
    final key = _ids.keyOf(id);
    if (key != null) {
      _ids.end(key);
      unawaited(_system.withdraw(id));
      _keeper.dismissed(key);
    }
    return key;
  }

  /// These chats are not on this device any more. The system may still show
  /// their names and what was written.
  void forget(Set<String> chats) {
    chats.forEach(_withdraw);
    _ids.forget(chats);
  }

  void _close() {
    unawaited(_news.cancel());
    _lifecycle.dispose();
    _keeper.close();
    unawaited(_system.withdrawAll());
  }
}

/// Where they are in the store.
const noticeIdsName = 'notice_ids';

/// Names for the system that say nothing: only when the first notice of a chat
/// was shown, which the system knows anyway. What they stand for lies in the
/// vault, so that a notice from before the lock still leads somewhere.
final class _NoticeIds {
  _NoticeIds(this._store) {
    if (_store[noticeIdsName] case final text?) {
      _keys.addAll((jsonDecode(text) as Map).cast<String, String>());
    }
  }

  static const _most = 40;

  final LocalStore _store;

  /// By ID, the one that was not used for the longest time first.
  final _keys = <String, String>{};

  /// IDs that the system has now. They stay known, however many come.
  final _shown = <String>{};

  String? keyOf(String id) => _keys[id];

  String? _idOf(String key) => [
    for (final MapEntry(key: id, value: other) in _keys.entries)
      if (other == key) id,
  ].firstOrNull;

  /// The ID for a notice that is shown now.
  String show(String key) {
    final id = _idOf(key) ?? _newId();
    _shown.add(id);
    if (_keys.keys.lastOrNull == id) return id;
    _keys
      ..remove(id)
      ..[id] = key;
    if (_keys.length > _most) {
      final unused = _keys.keys.where((id) => !_shown.contains(id)).firstOrNull;
      _keys.remove(unused);
    }
    _store[noticeIdsName] = jsonEncode(_keys);
    return id;
  }

  void forget(Set<String> keys) =>
      _keys.removeWhere((_, key) => keys.contains(key));

  /// The ID of a notice that is over. A click on it may still be on its way.
  String? end(String key) {
    final id = _idOf(key);
    _shown.remove(id);
    return id;
  }

  String _newId() {
    var time = DateTime.now().microsecondsSinceEpoch;
    while (_keys.containsKey(time.toRadixString(36))) {
      time++;
    }
    return time.toRadixString(36);
  }
}

extension NoticeTexts on AppLocalizations {
  /// What the system shows. Nothing in it can be longer than a line or two,
  /// hide something or turn the direction of the text.
  NoticeWords notice(Notice notice, Map<String, String> namesakes) {
    final plain = notice is InvitationNotice
        ? noticeInvitations(notice.count)
        : noticeMessages(notice.count);
    final (title, text) = switch (notice) {
      ChatNotice(chat: null) => (plain, ''),
      ChatNotice(:final count, :final chat?, :final message) => (
        _counted(_name(chat, namesakes[chat.id]), count),
        message == null ? plain : _said(chat, message),
      ),
      InvitationNotice(:final inviterId) => (
        plain,
        inviterId == null ? '' : foreignId(inviterId),
      ),
      ManyNotice(:final chats) => (plain, noticeChats(chats)),
    };
    return (title: title, text: text, plain: plain, kind: noticeKind);
  }

  /// With what tells it apart from another chat of the same name.
  String _name(Chat chat, String? apart) {
    final name = chatName(chat);
    return apart == null ? name : '$name ($apart)';
  }

  String _counted(String name, int count) =>
      count == 1 ? name : noticeCounted(count, name);

  String _said(Chat chat, Message message) {
    final text = cleanName(content(message.content), longest: 200);
    // Nothing of it could be seen.
    if (text.isEmpty) return noticeMessages(1);
    return namesSender(chat, message)
        ? previewFrom(sender(message), text)
        : text;
  }
}
