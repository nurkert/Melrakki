// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';
import '../identity/identity_texts.dart';
import 'notice_center.dart';
import 'system_notices.dart';

extension on AppLocalizations {
  String level(NoticeLevel level) => switch (level) {
    NoticeLevel.off => noticesOff,
    NoticeLevel.neutral => noticesNeutral,
    NoticeLevel.full => noticesFull,
  };

  String? levelText(NoticeLevel level) => switch (level) {
    NoticeLevel.off => null,
    NoticeLevel.neutral => noticesNeutralText,
    NoticeLevel.full => noticesFullText,
  };
}

/// The line in the settings. It warns if the choice below has no effect.
class NoticesRow extends ConsumerWidget {
  const NoticesRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final level = ref.watch(noticeLevelProvider);
    final isOff = level == NoticeLevel.off;
    final isRefused =
        !isOff &&
        ref.watch(noticePermissionProvider) == NoticePermission.refused;
    return AppRow(
      icon: isOff || isRefused ? AppIcons.bellOff : AppIcons.bell,
      title: texts.noticesTitle,
      text: isRefused ? texts.noticesRefusedTitle : null,
      value: texts.level(level),
      onPressed: () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const NoticesDialog(),
        ),
      ),
    );
  }
}

/// What this device tells about new messages outside the app.
class NoticesDialog extends ConsumerWidget {
  const NoticesDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final level = ref.watch(noticeLevelProvider);
    final permission = ref.watch(noticePermissionProvider);
    final state = ref.read(noticePermissionProvider.notifier);
    return AppDialog(
      title: texts.noticesTitle,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Text(
              ref.watch(closesWhenLeftProvider)
                  ? texts.noticesWhenPhone(Brand.shortName)
                  : texts.noticesWhen(Brand.shortName),
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          if (level != NoticeLevel.off)
            if (_problem(texts, permission, state) case final notice?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: notice,
              ),
          AppChoices<NoticeLevel>(
            label: texts.noticesThisDevice,
            value: level,
            choices: [
              for (final level in NoticeLevel.values)
                (
                  value: level,
                  title: texts.level(level),
                  text: texts.levelText(level),
                ),
            ],
            onChanged: ref.read(noticeLevelProvider.notifier).set,
          ),
          if (level == NoticeLevel.full)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: texts.noticesFullWarning(Brand.shortName),
              ),
            ),
        ],
      ),
    );
  }

  /// Why nothing would be shown, and what can be done.
  Widget? _problem(
    AppLocalizations texts,
    NoticePermission? permission,
    NoticePermissionState state,
  ) => switch (permission) {
    null || NoticePermission.granted => null,
    NoticePermission.open => AppNotice(
      icon: AppIcon(AppIcons.bell),
      text: texts.noticesOpenText,
      actions: [
        AppButton(
          label: texts.noticesAllow,
          onPressed: () => unawaited(state.ask()),
        ),
      ],
    ),
    NoticePermission.refused => AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      title: texts.noticesRefusedTitle,
      text: texts.noticesRefusedText(Brand.shortName),
      actions: [
        AppButton(
          label: texts.noticesOpenSettings,
          onPressed: () => unawaited(state.openSettings()),
        ),
      ],
    ),
    NoticePermission.missing => AppNotice(
      icon: AppIcon(AppIcons.bellOff),
      text: texts.noticesMissing,
    ),
  };
}

/// Above the chats, once: explains what the system will ask. It waits until
/// there is a chat that could have news, and until the identity is done.
class NoticesNote extends ConsumerWidget {
  const NoticesNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    ref.watch(noticePermissionProvider);
    final state = ref.read(noticePermissionProvider.notifier);
    final status = ref.watch(identityStatusProvider);
    final level = ref.watch(noticeLevelProvider);
    if (!state.isDue ||
        level == NoticeLevel.off ||
        ref.watch(accountStateProvider) == AccountState.passwordNeeded ||
        ref.watch(chatsProvider.select((chats) => chats.isEmpty)) ||
        // One thing after the other.
        status.state != IdentityState.confirmed ||
        !status.hasSecrets ||
        status.backup == BackupState.locked ||
        lacksBackup(status)) {
      return const SizedBox();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: AppNotice(
        icon: AppIcon(AppIcons.bell),
        title: texts.noticesAskTitle,
        // Somebody may have chosen in the settings already.
        text: level == NoticeLevel.neutral
            ? texts.noticesAskText(Brand.shortName)
            : texts.noticesOpenText,
        actions: [
          AppButton(
            label: texts.noticesAllow,
            onPressed: () => unawaited(state.ask()),
          ),
          AppButton(label: texts.identityLater, onPressed: state.later),
        ],
      ),
    );
  }
}
