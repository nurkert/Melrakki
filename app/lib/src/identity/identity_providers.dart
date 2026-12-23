// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';

final identityStatusProvider =
    NotifierProvider<_IdentityStatus, IdentityStatus>(_IdentityStatus.new);

final class _IdentityStatus extends Notifier<IdentityStatus> {
  @override
  IdentityStatus build() {
    ref.watch(userIdProvider);
    final identity = ref.watch(accountProvider).ownIdentity;
    final updates = identity.statuses.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return identity.status;
  }
}

/// Whether the page about the user's identity stands before the chats. It
/// comes by itself while this device is not confirmed, until somebody says
/// "later", and goes only when they are done with it.
final identityPageProvider = NotifierProvider<IdentityPage, bool>(
  IdentityPage.new,
);

final class IdentityPage extends Notifier<bool> {
  /// For which state somebody said "later".
  static const _name = 'identity_later';

  @override
  bool build() {
    ref
      ..watch(userIdProvider)
      ..listen(identityStatusProvider, (_, next) {
        if (_isDue(next)) state = true;
      });
    return _isDue(ref.read(identityStatusProvider));
  }

  bool _isDue(IdentityStatus status) =>
      // Somebody has a paper that will not help them.
      status.shownKey == ShownKey.worthless || _isOpen(status);

  bool _isOpen(IdentityStatus status) => switch (status.state) {
    IdentityState.missing ||
    IdentityState.incomplete ||
    IdentityState.unconfirmed =>
      ref.read(localStoreProvider)[_name] != status.state.name,
    // These have a notice above the chats, which nobody loses sight of.
    IdentityState.unknown ||
    IdentityState.changed ||
    IdentityState.confirmed => false,
  };

  void open() => state = true;

  void close() {
    final now = ref.read(identityStatusProvider).state;
    ref.read(localStoreProvider)[_name] = now.name;
    // What the page said about the last key was read.
    unawaited(failureIn(ref.read(accountProvider).ownIdentity.forgetShownKey));
    state = false;
  }
}
