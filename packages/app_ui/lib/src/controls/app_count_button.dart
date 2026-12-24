// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';
import 'app_tooltip.dart';

/// Floats beside the title of a conversation: a symbol and how many of it
/// there are.
class AppCountButton extends StatelessWidget {
  const AppCountButton({
    super.key,
    required this.icon,
    required this.count,
    required this.label,
    this.shortcut = const [],
    required this.onPressed,
  });

  final AppIconData icon;
  final int count;

  /// Says both in words.
  final String label;
  final List<String> shortcut;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return AppGlass(
      isSolid: true,
      child: AppTooltip(
        text: label,
        shortcut: shortcut,
        child: AppPressable(
          label: label,
          onPressed: onPressed,
          builder: (context, state) => Container(
            constraints: const BoxConstraints(
              minWidth: AppControlSizes.touch,
              minHeight: AppControlSizes.touch,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: state.hovered ? colors.hover : null,
              borderRadius: theme.radius(AppRadii.full),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(icon, size: AppTextSizes.title, color: colors.text),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: theme.text(
                    AppTextSizes.small,
                    weight: FontWeight.w600,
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
