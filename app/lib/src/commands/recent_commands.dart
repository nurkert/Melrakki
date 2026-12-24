// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../start/local_store.dart';

/// What was used last here, so that it comes first. It ends with the account.
final recentUseProvider = Provider(
  (ref) => RecentUse(ref.watch(localStoreProvider)),
);

/// Holds names of commands and IDs of chats, never what was typed.
final class RecentUse {
  RecentUse(this._store);

  static const _commands = 'recent_commands';
  static const _chats = 'recent_chats';
  static const _most = 12;
  final LocalStore _store;

  /// The newest first.
  List<AppAction> get commands => [
    for (final name in _all(_commands)) ?AppAction.values.asNameMap()[name],
  ];

  /// IDs, the newest first.
  List<String> get chats => _all(_chats);

  void addCommand(AppAction action) => _add(_commands, action.name);
  void addChat(String chatId) => _add(_chats, chatId);

  List<String> _all(String name) => _store[name]?.split('\n') ?? const [];

  void _add(String name, String value) => _store[name] = [
    value,
    ..._all(name).where((other) => other != value).take(_most - 1),
  ].join('\n');
}
