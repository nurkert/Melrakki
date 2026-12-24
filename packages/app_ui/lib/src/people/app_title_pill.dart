// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Names the open conversation. Floats above its messages.
class AppTitlePill extends StatelessWidget {
  const AppTitlePill({
    super.key,
    required this.avatar,
    required this.title,
    this.subtitle,
    this.warns = false,
    this.onPressed,
    this.pressHint,
  });

  final Widget avatar;
  final String title;
  final String? subtitle;

  /// Whether [subtitle] is a warning.
  final bool warns;

  /// Opens more about whom it names. Null makes it a plain title.
  final VoidCallback? onPressed;

  /// Read aloud: what a press does.
  final String? pressHint;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = warns ? theme.colors.warning : theme.colors.textMuted;
    final pill = AppGlass(
      // It lies on text, and it has to be read.
      isSolid: true,
      padding: const EdgeInsetsDirectional.fromSTEB(5, 5, 20, 5),
      child: Semantics(
        container: true,
        header: true,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: avatar),
            const SizedBox(width: 11),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(
                      AppTextSizes.title,
                      weight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (warns) ...[
                          AppIcon(
                            AppIcons.unlocked,
                            size: AppTextSizes.small,
                            color: color,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(AppTextSizes.small, color: color),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (onPressed == null) return pill;
    return MergeSemantics(
      child: Semantics(
        hint: pressHint,
        child: AppPressable(onPressed: onPressed, builder: (_, _) => pill),
      ),
    );
  }
}
