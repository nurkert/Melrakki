// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

/// The last way out. It takes reading and typing a word, so that nobody gets
/// here by a wrong click.
class EraseDialog extends StatefulWidget {
  const EraseDialog({
    super.key,
    this.text,
    this.label,
    this.warning,
    this.isBusy = false,
    this.onErase,
  });

  /// What goes and what stays, if it is not the last way out.
  final String? text;

  /// On the button that does it.
  final String? label;
  final String? warning;
  final bool isBusy;

  /// Without it, the dialog closes and gives true.
  final VoidCallback? onErase;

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
          isHeld: widget.isBusy,
          actions: [
            AppButton(
              label: texts.cancel,
              onPressed: widget.isBusy
                  ? null
                  : () => Navigator.pop(context, false),
            ),
            AppButton(
              label: widget.label ?? texts.lockErase,
              kind: AppButtonKind.danger,
              busy: widget.isBusy,
              onPressed: matches
                  ? widget.onErase ?? () => Navigator.pop(context, true)
                  : null,
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  widget.text ?? texts.eraseText,
                  style: theme.text(AppTextSizes.body),
                ),
              ),
              if (widget.warning case final warning?) ...[
                const SizedBox(height: 14),
                AppNotice(
                  icon: AppIcon(AppIcons.warning),
                  tone: AppNoticeTone.warning,
                  text: warning,
                ),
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
