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
import '../commands/run_action.dart';
import '../commands/shortcuts.dart';
import '../commands/shortcuts_dialog.dart';
import '../identity/devices_dialog.dart';
import '../identity/identity_providers.dart';
import '../identity/identity_texts.dart';
import '../notices/notices_dialog.dart';
import '../shared/failure_text.dart';
import '../sign_in/sign_in_controller.dart';
import 'identity_dialog.dart' show inGroups;

/// Who is signed in, and the way out.
class AccountDialog extends ConsumerStatefulWidget {
  const AccountDialog({super.key});

  @override
  ConsumerState<AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends ConsumerState<AccountDialog> {
  bool _isLeaving = false;

  Future<void> _signOut({required bool loseKeys}) async {
    final isDone = await ref
        .read(sessionRenewalProvider.notifier)
        .signOut(loseKeys: loseKeys);
    if (isDone && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final identity = ref.read(accountProvider).identity;
    final (:isBusy, :failure) = ref.watch(sessionRenewalProvider);
    final losesKeys = failure == AccountFailure.keysNotBackedUp;
    final state = switch (ref.watch(accountStateProvider)) {
      AccountState.online => texts.stateOnline,
      AccountState.offline => texts.stateOffline,
      AccountState.passwordNeeded => texts.statePassword,
      _ => texts.stateConnecting,
    };
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: isBusy ? null : () => setState(() => _isLeaving = false),
      pages: [
        AppDialogPage(
          key: const ValueKey('account'),
          title: texts.accountTitle,
          actions: [
            AppButton(
              label: texts.devicesOpen,
              onPressed: () => unawaited(
                showAppDialog<void>(
                  context,
                  closeLabel: texts.close,
                  builder: (_) => const DevicesDialog(),
                ),
              ),
            ),
            AppButton(
              label: texts.signOut,
              onPressed: () => setState(() => _isLeaving = true),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppFact(label: texts.accountId, value: identity?.userId ?? ''),
              const SizedBox(height: 14),
              AppFact(
                label: texts.accountServer,
                value: identity?.server.host ?? '',
              ),
              const SizedBox(height: 14),
              AppFact(label: texts.accountState, value: state),
              if (ref.read(accountProvider).identityKey case final key?) ...[
                const SizedBox(height: 14),
                AppFact(label: texts.accountKey, value: texts.accountKeyHint),
                const SizedBox(height: 10),
                AppKeySheet(text: inGroups(key), label: texts.accountKey),
              ],
              const SizedBox(height: 14),
              AppFact(
                label: texts.backupTitle,
                value: texts.backup(ref.watch(identityStatusProvider)),
              ),
              const SizedBox(height: 14),
              const NoticesRow(),
              // The only way to them without a keyboard.
              AppRow(
                icon: AppIcons.search,
                title: texts.commands,
                leads: false,
                onPressed: () {
                  final registry = ActionScope.registryOf(context);
                  Navigator.pop(context);
                  unawaited(runSoon(registry, AppAction.openPalette));
                },
              ),
              ListenableBuilder(
                listenable: ref.read(shortcutsProvider),
                builder: (context, _) => ref.read(shortcutsProvider).hasKeyboard
                    ? AppRow(
                        icon: AppIcons.keys,
                        title: texts.actionOpenShortcuts,
                        onPressed: () => unawaited(
                          showAppDialog<void>(
                            context,
                            closeLabel: texts.close,
                            builder: (_) => const ShortcutsDialog(),
                          ),
                        ),
                      )
                    : const SizedBox(),
              ),
            ],
          ),
        ),
        if (_isLeaving)
          AppDialogPage(
            key: const ValueKey('sign out'),
            title: texts.signOut,
            actions: [
              AppButton(
                label: texts.cancel,
                autofocus: true,
                onPressed: isBusy ? null : () => Navigator.pop(context),
              ),
              AppButton(
                label: losesKeys ? texts.signOutAnyway : texts.signOut,
                kind: AppButtonKind.danger,
                busy: isBusy,
                onPressed: () => unawaited(_signOut(loseKeys: losesKeys)),
              ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    texts.signOutText,
                    style: theme.text(AppTextSizes.body),
                  ),
                ),
                if (failure != null) ...[
                  const SizedBox(height: 14),
                  AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: losesKeys
                        ? texts.signOutKeysText
                        : texts.failure(failure),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// Asks for the password again. The session and its messages stay.
class RenewDialog extends ConsumerStatefulWidget {
  const RenewDialog({super.key});

  @override
  ConsumerState<RenewDialog> createState() => _RenewDialogState();
}

class _RenewDialogState extends ConsumerState<RenewDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password
      ..clear()
      ..dispose();
    super.dispose();
  }

  Future<void> _renew() async {
    if (_password.text.isEmpty) return;
    final isDone = await ref
        .read(sessionRenewalProvider.notifier)
        .renew(_password.text);
    if (isDone && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final (:isBusy, :failure) = ref.watch(sessionRenewalProvider);
    final user = ref.read(accountProvider).identity?.userId ?? '';
    return AppDialog(
      title: texts.renewTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(label: texts.cancel, onPressed: () => Navigator.pop(context)),
        AppButton(
          label: texts.next,
          kind: AppButtonKind.primary,
          busy: isBusy,
          onPressed: () => unawaited(_renew()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 18),
            child: Text(
              texts.renewText(foreignId(user)),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          AppTextField(
            label: texts.password,
            controller: _password,
            hint: texts.signInPasswordHint(Brand.shortName),
            error: failure == null ? null : texts.failure(failure),
            revealLabel: texts.reveal,
            concealLabel: texts.conceal,
            autofocus: true,
            action: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => unawaited(_renew()),
          ),
        ],
      ),
    );
  }
}
