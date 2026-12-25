// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../home/chat_tile.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'hit_text.dart';
import 'search_controller.dart';

/// What fits to the text above the list: chats by their name at once, and
/// messages a moment later.
class SearchResultsView extends ConsumerStatefulWidget {
  const SearchResultsView({
    super.key,
    required this.isNarrow,
    required this.scroll,
    required this.results,
    required this.onLeave,
    required this.onType,
  });

  final bool isNarrow;
  final ScrollController scroll;

  /// Around the results. The arrow keys go through what is in it.
  final FocusNode results;

  /// The keyboard goes back to the field.
  final VoidCallback onLeave;

  /// Somebody types on: the character goes to the field. Null for Backspace.
  final ValueChanged<String?> onType;

  /// Moves the keyboard by one result. Without one it goes to the first.
  static bool moveIn(FocusNode results, int by) {
    // Children are attached in the order they were built, not as they lie.
    final all = results.traversalDescendants.toList()
      ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
    final at = all.indexWhere((node) => node.hasPrimaryFocus);
    final next = at < 0 ? 0 : at + by;
    if (next < 0 || next >= all.length) return false;
    all[next].requestFocus();
    unawaited(
      Scrollable.ensureVisible(
        all[next].context!,
        alignmentPolicy: by > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ),
    );
    return true;
  }

  @override
  ConsumerState<SearchResultsView> createState() => _SearchResultsViewState();
}

class _SearchResultsViewState extends ConsumerState<SearchResultsView> {
  static const _mostChats = 5;

  /// For this text only.
  String? _showsAllFor;

  /// Keys that write nothing also come as characters.
  static final _control = RegExp(r'^[\x00-\x1F\x7F]*$');

  /// Then it is a shortcut.
  static bool get _isHeld {
    final keys = HardwareKeyboard.instance;
    return keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        SearchResultsView.moveIn(node, 1);
      case LogicalKeyboardKey.arrowUp:
        if (!SearchResultsView.moveIn(node, -1)) widget.onLeave();
      case LogicalKeyboardKey.escape:
        widget.onLeave();
      case LogicalKeyboardKey.backspace when !_isHeld:
        widget.onType(null);
      default:
        final character = event.character;
        if (_isHeld || character == null || _control.hasMatch(character)) {
          return KeyEventResult.ignored;
        }
        widget.onType(character);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final typed = ref.watch(chatSearchProvider);
    final chats = ref.watch(shownChatsProvider);
    final view = ref.watch(searchResultsProvider);
    final openId = ref.watch(openChatProvider);
    // Deleted for the eye, while that can still be undone.
    final gone = openId == null
        ? const <String>{}
        : ref.watch(timelineProvider(openId).select((v) => v.gone));
    final hits = [
      for (final hit in view.hits)
        if (hit.chatId != openId || !gone.contains(hit.messageId)) hit,
    ];
    final now = DateTime.now();
    final isLong = !SearchQuery(typed).isTooShort;
    final shown = _showsAllFor == typed
        ? chats.length
        : math.min(chats.length, _mostChats);
    final isEmpty =
        chats.isEmpty && hits.isEmpty && !view.isWaiting && !view.isUnavailable;

    Widget line(String text, {Widget? action}) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
          ?action,
        ],
      ),
    );

    // Built one by one while scrolling.
    final items = <(Object, Widget Function())>[
      if (chats.isNotEmpty) ...[
        ('chats', () => AppSectionLabel(texts.chats)),
        for (final chat in chats.take(shown))
          (
            chat.id,
            () => ChatTile(chat: chat, isNarrow: widget.isNarrow, now: now),
          ),
        if (shown < chats.length)
          (
            'all',
            () => Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                label: texts.searchAllChats(chats.length),
                kind: AppButtonKind.quiet,
                onPressed: () => setState(() => _showsAllFor = typed),
              ),
            ),
          ),
      ],
      if (hits.isNotEmpty) ...[
        ('messages', () => AppSectionLabel(texts.searchMessages)),
        for (final hit in hits)
          ((hit.chatId, hit.messageId), () => _hit(texts, hit, view, now)),
      ],
      if (isEmpty)
        (
          'nothing',
          () => Semantics(
            liveRegion: true,
            child: line(isLong ? texts.searchNothing : texts.searchTooShort),
          ),
        ),
      if (view.isUnavailable)
        ('unavailable', () => line(texts.searchUnavailable))
      else if (view.readiness == SearchReadiness.preparing)
        ('preparing', () => line(texts.searchPreparing))
      else if (view.readiness == SearchReadiness.behind)
        ('behind', () => line(texts.searchBehind))
      else if (isLong && (!view.isWaiting || hits.isNotEmpty))
        ('reach', () => line(texts.searchLocal)),
    ];
    return Focus(
      focusNode: widget.results,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: texts.search,
        child: NotificationListener<Notification>(
          onNotification: (event) {
            final metrics = switch (event) {
              ScrollUpdateNotification(:final metrics) => metrics,
              // Also where all of them fit, so that nobody can scroll.
              ScrollMetricsNotification(:final metrics) => metrics,
              _ => null,
            };
            if (metrics != null &&
                metrics.extentAfter < metrics.viewportDimension) {
              unawaited(ref.read(searchResultsProvider.notifier).loadMore());
            }
            return false;
          },
          child: ListView.separated(
            controller: widget.scroll,
            padding: EdgeInsets.fromLTRB(8, 0, 8, widget.isNarrow ? 28 : 12),
            itemCount: items.length,
            findItemIndexCallback: (key) {
              final i = items.indexWhere((item) => ValueKey(item.$1) == key);
              return i < 0 ? null : i;
            },
            separatorBuilder: (_, _) => const SizedBox(height: 2),
            itemBuilder: (context, i) =>
                KeyedSubtree(key: ValueKey(items[i].$1), child: items[i].$2()),
          ),
        ),
      ),
    );
  }

  Widget _hit(
    AppLocalizations texts,
    SearchHit hit,
    SearchView view,
    DateTime now,
  ) {
    final chat = ref
        .read(chatsProvider)
        .where((c) => c.id == hit.chatId)
        .firstOrNull;
    final name = texts.chatName(chat);
    final who = cleanPersonName(hit.senderName, hit.senderId);
    final sender = hit.isMine
        ? texts.you
        : who.isEmpty || hit.isNameShared
        ? texts.person(who, hit.senderId)
        : foreignName(who);
    // In a chat with one person only the own ones need a word about it.
    final names = hit.isMine || !(chat?.isDirect ?? false);
    final (text: words, found: marks) = hitText(hit.text, view.query!);
    final (text, start) = texts.hit(hit.content, words);
    final found = [
      for (final mark in marks)
        TextRange(start: mark.start + start, end: mark.end + start),
    ];
    return AppSearchHit(
      avatar: ChatAvatar(
        chat: chat,
        id: hit.chatId,
        size: widget.isNarrow ? 52 : 40,
      ),
      name: name,
      address: ref.watch(namesakesProvider.select((n) => n[hit.chatId])),
      time: texts.listTime(context, hit.time, now),
      sender: names ? texts.previewFrom(sender, '') : '',
      text: text,
      found: found,
      selected:
          !widget.isNarrow &&
          view.openId == hit.messageId &&
          ref.watch(openChatProvider) == hit.chatId,
      label: texts.searchHitSpoken(
        name,
        sender,
        texts.listTimeSpoken(hit.time, now) ??
            texts.moment(context, hit.time, now),
        text,
      ),
      onPressed: () => ref.read(searchResultsProvider.notifier).open(hit),
    );
  }
}
