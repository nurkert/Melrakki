// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_input.dart';

/// The field for a new message with its send button.
///
/// With a keyboard Enter sends and Shift+Enter starts a new line; on phones
/// Enter starts a new line, as everywhere there.
class AppComposer extends StatelessWidget {
  const AppComposer({
    super.key,
    required this.controller,
    required this.label,
    required this.sendLabel,
    required this.onSend,
    this.focusNode,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String sendLabel;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;

  /// Never called without text. Null while nothing can be sent; writing goes on.
  final VoidCallback? onSend;

  bool _canSend(TextEditingValue value) =>
      onSend != null && value.text.trim().isNotEmpty;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter ||
        event is KeyUpEvent ||
        HardwareKeyboard.instance.isShiftPressed ||
        // The key accepts a suggestion while a word is being composed.
        (controller.value.isComposingRangeValid &&
            !controller.value.composing.isCollapsed)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && _canSend(controller.value)) onSend!();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return AppGlass(
      radius: AppRadii.xxl,
      padding: const EdgeInsets.all(5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppControlSizes.touch,
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(14, 11, 8, 11),
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: _onKey,
                  child: AppTextInput(
                    controller: controller,
                    focusNode: focusNode,
                    label: label,
                    placeholder: label,
                    minLines: 1,
                    maxLines: 6,
                    isProse: true,
                    capitalization: TextCapitalization.sentences,
                    action: TextInputAction.newline,
                    onChanged: onChanged,
                  ),
                ),
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: controller,
            builder: (context, value, _) => AppPressable(
              label: sendLabel,
              onPressed: _canSend(value) ? onSend : null,
              builder: (context, state) => Container(
                width: AppControlSizes.touch,
                height: AppControlSizes.touch,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.accent,
                  shape: BoxShape.circle,
                ),
                child: AppIcon(
                  AppIcons.send,
                  size: AppTextSizes.heading,
                  color: colors.onAccent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
