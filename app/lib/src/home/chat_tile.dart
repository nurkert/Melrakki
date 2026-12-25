// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../media/attachment_texts.dart';
import '../media/recording.dart';
import '../people/chat_dialog.dart';
import '../shared/chat_texts.dart';

/// One chat in the list, with all that can be done with it there.
class ChatTile extends ConsumerStatefulWidget {
  const ChatTile({
    super.key,
    required this.chat,
    required this.isNarrow,
    required this.now,
  });

  final Chat chat;
  final bool isNarrow;
  final DateTime now;

  @override
  ConsumerState<ChatTile> createState() => _ChatTileState();
}

class _ChatTileState extends ConsumerState<ChatTile> {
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
    // What is recorded and not sent is said before what is typed.
    final typed = ref.watch(draftPreviewProvider(chat.id));
    final voice = ref.watch(
      recordingProvider.select((view) => view.kept[chat.id]?.duration),
    );
    final draft = voice != null && !isOpen
        ? [
            '${texts.attachmentVoice} · ${texts.length(voice)}',
            if (typed.isNotEmpty) typed,
          ].join(' · ')
        : typed;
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
