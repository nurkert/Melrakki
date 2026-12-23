// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../shared/failure_text.dart';

/// Explains a changed identity and accepts exactly the one it shows.
class IdentityDialog extends ConsumerStatefulWidget {
  const IdentityDialog({super.key, required this.chatId, required this.userId});

  final String chatId;
  final String userId;

  @override
  ConsumerState<IdentityDialog> createState() => _IdentityDialogState();
}

class _IdentityDialogState extends ConsumerState<IdentityDialog> {
  RecipientIssue? _shown;
  bool _hasChanged = false;
  bool _isBusy = false;
  AccountFailure? _failure;

  Future<void> _confirm(RecipientIssue issue) async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final failure = await ref
        .read(timelineProvider(widget.chatId).notifier)
        .confirm(issue);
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
    final now = ref
        .watch(timelineProvider(widget.chatId))
        .changedIdentities
        .where((i) => i.userId == widget.userId)
        .firstOrNull;
    // While somebody reads this, the server could name yet another one.
    if (now != null) {
      _hasChanged |= _shown != null && _shown!.identity != now.identity;
      _shown = now;
    }
    final issue = _shown;
    final isOwn = widget.userId == ref.read(accountProvider).identity?.userId;
    final name = cleanPersonName(issue?.name ?? '', widget.userId);
    final user = name.isEmpty ? foreignId(widget.userId) : foreignName(name);
    return AppDialog(
      title: isOwn ? texts.identityOwnTitle : texts.identityTitle(user),
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.cancel,
          autofocus: true,
          onPressed: () => Navigator.pop(context),
        ),
        AppButton(
          label: texts.identityConfirm,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: issue?.identity == null
              ? null
              : () => unawaited(_confirm(issue!)),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              isOwn ? texts.identityOwnText : texts.identityText(user),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          if (issue?.identity case final identity?) ...[
            const SizedBox(height: 16),
            AppFact(label: texts.accountId, value: foreignId(widget.userId)),
            const SizedBox(height: 14),
            AppFact(
              label: texts.identityKey,
              value: isOwn ? texts.identityOwnWhere : texts.identityWhere(user),
            ),
            const SizedBox(height: 10),
            AppKeySheet(text: inGroups(identity), label: texts.identityKey),
          ],
          if (_hasChanged || _failure != null) ...[
            const SizedBox(height: 12),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: _failure == null
                  ? texts.identityChangedAgain
                  : texts.failure(_failure!),
            ),
          ],
        ],
      ),
    );
  }
}

/// In fours, so that two people can compare it with an [AppKeySheet]. A key has
/// no hyphens itself.
String inGroups(String key) => [
  for (var i = 0; i < key.length; i += 4)
    key.substring(i, (i + 4).clamp(0, key.length)),
].join('-');
