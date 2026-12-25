// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../identity/identity_note.dart';
import '../media/sound_views.dart';
import '../notices/notices_dialog.dart';
import '../people/requests.dart';
import '../search/search_controller.dart';
import '../search/search_results.dart';
import '../shared/action_button.dart';
import '../sign_in/browser_sign_in_controller.dart';
import '../sign_in/browser_steps.dart';
import '../workplace/kept_chats.dart';
import 'account_dialog.dart';
import 'chat_tile.dart';
import 'chat_toast.dart';

class ChatList extends ConsumerStatefulWidget {
  const ChatList({super.key, required this.searchFocus});

  final FocusNode searchFocus;

  @override
  ConsumerState<ChatList> createState() => _ChatListState();
}

class _ChatListState extends ConsumerState<ChatList> {
  late final _search = TextEditingController(
    text: ref.read(chatSearchProvider),
  );
  final _scroll = ScrollController();

  /// Another list, so that the first one is where it was after a search.
  final _searchScroll = ScrollController();
  final _results = FocusNode();
  late Timer _midnight;

  @override
  void initState() {
    super.initState();
    _waitForMidnight();
  }

  /// "Today" becomes "Yesterday" without anything else happening.
  void _waitForMidnight() {
    final now = DateTime.now();
    _midnight = Timer(
      DateTime(now.year, now.month, now.day + 1, 0, 0, 1).difference(now),
      () => setState(_waitForMidnight),
    );
  }

  @override
  void dispose() {
    _midnight.cancel();
    _search.dispose();
    _scroll.dispose();
    _searchScroll.dispose();
    _results.dispose();
    super.dispose();
  }

  void _toTop() {
    final scroll = _isSearching ? _searchScroll : _scroll;
    if (!scroll.hasClients) return;
    final duration = AppTheme.of(context).duration(AppDurations.slow);
    if (duration == Duration.zero) return scroll.jumpTo(0);
    unawaited(
      scroll.animateTo(0, duration: duration, curve: Curves.easeOutCubic),
    );
  }

  bool get _isSearching => ref.read(chatSearchProvider).trim().isNotEmpty;

  Future<void> _openFirst() async {
    final first = ref.read(shownChatsProvider).firstOrNull;
    if (first != null) {
      ref.read(openChatProvider.notifier).open(first.id);
      return _toComposer();
    }
    // Messages come a moment after the last key.
    final typed = ref.read(chatSearchProvider);
    final results = ref.read(searchResultsProvider.notifier);
    final hit = (await results.current()).firstOrNull;
    if (!mounted || hit == null || ref.read(chatSearchProvider) != typed) {
      return;
    }
    results.open(hit);
  }

  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    final composing = _search.value.composing;
    return event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowDown &&
            (!composing.isValid || composing.isCollapsed) &&
            _isSearching &&
            SearchResultsView.moveIn(_results, 1)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// The keyboard was at a result.
  void _typeOn(String? character) {
    final text = character == null
        ? _search.text.characters.skipLast(1).string
        : '${_search.text}$character';
    widget.searchFocus.requestFocus();
    // At once: a field that gets the keyboard marks all of its text, and the
    // next key would take its place.
    FocusManager.instance.applyFocusChangesIfNeeded();
    _search.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    ref.read(chatSearchProvider.notifier).search(text);
  }

  /// If the chat was open already, nothing else takes the keyboard there.
  void _toComposer() {
    if (isTouchPlatform) return;
    final registry = ActionScope.registryOf(context);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => registry.run(AppAction.focusComposer))
      ..scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final isNarrow = AppSplit.isNarrow(context);
    final safe = MediaQuery.paddingOf(context);
    ref.listen(chatSearchProvider, (_, next) {
      if (_search.text != next) _search.text = next;
      // Other results are read from the top.
      if (_searchScroll.hasClients) _searchScroll.jumpTo(0);
    });
    final isSearching = ref.watch(
      chatSearchProvider.select((s) => s.trim().isNotEmpty),
    );
    final isDark = theme.isDark;
    final search = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onFieldKey,
      child: AppSearchField(
        controller: _search,
        focusNode: widget.searchFocus,
        label: texts.search,
        clearLabel: texts.searchClear,
        touch: isNarrow,
        trailing: isTouchPlatform
            ? null
            : ExcludeSemantics(
                child: AppKeyCaps(shortcutOf(context, AppAction.searchList)),
              ),
        onChanged: ref.read(chatSearchProvider.notifier).search,
        onSubmitted: (_) => unawaited(_openFirst()),
        onCancel: isTouchPlatform ? null : _toComposer,
      ),
    );
    return AppActions(
      handlers: {AppAction.scrollToTop: _toTop},
      child: Padding(
        padding: EdgeInsets.fromLTRB(safe.left, safe.top, safe.right, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 66),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          Brand.shortName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.text(
                            isNarrow
                                ? AppTextSizes.display
                                : AppTextSizes.heading,
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    ActionButton(
                      action: AppAction.openAccount,
                      icon: AppIcons.person,
                    ),
                    ActionButton(
                      action: AppAction.toggleBrightness,
                      icon: isDark ? AppIcons.sun : AppIcons.moon,
                      label: isDark ? texts.toLight : texts.toDark,
                    ),
                    ActionButton(action: AppAction.lock, icon: AppIcons.lock),
                    ActionButton(
                      action: AppAction.newConversation,
                      icon: AppIcons.edit,
                    ),
                  ],
                ),
              ),
            ),
            if (!isNarrow)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: search,
              ),
            const _ConnectionNote(),
            if (!isSearching) const IdentityNote(),
            if (!isSearching) const NoticesNote(),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Kept, so that it is where it was after a search.
                  Offstage(
                    offstage: isSearching,
                    child: ExcludeFocus(
                      excluding: isSearching,
                      child: _Chats(isNarrow: isNarrow, scroll: _scroll),
                    ),
                  ),
                  if (isSearching)
                    SearchResultsView(
                      isNarrow: isNarrow,
                      scroll: _searchScroll,
                      results: _results,
                      onLeave: widget.searchFocus.requestFocus,
                      onType: _typeOn,
                    ),
                  if (isNarrow)
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: AppScrollEdge(atTop: false),
                    ),
                  // On a phone an open chat lies above this and says it.
                  if (!isNarrow || ref.watch(openChatProvider) == null)
                    const Positioned(
                      left: 10,
                      right: 10,
                      bottom: 12,
                      child: Center(child: ChatToastView()),
                    ),
                ],
              ),
            ),
            // Below the chats, so that none moves when it comes or goes.
            if (!isNarrow)
              const PlayingBar(padding: EdgeInsets.fromLTRB(12, 8, 12, 12)),
            // An open chat lies above this and has its own.
            if (isNarrow && ref.watch(openChatProvider) == null)
              const PlayingBar(padding: EdgeInsets.fromLTRB(14, 8, 14, 0)),
            if (isNarrow)
              // Near the thumb.
              Padding(
                padding: EdgeInsets.fromLTRB(
                  14,
                  8,
                  14,
                  12 + safe.bottom + MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: search,
              ),
          ],
        ),
      ),
    );
  }
}

class _Chats extends ConsumerWidget {
  const _Chats({required this.isNarrow, required this.scroll});

  final bool isNarrow;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final chats = ref.watch(chatsProvider);
    final now = DateTime.now();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: texts.chats,
      child: ListView.separated(
        controller: scroll,
        padding: EdgeInsets.fromLTRB(8, 0, 8, isNarrow ? 28 : 12),
        // What waits for an answer is the first one.
        itemCount: chats.isEmpty ? 2 : chats.length + 1,
        findItemIndexCallback: (key) {
          final i = chats.indexWhere((c) => ValueKey(c.id) == key);
          return i < 0 ? null : i + 1;
        },
        separatorBuilder: (_, _) => const SizedBox(height: 2),
        itemBuilder: (context, i) {
          if (i == 0) {
            return const Requests();
          }
          if (chats.isNotEmpty) {
            final chat = chats[i - 1];
            return ChatTile(
              key: ValueKey(chat.id),
              chat: chat,
              isNarrow: isNarrow,
              now: now,
            );
          }
          // Where it is wide, the page beside it has the button.
          if (isNarrow && ref.watch(keptChatsProvider) != null) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
              child: Column(
                children: [
                  Text(
                    texts.keptNoneTitle,
                    textAlign: TextAlign.center,
                    style: theme.text(
                      AppTextSizes.title,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    texts.keptNoneText,
                    textAlign: TextAlign.center,
                    style: theme.text(
                      AppTextSizes.body,
                      color: theme.colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 18),
                  AppButton(
                    label: texts.actionOpenWorkplaceChats,
                    kind: AppButtonKind.primary,
                    onPressed: () =>
                        ActionScope.registryOf(context)
                            .run(AppAction.openWorkplaceChats),
                  ),
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: Text(
              ref.watch(keptChatsProvider) == null
                  ? texts.listEmpty
                  : texts.keptNoneTitle,
              textAlign: TextAlign.center,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Silent while everything works.
class _ConnectionNote extends ConsumerWidget {
  const _ConnectionNote();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final state = ref.watch(accountStateProvider);
    if (state == AccountState.passwordNeeded) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: AppNotice(
          icon: AppIcon(AppIcons.lock),
          text:
              browserProblem(texts, ref.watch(browserSignInProvider)) ??
              texts.renewNotice,
          actions: [
            AppButton(
              label: texts.renewButton,
              onPressed: () => unawaited(
                showAppDialog<void>(
                  context,
                  closeLabel: texts.close,
                  builder: (_) => const RenewDialog(),
                ),
              ),
            ),
          ],
        ),
      );
    }
    final text = switch (state) {
      AccountState.connecting => texts.stateConnecting,
      AccountState.offline => texts.stateOffline,
      _ => null,
    };
    if (text == null) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Semantics(
        liveRegion: true,
        child: Text(
          text,
          style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
        ),
      ),
    );
  }
}
