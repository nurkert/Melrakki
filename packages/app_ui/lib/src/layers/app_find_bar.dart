// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../controls/app_spinner.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_glass.dart';

/// A way from one hit to another. Without [onPressed] there is none.
typedef AppFindStep = ({
  String label,
  List<String> shortcut,
  VoidCallback? onPressed,
});

/// Searches what lies below it: a field, which hit of how many is shown, and
/// the ways to the hits above and below.
class AppFindBar extends StatelessWidget {
  const AppFindBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.label,
    this.count = '',
    this.countLabel,
    this.isBusy = false,
    required this.above,
    required this.below,
    required this.closeLabel,
    this.note,
    this.noteAction,
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String label;

  /// Such as "3 of 27", and the same in whole words. Read when it changes.
  final String count;
  final String? countLabel;
  final bool isBusy;

  /// Enter goes up, Shift and Enter down: the search begins at the lower end.
  final AppFindStep above, below;
  final String closeLabel;

  /// Below the field, such as how far was looked, and what can be done about
  /// it. Read when it changes.
  final String? note;
  final Widget? noteAction;
  final ValueChanged<String> onChanged;

  /// Also after Esc.
  final VoidCallback onClose;

  bool get _isComposing {
    final composing = controller.value.composing;
    return composing.isValid && !composing.isCollapsed;
  }

  /// Wherever the keyboard is in the bar.
  KeyEventResult _onEscape(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        _isComposing) {
      return KeyEventResult.ignored;
    }
    onClose();
    return KeyEventResult.handled;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _isComposing) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        final isBack = HardwareKeyboard.instance.isShiftPressed;
        (isBack ? below : above).onPressed?.call();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    Widget step(AppIconData icon, AppFindStep step) => AppIconButton(
      icon: AppIcon(icon),
      label: step.label,
      shortcut: step.shortcut,
      touch: isTouchPlatform,
      onPressed: step.onPressed,
    );
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onEscape,
      child: AppGlass(
        isSolid: true,
        radius: note == null && noteAction == null
            ? AppRadii.full
            : AppRadii.xl,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: AppControlSizes.touch,
            maxWidth: 460,
          ),
          padding: EdgeInsets.symmetric(horizontal: isTouchPlatform ? 0 : 6),
          child: LayoutBuilder(
            builder: (context, space) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: AppControlSizes.touch,
                  ),
                  child: Row(
                    children: [
                      AppIconButton(
                        icon: AppIcon(AppIcons.close),
                        label: closeLabel,
                        touch: isTouchPlatform,
                        onPressed: onClose,
                      ),
                      SizedBox(width: isTouchPlatform ? 0 : 6),
                      Expanded(
                        child: Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onKeyEvent: _onKey,
                          child: AppTextInput(
                            controller: controller,
                            focusNode: focusNode,
                            label: label,
                            placeholder: label,
                            action: TextInputAction.search,
                            onChanged: onChanged,
                            onSubmitted: (_) => above.onPressed?.call(),
                          ),
                        ),
                      ),
                      SizedBox(width: isTouchPlatform ? 4 : 8),
                      if (isBusy)
                        const AppLateSpinner()
                      else if (count.isNotEmpty)
                        Semantics(
                          liveRegion: true,
                          label: countLabel,
                          excludeSemantics: countLabel != null,
                          child: ConstrainedBox(
                            // Large words go on two lines and leave the field its room.
                            constraints: BoxConstraints(
                              maxWidth: space.maxWidth * 0.28,
                            ),
                            child: Text(
                              count,
                              textAlign: TextAlign.end,
                              style: theme
                                  .text(
                                    AppTextSizes.small,
                                    color: theme.colors.textMuted,
                                  )
                                  // It must not move while somebody goes through.
                                  .copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ),
                        ),
                      if (!isTouchPlatform) const SizedBox(width: 4),
                      step(AppIcons.above, above),
                      step(AppIcons.below, below),
                    ],
                  ),
                ),
                if (note != null || noteAction != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      16,
                      0,
                      10,
                      10,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        if (note != null)
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              note!,
                              style: theme.text(
                                AppTextSizes.small,
                                color: theme.colors.textMuted,
                              ),
                            ),
                          ),
                        ?noteAction,
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
