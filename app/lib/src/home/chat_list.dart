// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../identity/identity_note.dart';
import '../notices/notices_dialog.dart';
import '../people/chat_dialog.dart';
import '../people/requests.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'account_dialog.dart';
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
    super.dispose();
  }

  void _toTop() {
    if (!_scroll.hasClients) return;
    final duration = AppTheme.of(context).duration(AppDurations.slow);
    if (duration == Duration.zero) return _scroll.jumpTo(0);
    unawaited(
      _scroll.animateTo(0, duration: duration, curve: Curves.easeOutCubic),
    );
  }

  void _openFirst() {
    final first = ref.read(shownChatsProvider).firstOrNull;
    if (first == null) return;
    ref.read(openChatProvider.notifier).open(first.id);
    _toComposer();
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
    });
    final isDark = theme.isDark;
    final search = AppSearchField(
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
      onSubmitted: (_) => _openFirst(),
      onCancel: isTouchPlatform ? null : _toComposer,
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
            const IdentityNote(),
            const NoticesNote(),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _Chats(isNarrow: isNarrow, scroll: _scroll),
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
    final chats = ref.watch(shownChatsProvider);
    final isSearching = ref.watch(
      chatSearchProvider.select((s) => s.trim().isNotEmpty),
    );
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
            return isSearching ? const SizedBox() : const Requests();
          }
          if (chats.isNotEmpty) {
            final chat = chats[i - 1];
            return _Tile(
              key: ValueKey(chat.id),
              chat: chat,
              isNarrow: isNarrow,
              now: now,
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: Semantics(
              liveRegion: isSearching,
              child: Text(
                isSearching ? texts.searchNothing : texts.listEmpty,
                textAlign: TextAlign.center,
                style: theme.text(
                  AppTextSizes.small,
                  color: theme.colors.textMuted,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Tile extends ConsumerStatefulWidget {
  const _Tile({
    super.key,
    required this.chat,
    required this.isNarrow,
    required this.now,
  });

  final Chat chat;
  final bool isNarrow;
  final DateTime now;

  @override
  ConsumerState<_Tile> createState() => _TileState();
}

class _TileState extends ConsumerState<_Tile> {
  late final FocusedChat _focused;
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    _focused = ref.read(focusedChatProvider.notifier);
  }

  @override
  void dispose() {
    final focused = _focused;
    final id = widget.chat.id;
    // Nothing may change while widgets go.
    if (_hasFocus) {
      scheduleMicrotask(() => focused.leave(id));
    }
    super.dispose();
  }

  void _onFocus(bool hasFocus) {
    _hasFocus = hasFocus;
    hasFocus ? _focused.focus(widget.chat.id) : _focused.leave(widget.chat.id);
  }

  void _openDetails() => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => ChatDialog(chatId: widget.chat.id),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final chat = widget.chat;
    final isNarrow = widget.isNarrow;
    final last = chat.lastMessage;
    final isWatched = ref.watch(
      watchedChatProvider.select((id) => id == chat.id),
    );
    final isOpen = ref.watch(openChatProvider.select((id) => id == chat.id));
    final draft = ref.watch(draftPreviewProvider(chat.id));
    final address = ref.watch(namesakesProvider.select((n) => n[chat.id]));
    final actions = ref.read(chatToastProvider.notifier);
    final unread = isWatched ? 0 : chat.unread;
    final isUnread = actions.isUnread(chat);
    final isMuted = chat.notices == ChatNotices.none;
    void toggleRead() => unawaited(actions.toggleRead(chat));
    void toggleMute() => unawaited(actions.toggleMute(chat));
    final readLabel = isUnread ? texts.menuMarkRead : texts.menuMarkUnread;
    final readIcon = isUnread ? AppIcons.check : AppIcons.unread;
    final muteLabel = isMuted ? texts.menuUnmute : texts.menuMute;
    final muteIcon = isMuted ? AppIcons.bell : AppIcons.bellOff;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: AppSwipeActions(
        towardsEnd: AppSwipeAction(
          isUnread ? texts.swipeRead : texts.swipeUnread,
          readIcon,
          toggleRead,
        ),
        towardsStart: AppSwipeAction(
          isMuted ? texts.swipeUnmute : texts.swipeMute,
          muteIcon,
          toggleMute,
        ),
        child: AppConversationTile(
          avatar: ChatAvatar(chat: chat, size: isNarrow ? 52 : 40),
          name: texts.chatName(chat),
          address: address,
          preview: draft.isEmpty
              ? texts.preview(chat)
              : texts.previewDraft(draft),
          time: last == null
              ? ''
              : texts.listTime(context, last.time, widget.now),
          timeLabel: last == null
              ? null
              : texts.listTimeSpoken(last.time, widget.now),
          unread: unread,
          unreadLabel: texts.unread(unread),
          isMarked: chat.isMarkedUnread && !isWatched,
          markedLabel: texts.markedUnread,
          muted: isMuted,
          mutedLabel: texts.noticesNone,
          selected: !isNarrow && isOpen,
          onPressed: () => ref.read(openChatProvider.notifier).open(chat.id),
          menuHint: texts.messageMenu,
          spokenActions: {
            readLabel: toggleRead,
            muteLabel: toggleMute,
            texts.actionChatDetails: _openDetails,
          },
          onMenu: (place) => unawaited(
            showAppContextMenu(
              context,
              place: place,
              label: texts.chatName(chat),
              closeLabel: texts.close,
              entries: [
                AppContextMenuEntry(readLabel, readIcon, toggleRead),
                AppContextMenuEntry(muteLabel, muteIcon, toggleMute),
                AppContextMenuEntry(
                  texts.actionChatDetails,
                  AppIcons.info,
                  _openDetails,
                ),
              ],
            ),
          ),
        ),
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
          text: texts.renewNotice,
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
