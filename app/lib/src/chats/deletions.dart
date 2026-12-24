// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../start/local_store.dart';
import 'session_providers.dart';

/// The messages that are deleted as soon as nobody can undo it any more. They
/// are remembered on the device, so that locking the app or a crash in these
/// seconds does not bring one back.
final class Deletions {
  Deletions(this._store);

  static const _prefix = 'deleting:';
  final LocalStore _store;

  /// The open chat and the clean-up after a start can meet at one message.
  final _running = <String>{};

  List<String> of(String chatId) =>
      _store['$_prefix$chatId']?.split('\n') ?? const [];

  void add(String chatId, String messageId) =>
      _store['$_prefix$chatId'] = {...of(chatId), messageId}.join('\n');

  void remove(String chatId, Iterable<String> messageIds) =>
      _store['$_prefix$chatId'] = [
        for (final id in of(chatId))
          if (!messageIds.contains(id)) id,
      ].join('\n');

  /// Deletes [ids], and nothing that was chosen after them: that can still be
  /// undone. Returns why something could not be deleted, which is shown again
  /// then.
  Future<AccountFailure?> finish(
    String chatId,
    ChatTimeline timeline,
    Iterable<String> ids,
  ) async {
    AccountFailure? problem;
    for (final id in [...ids]) {
      if (!of(chatId).contains(id) || !_running.add(id)) continue;
      try {
        final isGone = timeline.state.messages.any(
          (m) => m.id == id && m.content is RedactedContent,
        );
        final failure = isGone
            ? null
            : await failureIn(() => timeline.delete(id));
        // The app is locking. It goes on after that.
        if (failure == AccountFailure.wrongState) return failure;
        problem ??= failure;
        remove(chatId, [id]);
      } finally {
        _running.remove(id);
      }
    }
    return problem;
  }

  /// What was left over when the app was closed. Returns why some of it could
  /// not be deleted.
  Future<AccountFailure?> finishAll(ChatAccount account) async {
    AccountFailure? problem;
    final left = {
      for (final chat in account.chats)
        if (of(chat.id) case final ids when ids.isNotEmpty) chat.id: ids,
    };
    for (final MapEntry(key: chatId, value: ids) in left.entries) {
      try {
        final timeline = await account.openTimeline(chatId);
        try {
          // Also after a refusal: the others have nothing to do with it.
          final failure = await finish(chatId, timeline, ids);
          problem ??= failure;
        } finally {
          await timeline.close();
        }
      } on AccountException {
        // It waits for the next start.
      }
    }
    return problem;
  }
}
