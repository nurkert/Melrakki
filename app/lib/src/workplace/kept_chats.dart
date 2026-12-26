// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../media/heard_voices.dart';
import '../media/recording.dart';
import '../notices/notice_center.dart';
import 'kept_notes.dart';

/// The choice of chats, or null on a device of the user's own.
final keptChatsProvider = Provider<KeptChats?>(
  (ref) => ref.watch(accountProvider).keptChats,
);

/// Erases everything on this device, like the lock screen. Locks first.
final eraseDeviceProvider = Provider<Future<void> Function()>(
  (_) => throw StateError('the vault is locked'),
);

/// Keeps messages for fewer days from now on. Locks, and what is too old then
/// goes when the app is opened again.
final shortenDaysProvider = Provider<Future<void> Function(KeptDays days)>(
  (_) => throw StateError('the vault is locked'),
);

/// The IDs of the chosen chats.
final chosenChatsProvider = NotifierProvider<ChosenChats, Set<String>>(
  ChosenChats.new,
);

/// Also lets go of everything the app itself holds about a chat that is not
/// chosen any more, whoever has taken it out.
final class ChosenChats extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final kept = ref.watch(keptChatsProvider);
    if (kept == null) return const {};
    final updates = kept.changes.listen((next) {
      final gone = state.difference(next);
      state = next;
      if (gone.isNotEmpty) unawaited(_forget(kept, gone));
    });
    ref.onDispose(updates.cancel);
    return kept.chosen;
  }

  Future<void> _forget(KeptChats kept, Set<String> gone) async {
    if (gone.contains(ref.read(openChatProvider))) {
      ref.read(openChatProvider.notifier).open(null);
    }
    gone.forEach(ref.read(heldUnreadProvider.notifier).release);
    gone.forEach(ref.read(chatEditsProvider).remove);
    final files = ref.read(waitingFilesProvider);
    if (gone.contains(files.value?.chatId)) files.clear();
    ref.read(noticeCenterProvider)?.forget(gone);
    // They do not say which chat they are from.
    unawaited(ref.read(systemFilesProvider).forgetCopies().onError((_, _) {}));
    ref.read(heardVoicesProvider.notifier).forgetAll();
    final store = ref.read(localStoreProvider);
    await ref.read(recordingProvider.notifier).forget(gone);
    // If it fails, the next start does it before anything opens.
    await forgetOthers(store, kept.chosen, kept.oldest).onError((_, _) {});
  }
}
