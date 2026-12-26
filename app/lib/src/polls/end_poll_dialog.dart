// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/timeline_controller.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';

/// Asks before a poll is over for everybody. Nothing takes that back, so there
/// is no "Undo" that somebody could miss.
class EndPollDialog extends ConsumerStatefulWidget {
  const EndPollDialog({
    super.key,
    required this.chatId,
    required this.messageKey,
  });

  final String chatId;
  final String messageKey;

  @override
  ConsumerState<EndPollDialog> createState() => _EndPollDialogState();
}

class _EndPollDialogState extends ConsumerState<EndPollDialog> {
  bool _isBusy = false;
  AccountFailure? _failure;

  Future<void> _end(String pollId) async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final failure = await ref
        .read(timelineProvider(widget.chatId).notifier)
        .endPoll(pollId);
    if (!mounted) return;
    if (failure == null) return Navigator.pop(context);
    setState(() {
      _isBusy = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    // It can end or be deleted while this asks.
    final view = ref.watch(timelineProvider(widget.chatId));
    final message = view.find(widget.messageKey);
    final canEnd = message != null && view.canEndPoll(message);
    final question = switch (message?.content) {
      PollContent(:final question) => question,
      _ => '',
    };
    final isHidden = switch (message?.content) {
      PollContent(:final results) => results == PollResults.hidden,
      _ => false,
    };
    return AppDialog(
      title: texts.pollEnd,
      closeLabel: texts.close,
      isHeld: _isBusy,
      actions: [
        AppButton(
          label: texts.cancel,
          onPressed: _isBusy ? null : () => Navigator.pop(context),
        ),
        AppButton(
          label: texts.pollEnd,
          kind: AppButtonKind.danger,
          busy: _isBusy,
          onPressed: _isBusy || !canEnd
              ? null
              : () => unawaited(_end(message.id)),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (question.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
              child: Text(
                texts.said(question),
                style: theme.text(AppTextSizes.body, weight: FontWeight.w600),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              [
                texts.pollEndText,
                if (isHidden) texts.pollEndHiddenText,
              ].join(' '),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          // Somebody was faster, or the right to do it is gone.
          if (!canEnd && !_isBusy && view.isOpen) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.pollEndNotNow,
            ),
          ],
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failure(failure),
            ),
          ],
        ],
      ),
    );
  }
}
