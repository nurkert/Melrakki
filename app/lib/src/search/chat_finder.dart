// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';

/// The search in the open chat.
@immutable
final class FinderView {
  const FinderView({
    required this.chatId,
    this.text = '',
    this.ids = const [],
    this.hasMore = false,
    this.at = -1,
    this.reach,
    this.readiness = SearchReadiness.ready,
    this.isWaiting = false,
    this.hasFailed = false,
    this.isFar = false,
    this.isLoading = false,
  });

  final String chatId;
  final String text;

  /// The messages that match, newest first, and whether there are even more.
  final List<String> ids;
  final bool hasMore;

  /// Which of [ids] is shown, or -1.
  final int at;

  /// Null where nobody knows, as in a chat the user is out of.
  final ChatReach? reach;

  /// Until it is [SearchReadiness.ready], there can be more hits.
  final SearchReadiness readiness;

  /// The answer to what is typed now is not here yet.
  final bool isWaiting;
  final bool hasFailed;

  /// This device has the message, but not in one piece with what is loaded.
  /// Only a deliberate step asks the server for the way there.
  final bool isFar;

  /// Older messages are being loaded.
  final bool isLoading;

  SearchQuery get query => SearchQuery(text);
  String? get id => at < 0 ? null : ids[at];
  bool get hasOlder => at + 1 < ids.length;
  bool get hasNewer => at > 0;

  FinderView copyWith({
    String? text,
    List<String>? ids,
    bool? hasMore,
    int? at,
    ChatReach? Function()? reach,
    SearchReadiness? readiness,
    bool? isWaiting,
    bool? hasFailed,
    bool? isFar,
    bool? isLoading,
  }) => FinderView(
    chatId: chatId,
    text: text ?? this.text,
    ids: ids ?? this.ids,
    hasMore: hasMore ?? this.hasMore,
    at: at ?? this.at,
    reach: reach == null ? this.reach : reach(),
    readiness: readiness ?? this.readiness,
    isWaiting: isWaiting ?? this.isWaiting,
    hasFailed: hasFailed ?? this.hasFailed,
    isFar: isFar ?? this.isFar,
    isLoading: isLoading ?? this.isLoading,
  );
}

/// Null while nobody searches in a chat. Another chat closes it.
final chatFinderProvider = NotifierProvider<ChatFinder, FinderView?>(
  ChatFinder.new,
);

/// A hit to go to. [byHand]: somebody asked for it, so the server may be asked
/// for the way there.
typedef FinderGoal = ({String id, bool byHand});

final class ChatFinder extends Notifier<FinderView?> {
  /// About 300 messages: the server sees each request.
  static const _pages = 10;

  Timer? _timer;
  int _asked = 0;
  int _loading = 0;
  final _goals = StreamController<FinderGoal>.broadcast();

  /// Where the view should go.
  Stream<FinderGoal> get goals => _goals.stream;

  @override
  FinderView? build() {
    final search = ref.watch(accountProvider).search;
    final updates = search.statuses.listen((next) {
      final view = state;
      if (view == null || view.readiness == next.readiness) return;
      state = view.copyWith(readiness: next.readiness);
      // More can be found now.
      if (next.readiness == SearchReadiness.ready) refresh();
    });
    ref
      ..onDispose(() => unawaited(updates.cancel()))
      ..watch(userIdProvider)
      ..onDispose(_stop)
      ..listen(openChatProvider, (_, next) {
        if (state != null && state!.chatId != next) close();
      });
    return null;
  }

  void _stop() {
    _asked++;
    _loading++;
    _timer?.cancel();
  }

  void open(String chatId) {
    if (state?.chatId == chatId) return;
    _stop();
    state = FinderView(chatId: chatId, readiness: _readiness);
  }

  SearchReadiness get _readiness =>
      ref.read(accountProvider).search.status.readiness;

  void close() {
    _stop();
    state = null;
  }

  void search(String text) {
    final view = state;
    if (view == null || view.text == text) return;
    _stop();
    final isTooShort = SearchQuery(text).isTooShort;
    state = isTooShort
        ? FinderView(chatId: view.chatId, text: text, readiness: _readiness)
        // The old hits stay until the new ones are here.
        : view.copyWith(text: text, isWaiting: true, isLoading: false);
    if (isTooShort) return;
    _timer = Timer(AppDurations.typing, () => unawaited(_ask(isNew: true)));
  }

  /// Messages came, went or were changed. The index follows a moment later.
  void refresh() {
    final view = state;
    if (view == null || view.query.isTooShort) return;
    if (_timer?.isActive ?? false) return;
    _timer = Timer(AppDurations.hint, () => unawaited(_ask(isNew: false)));
  }

  /// Hits in a chat that has ended: the index has left it, what is loaded is
  /// still there.
  List<String>? _loaded(FinderView view) {
    final timeline = ref.read(timelineProvider(view.chatId));
    if (!timeline.isOpen || timeline.state.isMember) return null;
    final query = view.query;
    return [
      for (final message in timeline.messages)
        if (searchTextOf(message.content) case final text?
            when query.matches(text))
          message.id,
    ];
  }

  Future<void> _ask({required bool isNew}) async {
    final view = state;
    if (view == null) return;
    final asked = ++_asked;
    final search = ref.read(accountProvider).search;
    ChatHits? hits;
    ChatReach? reach;
    if (_loaded(view) case final ids?) {
      hits = (messageIds: ids, hasMore: false);
    } else {
      try {
        hits = await search.findIn(view.chatId, view.query);
        reach = await search.reachOf(view.chatId);
      } on Object {
        // Said in the bar.
      }
    }
    if (!ref.mounted || asked != _asked) return;
    final now = state!;
    final gone = ref.read(timelineProvider(view.chatId)).gone;
    final ids = [
      for (final id in hits?.messageIds ?? const <String>[])
        if (!gone.contains(id)) id,
    ];
    final kept = isNew ? -1 : ids.indexOf(now.id ?? '');
    // The one that was shown can be deleted: the next older one took its
    // place, and nobody is moved.
    final at = ids.isEmpty
        ? -1
        : isNew || now.at < 0
        ? 0
        : kept >= 0
        ? kept
        : now.at.clamp(0, ids.length - 1);
    state = now.copyWith(
      ids: ids,
      hasMore: hits?.hasMore ?? false,
      at: at,
      reach: () => reach,
      readiness: search.status.readiness,
      isWaiting: false,
      hasFailed:
          hits == null ||
          search.status.readiness == SearchReadiness.unavailable,
      isFar: !isNew && kept >= 0 && now.isFar,
    );
    // Nobody is taken anywhere without having typed or asked for more.
    if (at >= 0 && (isNew || now.at < 0)) _go(byHand: false);
  }

  void _go({required bool byHand}) {
    state = state!.copyWith(isFar: false);
    _goals.add((id: state!.id!, byHand: byHand));
  }

  void older() {
    if (!(state?.hasOlder ?? false)) return;
    state = state!.copyWith(at: state!.at + 1);
    _go(byHand: true);
  }

  void newer() {
    if (!(state?.hasNewer ?? false)) return;
    state = state!.copyWith(at: state!.at - 1);
    _go(byHand: true);
  }

  /// The way to a hit that is far away.
  void goThere() {
    if (state?.id != null) _go(byHand: true);
  }

  void setFar(String id) {
    if (state?.id == id) state = state!.copyWith(isFar: true);
  }

  /// There is no way to this one: somebody has deleted it.
  void skip(String id) {
    final view = state;
    if (view?.id != id) return;
    final ids = [...view!.ids]..remove(id);
    state = view.copyWith(
      ids: ids,
      at: ids.isEmpty ? -1 : view.at.clamp(0, ids.length - 1),
    );
    if (ids.isNotEmpty) _go(byHand: false);
  }

  /// Loads older messages from the server and looks into them. Never by
  /// itself, and it can be stopped.
  Future<void> loadOlder() async {
    final view = state;
    if (view == null || view.isLoading) return;
    final loading = ++_loading;
    state = view.copyWith(isLoading: true);
    final provider = timelineProvider(view.chatId);
    final since = view.reach?.since;
    var pages = 0;
    bool goesOn() => ref.mounted && loading == _loading;
    while (goesOn() && pages < _pages && ref.read(provider).hasOlder) {
      if (ref.read(provider).isLoadingOlder) {
        // The page that somebody scrolled to comes first.
        await Future<void>.delayed(AppDurations.fast);
        continue;
      }
      await ref.read(provider.notifier).loadOlder();
      // The state with the new messages comes a moment later.
      await Future<void>.delayed(Duration.zero);
      if (!goesOn() || ref.read(provider).loadFailure != null) break;
      // What this device had was searched before.
      final oldest = ref.read(provider).messages.lastOrNull?.time;
      if (since == null || oldest == null || oldest.isBefore(since)) pages++;
    }
    if (!goesOn()) return;
    state = state!.copyWith(isLoading: false);
    refresh();
  }

  void stopLoading() {
    _loading++;
    if (state != null) state = state!.copyWith(isLoading: false);
    refresh();
  }
}
