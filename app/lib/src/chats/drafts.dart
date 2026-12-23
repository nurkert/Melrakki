// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import '../start/local_store.dart';

/// The unsent text in the field of each chat.
final class Drafts {
  Drafts(this._store);

  static const _prefix = 'draft:';
  final LocalStore _store;
  final _sent = StreamController<SentDraft>.broadcast(sync: true);

  String of(String chatId) => _store['$_prefix$chatId'] ?? '';
  void keep(String chatId, String text) => _store['$_prefix$chatId'] = text;

  /// Every text that waits somewhere.
  List<String> get all => _store.all(_prefix);

  /// Texts that are stored as messages, for a field that still shows one.
  Stream<SentDraft> get sent => _sent.stream;

  /// [text] is a message now, so it is no draft any more. This is said where
  /// the message is stored, because the field may be gone by then: the chat was
  /// closed, or the app is locking.
  void onSent(String chatId, String text) {
    keep(chatId, withoutSent(of(chatId), text));
    if (!_sent.isClosed) _sent.add((chatId: chatId, text: text));
  }

  Future<void> close() => _sent.close();
}

typedef SentDraft = ({String chatId, String text});

/// Somebody may have typed on while [sent] was being stored.
String withoutSent(String draft, String sent) =>
    draft.startsWith(sent) ? draft.substring(sent.length) : draft;
