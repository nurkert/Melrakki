// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import 'kept_chats.dart';

/// Shortens the days on a workplace device. Never the other way: whoever chose
/// them could rely on them.
class FewerDaysDialog extends ConsumerStatefulWidget {
  const FewerDaysDialog({super.key});

  @override
  ConsumerState<FewerDaysDialog> createState() => _FewerDaysDialogState();
}

class _FewerDaysDialogState extends ConsumerState<FewerDaysDialog> {
  KeptDays? _days;
  bool _hasFailed = false;

  Future<void> _shorten() async {
    try {
      await ref.read(shortenDaysProvider)(_days!);
    } on Object {
      if (mounted) setState(() => _hasFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final now = ref.read(keptChatsProvider)!.days;
    return AppDialog(
      title: texts.fewerDaysTitle,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.cancel,
          autofocus: true,
          onPressed: () => Navigator.pop(context),
        ),
        AppButton(
          label: texts.fewerDaysDo,
          kind: AppButtonKind.danger,
          onPressed: _days == null ? null : () => unawaited(_shorten()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              texts.fewerDaysText(Brand.shortName),
              style: AppTheme.of(context).text(AppTextSizes.body),
            ),
          ),
          const SizedBox(height: 14),
          AppChoices<KeptDays>(
            label: texts.workplaceDays,
            value: _days,
            onChanged: (days) => setState(() => _days = days),
            choices: [
              for (final kept in KeptDays.values)
                if (kept.days < now.days)
                  (
                    value: kept,
                    title: texts.workplaceKept(kept.days),
                    text: null,
                  ),
            ],
          ),
          if (_hasFailed) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failureUnexpected,
            ),
          ],
        ],
      ),
    );
  }
}
