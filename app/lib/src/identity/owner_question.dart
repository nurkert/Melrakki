// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

/// Whose a compared device is. Nothing is chosen beforehand, and the button
/// that goes on belongs to whoever shows it: without an answer it does nothing.
class OwnerQuestion extends StatelessWidget {
  const OwnerQuestion({
    super.key,
    required this.isMine,
    required this.onChanged,
  });

  /// Null until the user has chosen.
  final bool? isMine;

  /// Null while the answer is being stored.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppChoices<bool>(
          label: texts.ownerQuestion,
          value: isMine,
          onChanged: onChanged,
          choices: [
            (value: true, title: texts.ownerMine, text: texts.ownerMineText),
            (value: false, title: texts.ownerOther, text: texts.ownerOtherText),
          ],
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            texts.ownerNote,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ),
      ],
    );
  }
}
