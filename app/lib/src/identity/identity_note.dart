// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import 'identity_providers.dart';
import 'identity_texts.dart';

/// Above the chats, as long as something is missing for safe messages.
class IdentityNote extends ConsumerWidget {
  const IdentityNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final status = ref.watch(identityStatusProvider);
    // One thing after the other: without a session nothing can be done here.
    if (ref.watch(accountStateProvider) == AccountState.passwordNeeded) {
      return const SizedBox();
    }
    final text = switch (status.state) {
      IdentityState.unknown => null,
      IdentityState.missing => texts.identityNoteMissing,
      IdentityState.incomplete => texts.identityNoteIncomplete,
      IdentityState.unconfirmed => texts.identityNoteUnconfirmed,
      IdentityState.changed => texts.identityOwnTitle,
      IdentityState.confirmed when !status.hasSecrets =>
        texts.identityNoteSecrets,
      IdentityState.confirmed when status.backup == BackupState.locked =>
        texts.identityNoteSecrets,
      IdentityState.confirmed =>
        lacksBackup(status) ? texts.identityNoteBackup : null,
    };
    if (text != null) {
      final warns = status.state == IdentityState.changed;
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: AppNotice(
          icon: AppIcon(warns ? AppIcons.warning : AppIcons.shieldOpen),
          tone: warns ? AppNoticeTone.warning : AppNoticeTone.info,
          text: text,
          actions: [
            AppButton(
              label: texts.identityNoteOpen,
              onPressed: ref.read(identityPageProvider.notifier).open,
            ),
          ],
        ),
      );
    }
    if (status.backup != BackupState.restoring) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Text(
        texts.backup(status),
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }
}
