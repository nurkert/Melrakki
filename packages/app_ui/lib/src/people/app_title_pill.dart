// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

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
  });

  final Widget avatar;
  final String title;
  final String? subtitle;

  /// Whether [subtitle] is a warning.
  final bool warns;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = warns ? theme.colors.warning : theme.colors.textMuted;
    return AppGlass(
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
  }
}
