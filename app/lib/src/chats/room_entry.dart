// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_providers.dart';

@immutable
final class RoomEntry {
  const RoomEntry({this.preview, this.isBusy = false, this.problem});

  /// Null until somebody asked for it and the server answered.
  final ChatPreview? preview;
  final bool isBusy;
  final AccountException? problem;
}

/// The way into a chat that somebody has a link to.
final roomEntryProvider = NotifierProvider.autoDispose
    .family<RoomEntryController, RoomEntry, RoomLink>(RoomEntryController.new);

final class RoomEntryController extends Notifier<RoomEntry> {
  RoomEntryController(this.link);

  final RoomLink link;

  /// What the user wants to say to the people inside.
  String reason = '';

  ChatDirectory get _directory => ref.read(accountProvider).directory;

  @override
  RoomEntry build() {
    // An invitation or an answer can arrive while somebody looks at it.
    ref.listen(entriesProvider, (_, _) {
      if (state.preview != null && !state.isBusy) unawaited(look());
    });
    return const RoomEntry();
  }

  Future<bool> _run(Future<void> Function() action) async {
    if (state.isBusy) return false;
    final before = state.preview;
    state = RoomEntry(preview: before, isBusy: true);
    // The chat opens even if the dialog was closed meanwhile.
    final link = ref.keepAlive();
    final problem = await problemIn(action);
    link.close();
    if (!ref.mounted) return false;
    state = RoomEntry(preview: state.preview, problem: problem);
    return problem == null;
  }

  /// Asks the server. Only after a tap: others learn that somebody asks.
  Future<bool> look() => _run(() async {
    final preview = await _directory.preview(link);
    if (ref.mounted) state = RoomEntry(preview: preview, isBusy: true);
  });

  Future<bool> join() => _run(() async {
    final preview = state.preview;
    final id = preview?.chatId;
    final joined = switch (preview?.entry) {
      ChatEntry.member when id != null => id,
      ChatEntry.invited when id != null => await _directory.accept(id),
      _ => await _directory.join(link),
    };
    if (ref.mounted) {
      ref.read(jumpProvider.notifier).open(joined, messageId: link.messageId);
    }
  });

  Future<bool> ask() async {
    final words = reason.trim();
    final isDone = await _run(
      () => _directory.askToJoin(link, reason: words.isEmpty ? null : words),
    );
    if (isDone) await look();
    return isDone;
  }

  Future<bool> withdraw() async {
    final id = state.preview?.chatId ?? link.address;
    final isDone = await _run(() => _directory.withdraw(id));
    if (isDone) await look();
    return isDone;
  }
}
