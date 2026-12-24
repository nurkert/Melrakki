// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';

/// One of a few choices, side by side.
class AppSegmented<T> extends StatelessWidget {
  const AppSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.touch = false,
  }) : assert(options.length > 1);

  /// Every choice with its text, in display order.
  final Map<T, String> options;
  final T value;
  final ValueChanged<T>? onChanged;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        // A quiet ground, so that the words read as one choice. The chosen one
        // stands out from it in both looks.
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.card,
          border: Border.all(color: colors.separator),
          borderRadius: theme.radius(AppRadii.xl),
        ),
        child: Wrap(
          children: [
            for (final MapEntry(key: option, value: text) in options.entries)
              AppPressable(
                selected: option == value,
                onPressed: onChanged == null
                    ? null
                    : () {
                        if (option != value) onChanged!(option);
                      },
                builder: (context, state) => AnimatedContainer(
                  duration: theme.duration(AppDurations.fast),
                  constraints: BoxConstraints(
                    minHeight: touch
                        ? AppControlSizes.touch
                        : AppControlSizes.compact,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: option == value
                        ? colors.selected
                        : state.hovered
                        ? colors.hover
                        : const Color(0x00000000),
                    borderRadius: theme.radius(AppRadii.full),
                    boxShadow: option == value
                        ? theme.shadow(colors.liftShadow)
                        : null,
                  ),
                  child: Align(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Text(
                      text,
                      style: theme.text(
                        touch ? AppTextSizes.body : AppTextSizes.small,
                        // Weight and ground change too: colour is not the only
                        // cue.
                        weight: option == value
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: option == value ? colors.text : colors.textMuted,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
