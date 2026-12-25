// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

/// The last way out. It takes reading and typing a word, so that nobody gets
/// here by a wrong click.
class EraseDialog extends StatefulWidget {
  const EraseDialog({super.key, this.note});

  /// What helps before it.
  final String? note;

  @override
  State<EraseDialog> createState() => _EraseDialogState();
}

class _EraseDialogState extends State<EraseDialog> {
  final _word = TextEditingController();

  @override
  void dispose() {
    _word.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return ValueListenableBuilder(
      valueListenable: _word,
      builder: (context, value, _) {
        final matches =
            value.text.trim().toUpperCase() == texts.eraseWord.toUpperCase();
        return AppDialog(
          title: texts.eraseTitle,
          closeLabel: texts.close,
          actions: [
            AppButton(
              label: texts.cancel,
              onPressed: () => Navigator.pop(context, false),
            ),
            AppButton(
              label: texts.lockErase,
              kind: AppButtonKind.danger,
              onPressed: matches ? () => Navigator.pop(context, true) : null,
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  texts.eraseText,
                  style: theme.text(AppTextSizes.body),
                ),
              ),
              if (widget.note case final note?) ...[
                const SizedBox(height: 14),
                AppNotice(icon: AppIcon(AppIcons.info), text: note),
              ],
              const SizedBox(height: 20),
              AppTextField(
                label: texts.eraseField(texts.eraseWord),
                controller: _word,
                autofocus: true,
                action: TextInputAction.done,
              ),
            ],
          ),
        );
      },
    );
  }
}
