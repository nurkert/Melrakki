// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_spinner.dart';
import '../controls/app_tooltip.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_glass.dart';

/// Says what has just happened, with one way to act on it, such as undo.
class AppToast extends StatelessWidget {
  const AppToast({
    super.key,
    required this.text,
    this.isBusy = false,
    this.actionLabel,
    this.shortcut = const [],
    this.onAction,
  }) : assert((actionLabel == null) == (onAction == null));

  final String text;

  /// It goes on, and the action stops it.
  final bool isBusy;

  /// Null only says it.
  final String? actionLabel;
  final List<String> shortcut;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final label = actionLabel;
    // Long words on a phone keep the whole width.
    final isBelow =
        MediaQuery.sizeOf(context).width < 500 &&
        MediaQuery.textScalerOf(context).scale(text.length.toDouble()) > 60;
    final action = label == null
        ? null
        : AppTooltip(
            text: label,
            shortcut: shortcut,
            child: AppPressable(
              onPressed: onAction,
              minSize: isTouchPlatform ? AppControlSizes.touch : 0,
              builder: (context, state) => Container(
                margin: const EdgeInsets.symmetric(horizontal: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: state.hovered ? colors.hover : null,
                  borderRadius: theme.radius(AppRadii.full),
                ),
                child: Text(
                  label,
                  style: theme.text(
                    AppTextSizes.small,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          );
    final line = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 18),
        if (isBusy) ...[
          const AppSpinner(size: AppTextSizes.title),
          const SizedBox(width: 10),
        ],
        Flexible(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(text, style: theme.text(AppTextSizes.small)),
          ),
        ),
        if (action != null && !isBelow) action else const SizedBox(width: 18),
      ],
    );
    return Semantics(
      container: true,
      liveRegion: true,
      explicitChildNodes: true,
      child: AppGlass(
        isSolid: true,
        radius: AppRadii.xl,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppControlSizes.touch,
            maxWidth: 460,
          ),
          child: action == null || !isBelow
              ? line
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(children: [Expanded(child: line)]),
                    action,
                    const SizedBox(height: 4),
                  ],
                ),
        ),
      ),
    );
  }
}
