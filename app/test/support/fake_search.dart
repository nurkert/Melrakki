// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_timeline.dart';

var _hits = 0;

/// A hit, each one a minute older than the one made before it.
SearchHit hit(
  String text, {
  String chatId = 'c0',
  String? messageId,
  String sender = ben,
  bool isNameShared = false,
  DateTime? time,
  MessageContent? content,
}) => SearchHit(
  chatId: chatId,
  messageId: messageId ?? newId('h'),
  senderId: sender,
  senderName: person(sender).name,
  isMine: sender == anna,
  isNameShared: isNameShared,
  time: time ?? DateTime(2026, 3, 3, 12).subtract(Duration(minutes: _hits++)),
  text: text,
  content: content,
);

/// Finds in [hits] what matches, by the rule of the real search. Calls can be
/// delayed and fail, see [FakeCalls].
final class FakeSearch with FakeCalls implements MessageSearch {
  /// Newest first.
  List<SearchHit> hits = [];

  /// So many pages without a hit come first, as the real search can give them.
  int emptyPages = 0;

  /// By chat. Others are complete.
  final reach = <String, ChatReach>{};

  SearchStatus _status = const SearchStatus(SearchReadiness.ready);
  final _statuses = StreamController<SearchStatus>.broadcast();

  @override
  SearchStatus get status => _status;
  set status(SearchStatus value) => _statuses.add(_status = value);

  @override
  Stream<SearchStatus> get statuses => _statuses.stream;

  bool get _isUnavailable => _status.readiness == SearchReadiness.unavailable;

  List<SearchHit> _matching(
    SearchQuery query, {
    String? chatId,
    String? senderId,
  }) => [
    if (!_isUnavailable)
      for (final hit in hits)
        if ((chatId == null || hit.chatId == chatId) &&
            (senderId == null || hit.senderId == senderId) &&
            query.matches(hit.text))
          hit,
  ];

  @override
  Future<SearchPage> find(
    SearchQuery query, {
    String? chatId,
    String? senderId,
    SearchCursor? after,
    int limit = 30,
  }) async {
    // As it was when somebody asked: a slow answer is an old one.
    final all = _matching(query, chatId: chatId, senderId: senderId);
    await call('find ${query.text}');
    final start = after?.position ?? -emptyPages;
    if (start < 0) return SearchPage(const [], next: SearchCursor(start + 1));
    final end = start + limit;
    return SearchPage(
      all.skip(start).take(limit).toList(),
      next: end < all.length ? SearchCursor(end) : null,
    );
  }

  @override
  Future<ChatHits> findIn(String chatId, SearchQuery query) async {
    final all = _matching(query, chatId: chatId);
    await call('findIn $chatId ${query.text}');
    return (
      messageIds: [for (final hit in all.take(1000)) hit.messageId],
      hasMore: all.length > 1000,
    );
  }

  @override
  Future<ChatReach> reachOf(String chatId) async {
    await call('reachOf $chatId');
    return reach[chatId] ?? const ChatReach(isComplete: true);
  }

  Future<void> close() => _statuses.close();
}
