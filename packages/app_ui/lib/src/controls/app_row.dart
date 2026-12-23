// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';

/// One thing that can be done or looked at in a dialog: a symbol, its name,
/// and what is set now.
class AppRow extends StatelessWidget {
  const AppRow({
    super.key,
    required this.icon,
    required this.title,
    this.text,
    this.value,
    this.warns = false,
    this.leads = true,
    this.onPressed,
  });

  final AppIconData icon;
  final String title;

  /// Below the title.
  final String? text;

  /// What is set now, at the end of the line or below it.
  final String? value;

  /// Something is wrong, or this takes something away.
  final bool warns;

  /// Opens another page, which a small arrow shows.
  final bool leads;

  /// Null only shows it.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = warns ? colors.warning : colors.text;
    final quiet = theme.text(AppTextSizes.small, color: colors.textMuted);
    Widget content(Color? ground) => Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: theme.space(8)),
      decoration: BoxDecoration(
        color: ground,
        borderRadius: theme.radius(AppRadii.m),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 32,
            child: Center(
              child: AppIcon(
                icon,
                color: warns ? colors.warning : colors.textMuted,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  // A long value goes below.
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text(
                        title,
                        style: theme.text(
                          AppTextSizes.body,
                          weight: FontWeight.w500,
                          color: color,
                        ),
                      ),
                      if (value != null) Text(value!, style: quiet),
                    ],
                  ),
                ),
                if (text != null) Text(text!, style: quiet),
              ],
            ),
          ),
          if (leads && onPressed != null) ...[
            const SizedBox(width: 8),
            AppIcon(
              AppIcons.chevron,
              mirrored: true,
              size: AppTextSizes.body,
              color: colors.textMuted,
            ),
          ],
        ],
      ),
    );
    if (onPressed == null) return MergeSemantics(child: content(null));
    return AppPressable(
      onPressed: onPressed,
      radius: AppRadii.m,
      shrinks: false,
      builder: (context, state) =>
          content(state.hovered || state.pressed ? colors.hover : null),
    );
  }
}
