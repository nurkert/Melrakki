// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../start/local_store.dart';

/// Which voice messages of others were heard on this device. Nobody else is
/// told. It lies in the vault.
///
/// What is older than the first look at this account has no mark: nobody knows
/// what was heard elsewhere.
final heardVoicesProvider = NotifierProvider<HeardVoices, HeardView>(
  HeardVoices.new,
);

@immutable
final class HeardView {
  const HeardView(this._since, this._heard);

  final DateTime _since;

  /// By their ID, with their time, the oldest first.
  final Map<String, int> _heard;

  bool isUnheard(Message message) => switch (message.content) {
    AttachmentContent(kind: AttachmentKind.voice) =>
      !message.isMine &&
          message.time.isAfter(_since) &&
          !_heard.containsKey(message.id),
    _ => false,
  };
}

final class HeardVoices extends Notifier<HeardView> {
  static const _name = 'voices_heard';
  static const _sinceName = 'voices_since';

  /// So many are remembered. Then the oldest ones go, and what is as old as
  /// they are loses its mark.
  static const most = 400;

  LocalStore get _store => ref.read(localStoreProvider);

  /// Takes the marks of messages from before [oldest] out of [store].
  static void forgetBefore(LocalStore store, DateTime oldest) {
    if (store[_name] case final heard?) {
      final limit = oldest.millisecondsSinceEpoch;
      store[_name] = [
        for (final line in heard.split('\n'))
          if ((int.tryParse(line.split(' ').first) ?? 0) >= limit) line,
      ].join('\n');
    }
  }

  /// What was heard so far loses its mark. The marks do not say to which chat
  /// they belong.
  void forgetAll() {
    if (state._heard.isEmpty) return;
    final now = DateTime.now();
    state = HeardView(now, const {});
    _store[_name] = null;
    _store[_sinceName] = '${now.millisecondsSinceEpoch}';
  }

  @override
  HeardView build() {
    final isSignedIn = ref.watch(userIdProvider) != null;
    final stored = int.tryParse(_store[_sinceName] ?? '');
    final since = stored == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(stored);
    if (stored == null && isSignedIn) {
      _store[_sinceName] = '${since.millisecondsSinceEpoch}';
    }
    return HeardView(since, {
      for (final line in _store[_name]?.split('\n') ?? const <String>[])
        if (line.split(' ') case [final time, final id])
          id: int.tryParse(time) ?? 0,
    });
  }

  void hear(Message message) {
    if (!state.isUnheard(message)) return;
    final heard = {
      ...state._heard,
      message.id: message.time.millisecondsSinceEpoch,
    };
    var since = state._since;
    while (heard.length > most) {
      final oldest = heard.keys.first;
      final time = DateTime.fromMillisecondsSinceEpoch(heard.remove(oldest)!);
      if (time.isAfter(since)) since = time;
    }
    state = HeardView(since, heard);
    _store[_name] = [
      for (final MapEntry(:key, :value) in heard.entries) '$value $key',
    ].join('\n');
    _store[_sinceName] = '${since.millisecondsSinceEpoch}';
  }
}
