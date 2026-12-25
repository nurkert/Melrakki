// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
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
    this.onArrowUp,
    this.onEscape,
    this.isChanging = false,
    this.onAttach,
    this.attachLabel = '',
    this.attachShortcut = const [],
  });

  final TextEditingController controller;
  final String label;
  final String sendLabel;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;

  /// Never called without text. Null while nothing can be sent; writing goes on.
  final VoidCallback? onSend;

  /// Arrow up while the field is empty.
  final VoidCallback? onArrowUp;

  /// Null leaves the key to whatever is around the field.
  final VoidCallback? onEscape;

  /// A sent message is changed instead of writing a new one.
  final bool isChanging;

  /// Lets somebody choose files. It gets the place of its button on the
  /// screen. Null while none can be sent, such as during a change.
  final ValueChanged<Rect>? onAttach;
  final String attachLabel;
  final List<String> attachShortcut;

  bool _canSend(TextEditingValue value) =>
      onSend != null && value.text.trim().isNotEmpty;

  bool get _isComposing =>
      controller.value.isComposingRangeValid &&
      !controller.value.composing.isCollapsed;

  /// Fixed keys, because they mean something only here.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final special = key == LogicalKeyboardKey.escape
        ? onEscape
        : key == LogicalKeyboardKey.arrowUp && controller.text.isEmpty
        ? onArrowUp
        : null;
    if (special != null && !_isComposing) {
      if (event is KeyDownEvent) special();
      return event is KeyUpEvent
          ? KeyEventResult.ignored
          : KeyEventResult.handled;
    }
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter ||
        event is KeyUpEvent ||
        HardwareKeyboard.instance.isShiftPressed ||
        // The key accepts a suggestion while a word is being composed.
        _isComposing) {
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
          if (onAttach != null)
            Builder(
              builder: (context) => AppTooltip(
                text: attachLabel,
                shortcut: attachShortcut,
                child: AppPressable(
                  label: attachLabel,
                  onPressed: () {
                    final box = context.findRenderObject()! as RenderBox;
                    onAttach!(box.localToGlobal(Offset.zero) & box.size);
                  },
                  builder: (context, state) => AnimatedContainer(
                    duration: theme.duration(AppDurations.fast),
                    width: AppControlSizes.touch,
                    height: AppControlSizes.touch,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: state.hovered || state.pressed
                          ? colors.hover
                          : const Color(0x00000000),
                      shape: BoxShape.circle,
                    ),
                    child: AppIcon(AppIcons.clip, color: colors.text),
                  ),
                ),
              ),
            ),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppControlSizes.touch,
              ),
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  onAttach == null ? 14 : 4,
                  11,
                  8,
                  11,
                ),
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
                  isChanging ? AppIcons.check : AppIcons.send,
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
