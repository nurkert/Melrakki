// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/new_chat_controller.dart';
import '../chats/session_providers.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';

/// Somebody by their Matrix ID, and what the user can do with them.
class ContactDialog extends ConsumerWidget {
  const ContactDialog({super.key, required this.person});

  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final known = ref.watch(contactsProvider)[person.id] ?? person;
    return AppDialog(
      title: texts.personHeading(known),
      closeLabel: texts.close,
      child: ContactView(person: known, onOpened: () => Navigator.pop(context)),
    );
  }
}

/// The ID of somebody, a way to write to them, and to ignore them.
class ContactView extends ConsumerStatefulWidget {
  const ContactView({
    super.key,
    required this.person,
    required this.onOpened,
    this.canWrite = true,
    this.children = const [],
  });

  final Person person;

  /// The chat with them is open now.
  final VoidCallback onOpened;

  /// Not where that chat is open already.
  final bool canWrite;

  /// Between writing and ignoring.
  final List<Widget> children;

  @override
  ConsumerState<ContactView> createState() => _ContactViewState();
}

class _ContactViewState extends ConsumerState<ContactView> {
  AccountException? _problem;
  bool _isBusy = false;

  Future<void> _change(Future<void> Function() action) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final problem = await problemIn(action);
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final id = widget.person.id;
    final account = ref.read(accountProvider);
    final isMe = id == account.identity?.userId;
    final isIgnored = ref.watch(ignoredProvider).contains(id);
    final hasChat = ref.watch(contactsProvider).containsKey(id);
    final start = ref.watch(newChatProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppFact(label: texts.accountId, value: foreignId(id)),
        const SizedBox(height: 12),
        if (isMe)
          AppRow(icon: AppIcons.person, title: texts.contactIsMe)
        else ...[
          if (widget.canWrite)
            AppRow(
              icon: AppIcons.edit,
              title: hasChat ? texts.contactOpenChat : texts.contactStartChat,
              text: hasChat ? null : texts.contactStartText,
              value: start.isBusy ? texts.finderOpening : null,
              onPressed: () async {
                final isOpen = await ref
                    .read(newChatProvider.notifier)
                    .startChat(id);
                if (isOpen && mounted) widget.onOpened();
              },
            ),
          ...widget.children,
          AppRow(
            icon: isIgnored ? AppIcons.eye : AppIcons.eyeOff,
            title: isIgnored ? texts.ignoreEnd : texts.ignore,
            text: isIgnored ? texts.ignoreEndText : texts.ignoreText,
            leads: false,
            onPressed: () => unawaited(
              _change(
                () => isIgnored ? account.stopIgnoring(id) : account.ignore(id),
              ),
            ),
          ),
        ],
        if (_problem ?? start.problem case final problem?) ...[
          const SizedBox(height: 10),
          AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: texts.problem(problem),
          ),
        ],
      ],
    );
  }
}

/// Everybody who is ignored, and the way to end it.
class IgnoredDialog extends ConsumerStatefulWidget {
  const IgnoredDialog({super.key});

  @override
  ConsumerState<IgnoredDialog> createState() => _IgnoredDialogState();
}

class _IgnoredDialogState extends ConsumerState<IgnoredDialog> {
  AccountException? _problem;

  Future<void> _stop(String id) async {
    final account = ref.read(accountProvider);
    final problem = await problemIn(() => account.stopIgnoring(id));
    if (mounted) setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final contacts = ref.watch(contactsProvider);
    final ids = [...ref.watch(ignoredProvider)]..sort();
    return AppDialog(
      title: texts.actionOpenIgnored,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(
              ids.isEmpty ? texts.ignoredNone : texts.ignoreText,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          for (final id in ids)
            AppPersonRow(
              key: ValueKey(id),
              avatar: AppAvatar(
                id: id,
                name: contacts[id]?.shownName ?? id.substring(1),
                size: 32,
              ),
              title: contacts[id] == null
                  ? foreignId(id)
                  : texts.personHeading(contacts[id]!),
              text: contacts[id] == null ? null : foreignId(id),
              actions: [
                AppTextLink(
                  label: texts.ignoreEnd,
                  onPressed: () => unawaited(_stop(id)),
                ),
              ],
            ),
          if (_problem case final problem?)
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.problem(problem),
            ),
        ],
      ),
    );
  }
}
