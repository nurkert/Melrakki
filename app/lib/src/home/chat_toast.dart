// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';

/// What was just done with a chat, and the way back.
class ChatToastView extends ConsumerWidget {
  const ChatToastView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final toast = ref.watch(chatToastProvider);
    if (toast == null) return const SizedBox();
    void act() => unawaited(ref.read(chatToastProvider.notifier).act());
    final person = switch (toast.person) {
      final person? => texts.person(person.name, person.id),
      null => '',
    };
    final canUndo = switch (toast.note) {
      ChatNote.declined ||
      ChatNote.failed ||
      ChatNote.notDeleted ||
      ChatNote.notPossible => false,
      _ => true,
    };
    return AppActions(
      key: ValueKey(toast),
      handlers: {
        // Neither is a way back.
        if (canUndo) AppAction.undo: act,
      },
      child: AppToast(
        text: switch (toast.note) {
          ChatNote.read => texts.toastRead,
          ChatNote.unread => texts.toastUnread,
          ChatNote.muted => texts.toastMuted,
          ChatNote.unmuted => texts.toastUnmuted,
          ChatNote.onlyMentions => texts.toastUnmutedMentions,
          ChatNote.declined => texts.toastDeclined,
          ChatNote.ignored => texts.toastIgnored(person),
          ChatNote.notDeleted => texts.deleteFailed,
          ChatNote.notPossible => texts.notPossible,
          ChatNote.failed => texts.problem(toast.problem!),
        },
        actionLabel: switch (toast.note) {
          ChatNote.declined => texts.toastIgnore,
          ChatNote.failed ||
          ChatNote.notDeleted ||
          ChatNote.notPossible => texts.close,
          _ => texts.undo,
        },
        shortcut: isTouchPlatform || !canUndo
            ? const []
            : shortcutOf(context, AppAction.undo),
        onAction: act,
      ),
    );
  }
}
