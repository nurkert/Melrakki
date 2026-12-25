// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../home/identity_dialog.dart' show inGroups;
import '../shared/failure_text.dart';
import 'comparison_dialog.dart';
import 'identity_providers.dart';

/// Who the other person in a chat is, and the way to be sure of it.
class PersonDialog extends ConsumerStatefulWidget {
  const PersonDialog({super.key, required this.chatId, required this.name});

  final String chatId;

  /// Ready for a sentence, see [foreignName].
  final String name;

  @override
  ConsumerState<PersonDialog> createState() => _PersonDialogState();
}

class _PersonDialogState extends ConsumerState<PersonDialog> {
  bool _isBusy = false;
  AccountFailure? _failure;

  OwnIdentity get _identity => ref.read(accountProvider).ownIdentity;

  Future<void> _compare() async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    IdentityComparison? comparison;
    final failure = await failureIn(() async {
      comparison = await _identity.comparePerson(widget.chatId);
    });
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _failure = failure;
    });
    if (comparison == null) return;
    await showComparison(context, comparison!);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final canCompare = ref.watch(
      identityStatusProvider.select((s) => s.isComplete),
    );
    // A workplace device never can.
    final confirms = ref.watch(
      identityStatusProvider.select((s) => s.keepsSecrets),
    );
    final person = _identity.personIn(widget.chatId);
    final key = person?.key;
    final user = widget.name;
    final isCompared = person?.isCompared ?? false;
    return AppDialog(
      title: texts.personTitle(user),
      closeLabel: texts.close,
      actions: [
        if (key != null && confirms)
          AppButton(
            label: texts.personCompare,
            kind: isCompared ? AppButtonKind.secondary : AppButtonKind.primary,
            busy: _isBusy,
            onPressed: canCompare ? () => unawaited(_compare()) : null,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              key == null
                  ? texts.personNoKey(user)
                  : isCompared
                  ? texts.personCompared(user)
                  : texts.personNotCompared(Brand.shortName, user),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          if (person != null) ...[
            const SizedBox(height: 16),
            AppFact(label: texts.accountId, value: foreignId(person.userId)),
          ],
          if (key != null) ...[
            const SizedBox(height: 14),
            AppFact(label: texts.personKey, value: texts.identityWhere(user)),
            const SizedBox(height: 10),
            AppKeySheet(text: inGroups(key), label: texts.personKey),
            if (!canCompare) ...[
              const SizedBox(height: 14),
              AppNotice(
                icon: AppIcon(AppIcons.info),
                text: confirms ? texts.personOwnFirst : texts.personElsewhere,
              ),
            ],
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
