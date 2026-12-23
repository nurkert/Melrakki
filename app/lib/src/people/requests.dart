// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';

/// Above the chats: what others have ended, what the user waits for, and who
/// wants to write. Nothing from a stranger is loaded for it.
class Requests extends ConsumerWidget {
  const Requests({super.key});

  /// More would push the chats off the screen, which a stranger could do.
  static const _few = 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final cards = ref.watch(requestCardsProvider);
    if (cards.isEmpty) return const SizedBox();
    final hidden = cards.length - _few;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: texts.requestsTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final card in cards.take(_few)) ...[
            _Card(card, key: ValueKey(card)),
            const SizedBox(height: 6),
          ],
          if (hidden > 0)
            Center(
              child: AppTextLink(
                label: texts.requestsMore(hidden),
                onPressed: () => unawaited(
                  showAppDialog<void>(
                    context,
                    closeLabel: texts.close,
                    builder: (_) => const RequestsDialog(),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// A [ChatEnding], a [JoinRequest] or an [Invitation], in the order in which
/// they count. Strangers are the last, so that they hide nothing.
final requestCardsProvider = Provider<List<Object>>((ref) {
  final entries = ref.watch(entriesProvider);
  // The open chat says it itself.
  final openId = ref.watch(openChatProvider);
  final strangers = ref.watch(strangersProvider).toSet();
  return [
    ...entries.endings.where((e) => e.chatId != openId),
    ...entries.requests,
    ...entries.invitations.where((i) => !strangers.contains(i)),
    ...strangers,
  ];
});

/// Invitations from people the user has no chat with. The answer to an own
/// request is none of them.
final strangersProvider = Provider<List<Invitation>>((ref) {
  final contacts = ref.watch(contactsProvider);
  return [
    for (final invitation in ref.watch(entriesProvider).invitations)
      if (!invitation.wasAskedFor &&
          !contacts.containsKey(invitation.inviter.id))
        invitation,
  ];
});

class _Card extends ConsumerWidget {
  const _Card(this.entry, {super.key});

  final Object entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final controller = ref.read(answersProvider.notifier);
    Answer? answerTo(String chatId) =>
        ref.watch(answersProvider.select((a) => a[chatId]));
    String? problemOf(Answer? answer) => switch (answer?.problem) {
      final problem? => texts.problem(problem),
      null => null,
    };
    switch (entry) {
      case final Invitation invitation:
        final answer = answerTo(invitation.chatId);
        return AppRequest(
          avatar: InvitationAvatar(invitation),
          title: texts.invitationTitle(invitation),
          text: texts.invitationText(invitation),
          address: shortId(invitation.inviter.id),
          warning: problemOf(answer),
          onPressed: () => unawaited(
            showAppDialog<void>(
              context,
              closeLabel: texts.close,
              builder: (_) => InvitationDialog(invitation: invitation),
            ),
          ),
          actions: [
            AppButton(
              label: texts.requestAccept,
              kind: AppButtonKind.primary,
              busy: answer?.isBusy ?? false,
              onPressed: () => unawaited(controller.accept(invitation)),
            ),
            AppButton(
              label: texts.requestDecline,
              onPressed: () => unawaited(controller.decline(invitation)),
            ),
          ],
        );
      case JoinRequest(:final chatId, :final name):
        final answer = answerTo(chatId);
        return AppRequest(
          avatar: AppAvatar(id: chatId, name: '', icon: AppIcons.clock),
          title: texts.groupTitle(name),
          text: texts.requestWaits,
          warning: problemOf(answer),
          actions: [
            AppButton(
              label: texts.requestWithdraw,
              busy: answer?.isBusy ?? false,
              onPressed: () => unawaited(controller.withdraw(chatId)),
            ),
          ],
        );
      case final ChatEnding ending:
        final answer = answerTo(ending.chatId);
        return AppRequest(
          avatar: AppAvatar(id: ending.chatId, name: '', icon: AppIcons.leave),
          title: texts.endedName(ending),
          text: texts.ending(ending),
          address: shortId(ending.by.id),
          warning: problemOf(answer),
          onPressed: () => unawaited(
            showAppDialog<void>(
              context,
              closeLabel: texts.close,
              builder: (_) => EndingDialog(ending: ending),
            ),
          ),
          actions: [
            AppButton(
              label: texts.issueSeen,
              busy: answer?.isBusy ?? false,
              onPressed: () => unawaited(controller.dismiss(ending.chatId)),
            ),
          ],
        );
    }
    return const SizedBox();
  }
}

/// Everything that stands above the chats, and one answer for all strangers.
class RequestsDialog extends ConsumerStatefulWidget {
  const RequestsDialog({super.key});

  @override
  ConsumerState<RequestsDialog> createState() => _RequestsDialogState();
}

class _RequestsDialogState extends ConsumerState<RequestsDialog> {
  /// There can be a thousand of them. They are drawn step by step.
  static const _step = 20;
  int _shown = _step;

  /// Who is asked about, so that nobody is added below the finger.
  List<Invitation>? _asked;
  bool _isBusy = false;

  Future<void> _declineAll() async {
    setState(() => _isBusy = true);
    await ref.read(answersProvider.notifier).declineAll(_asked!);
    if (mounted) {
      setState(() {
        _isBusy = false;
        _asked = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final cards = ref.watch(requestCardsProvider);
    final strangers = ref.watch(strangersProvider);
    final asked = _asked;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy ? null : () => setState(() => _asked = null),
      pages: [
        AppDialogPage(
          key: const ValueKey('requests'),
          title: texts.requestsTitle,
          actions: [
            if (strangers.length > 1)
              AppButton(
                label: texts.requestsDecline(strangers.length),
                onPressed: () => setState(() => _asked = strangers),
              ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (cards.isEmpty)
                Text(
                  texts.requestsNone,
                  style: theme.text(
                    AppTextSizes.body,
                    color: theme.colors.textMuted,
                  ),
                ),
              for (final card in cards.take(_shown)) ...[
                _Card(card, key: ValueKey(card)),
                const SizedBox(height: 6),
              ],
              if (cards.length > _shown)
                Center(
                  child: AppButton(
                    label: texts.requestsMore(cards.length - _shown),
                    kind: AppButtonKind.quiet,
                    onPressed: () => setState(() => _shown += _step),
                  ),
                ),
            ],
          ),
        ),
        if (asked != null)
          AppDialogPage(
            key: const ValueKey('decline'),
            title: texts.requestsDeclineTitle,
            actions: [
              AppButton(
                label: texts.cancel,
                autofocus: true,
                onPressed: _isBusy ? null : () => setState(() => _asked = null),
              ),
              AppButton(
                label: texts.requestDecline,
                kind: AppButtonKind.danger,
                busy: _isBusy,
                onPressed: () => unawaited(_declineAll()),
              ),
            ],
            child: Text(
              texts.requestsDeclineText(asked.length),
              style: theme.text(AppTextSizes.body),
            ),
          ),
      ],
    );
  }
}

/// All that is known about a chat that others have ended: the card in the list
/// has no room for a long reason.
class EndingDialog extends StatelessWidget {
  const EndingDialog({super.key, required this.ending});

  final ChatEnding ending;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.endedName(ending),
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            texts.ending(ending),
            style: AppTheme.of(context).text(AppTextSizes.body),
          ),
          const SizedBox(height: 14),
          AppFact(label: texts.accountId, value: foreignId(ending.by.id)),
        ],
      ),
    );
  }
}

class InvitationAvatar extends StatelessWidget {
  const InvitationAvatar(this.invitation, {super.key});

  final Invitation invitation;

  @override
  Widget build(BuildContext context) {
    final Invitation(:isDirect, :inviter, :chatId, :name) = invitation;
    return AppAvatar(
      id: isDirect ? inviter.id : chatId,
      name: isDirect ? inviter.shownName : name ?? '',
      icon: isDirect ? null : AppIcons.group,
    );
  }
}

/// Everything an invitation says, and all ways to answer it.
class InvitationDialog extends ConsumerWidget {
  const InvitationDialog({super.key, required this.invitation});

  final Invitation invitation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final id = invitation.chatId;
    final isThere = ref.watch(
      entriesProvider.select((e) => e.invitations.any((i) => i.chatId == id)),
    );
    final answer = ref.watch(answersProvider)[id];
    final isBusy = answer?.isBusy ?? false;
    final controller = ref.read(answersProvider.notifier);
    final inviter = invitation.inviter;
    Future<void> close(Future<bool> Function() action) async {
      if (await action() && context.mounted) Navigator.pop(context);
    }

    final topic = invitation.topic;
    return AppDialog(
      title: texts.invitationTitle(invitation),
      closeLabel: texts.close,
      actions: !isThere
          ? const []
          : [
              AppButton(
                label: texts.requestDecline,
                onPressed: isBusy
                    ? null
                    : () => unawaited(
                        close(() => controller.decline(invitation)),
                      ),
              ),
              AppButton(
                label: texts.requestAccept,
                kind: AppButtonKind.primary,
                busy: isBusy,
                autofocus: true,
                onPressed: () =>
                    unawaited(close(() => controller.accept(invitation))),
              ),
            ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPersonRow(
            avatar: AppAvatar(id: inviter.id, name: inviter.shownName),
            title: texts.personHeading(inviter),
            text: foreignId(inviter.id),
            isWhole: true,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Text(
              isThere ? texts.invitationExplained : texts.invitationGone,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          if (topic != null) ...[
            const SizedBox(height: 14),
            AppFact(label: texts.groupTopic, value: topic),
          ],
          const SizedBox(height: 10),
          AppRow(
            icon: invitation.isEncrypted ? AppIcons.lock : AppIcons.unlocked,
            title: invitation.isEncrypted
                ? texts.encrypted
                : texts.chatUnencrypted,
            text: invitation.isEncrypted
                ? texts.invitationEncryptedText
                : texts.unencryptedText,
            warns: !invitation.isEncrypted,
          ),
          if (isThere)
            AppRow(
              icon: AppIcons.eyeOff,
              title: texts.requestIgnore,
              leads: false,
              onPressed: isBusy
                  ? null
                  : () => unawaited(
                      close(
                        () => controller.decline(
                          invitation,
                          ignoresInviter: true,
                        ),
                      ),
                    ),
            ),
          if (answer?.problem case final problem?) ...[
            const SizedBox(height: 10),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.problem(problem),
            ),
          ],
        ],
      ),
    );
  }
}
