// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';

/// What the search above the list found in messages.
@immutable
final class SearchView {
  const SearchView({
    this.query,
    this.hits = const [],
    this.next,
    this.isWaiting = false,
    this.hasFailed = false,
    this.readiness = SearchReadiness.ready,
    this.openId,
  });

  /// What [hits] belong to. While somebody types they are of the text before,
  /// so that nothing flickers. Null without a text that can be looked for.
  final SearchQuery? query;
  final List<SearchHit> hits;
  final SearchCursor? next;

  /// The answer to what is typed now is not here yet.
  final bool isWaiting;
  final bool hasFailed;
  final SearchReadiness readiness;

  /// The message that was opened last from here.
  final String? openId;

  bool get isUnavailable =>
      hasFailed || readiness == SearchReadiness.unavailable;

  SearchView copyWith({
    bool? isWaiting,
    bool? hasFailed,
    SearchReadiness? readiness,
    String? openId,
  }) => SearchView(
    query: query,
    hits: hits,
    next: next,
    isWaiting: isWaiting ?? this.isWaiting,
    hasFailed: hasFailed ?? this.hasFailed,
    readiness: readiness ?? this.readiness,
    openId: openId ?? this.openId,
  );
}

final searchResultsProvider = NotifierProvider<SearchResults, SearchView>(
  SearchResults.new,
);

final class SearchResults extends Notifier<SearchView> {
  static const _page = 30;

  Timer? _timer;

  /// Counts up, so that a late answer to an older question is dropped.
  int _asked = 0;
  Completer<void>? _answer;

  MessageSearch get _search => ref.read(accountProvider).search;

  @override
  SearchView build() {
    final search = ref.watch(accountProvider).search;
    ref.watch(userIdProvider);
    final updates = search.statuses.listen((next) {
      final isReady =
          next.readiness == SearchReadiness.ready &&
          state.readiness != SearchReadiness.ready;
      state = state.copyWith(readiness: next.readiness);
      // More can be found now.
      if (isReady) _askAgain(Duration.zero);
    });
    ref
      ..onDispose(() {
        _asked++;
        _timer?.cancel();
        _finish();
        unawaited(updates.cancel());
      })
      ..listen(chatSearchProvider, (_, next) => _onText(next))
      // Something was written, changed or deleted. The index follows a moment
      // later.
      ..listen(chatsProvider, (_, _) => _askAgain(AppDurations.hint));
    final text = ref.read(chatSearchProvider);
    if (text.isNotEmpty) scheduleMicrotask(() => _onText(text));
    return SearchView(readiness: search.status.readiness);
  }

  void _finish() {
    if (_answer case final answer? when !answer.isCompleted) answer.complete();
    _answer = null;
  }

  void _onText(String text) {
    if (!ref.mounted) return;
    _asked++;
    _timer?.cancel();
    if (SearchQuery(text).isTooShort) {
      _finish();
      state = SearchView(readiness: state.readiness);
      return;
    }
    _answer ??= Completer();
    state = state.copyWith(isWaiting: true);
    _timer = Timer(AppDurations.typing, () => unawaited(_ask()));
  }

  void _askAgain(Duration delay) {
    // The next one takes everything with it.
    if (_timer?.isActive ?? false) return;
    if (SearchQuery(ref.read(chatSearchProvider)).isTooShort) return;
    _timer = Timer(delay, () => unawaited(_ask()));
  }

  /// At least [limit] hits, if there are so many: a page can be empty although
  /// there are more behind it.
  Future<SearchPage> _find(
    SearchQuery query, {
    SearchCursor? after,
    required int limit,
    required int asked,
  }) async {
    final hits = <SearchHit>[];
    var next = after;
    do {
      final page = await _search.find(
        query,
        after: next,
        limit: limit - hits.length,
      );
      hits.addAll(page.hits);
      next = page.next;
    } while (next != null &&
        hits.length < limit &&
        ref.mounted &&
        asked == _asked);
    return SearchPage(hits, next: next);
  }

  Future<void> _ask() async {
    final asked = ++_asked;
    final query = SearchQuery(ref.read(chatSearchProvider));
    // Whoever has scrolled keeps what is there.
    final count = state.query == query ? state.hits.length : 0;
    SearchPage? page;
    try {
      page = await _find(
        query,
        limit: count < _page ? _page : count,
        asked: asked,
      );
    } on Object {
      // Said below the chats, which are not affected.
    }
    if (!ref.mounted || asked != _asked) return;
    state = SearchView(
      query: query,
      hits: page?.hits ?? const [],
      next: page?.next,
      hasFailed: page == null,
      readiness: _search.status.readiness,
      openId: state.openId,
    );
    _finish();
  }

  Future<void> loadMore() async {
    final SearchView(:query, :next, :isWaiting) = state;
    if (query == null || next == null || isWaiting) return;
    final asked = ++_asked;
    state = state.copyWith(isWaiting: true);
    SearchPage? page;
    try {
      page = await _find(query, after: next, limit: _page, asked: asked);
    } on Object {
      // What is there stays.
    }
    if (!ref.mounted || asked != _asked) return;
    final known = {for (final hit in state.hits) (hit.chatId, hit.messageId)};
    state = SearchView(
      query: query,
      hits: [
        ...state.hits,
        for (final hit in page?.hits ?? const <SearchHit>[])
          if (known.add((hit.chatId, hit.messageId))) hit,
      ],
      next: page?.next,
      readiness: state.readiness,
      openId: state.openId,
    );
  }

  /// The hits for what is typed now, once they are here.
  Future<List<SearchHit>> current() async {
    await _answer?.future;
    return ref.mounted ? state.hits : const [];
  }

  /// Goes to a hit. The search stays, so that the next one is a step away.
  void open(SearchHit hit) {
    ref
        .read(jumpProvider.notifier)
        .open(hit.chatId, messageId: hit.messageId, keepsSearch: true);
    state = state.copyWith(openId: hit.messageId);
  }
}
