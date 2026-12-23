// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../identity/identity_note.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import 'account_dialog.dart';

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
    final openId = ref.watch(openChatProvider);
    final watchedId = ref.watch(watchedChatProvider);
    if (chats.isEmpty) {
      final isSearching = ref.watch(
        chatSearchProvider.select((s) => s.trim().isNotEmpty),
      );
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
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
    }
    final now = DateTime.now();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: texts.chats,
      child: ListView.separated(
        controller: scroll,
        padding: EdgeInsets.fromLTRB(8, 2, 8, isNarrow ? 28 : 12),
        itemCount: chats.length,
        separatorBuilder: (_, _) => const SizedBox(height: 2),
        itemBuilder: (context, i) {
          final chat = chats[i];
          final last = chat.lastMessage;
          final unread = chat.id == watchedId ? 0 : chat.unread;
          return AppConversationTile(
            key: ValueKey(chat.id),
            avatar: ChatAvatar(chat: chat, size: isNarrow ? 52 : 40),
            name: texts.chatName(chat),
            preview: texts.preview(chat),
            time: last == null ? '' : texts.listTime(context, last.time, now),
            timeLabel: last == null
                ? null
                : texts.listTimeSpoken(last.time, now),
            unread: unread,
            unreadLabel: texts.unread(unread),
            selected: !isNarrow && chat.id == openId,
            onPressed: () => ref.read(openChatProvider.notifier).open(chat.id),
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
