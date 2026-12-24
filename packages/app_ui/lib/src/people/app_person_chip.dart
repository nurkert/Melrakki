// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Somebody who was chosen. A press takes them out again.
class AppPersonChip extends StatelessWidget {
  const AppPersonChip({
    super.key,
    required this.avatar,
    required this.name,
    required this.removeLabel,
    required this.onRemove,
  });

  final Widget avatar;
  final String name;

  /// Says whom a press removes. Read aloud.
  final String removeLabel;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return AppPressable(
      label: removeLabel,
      onPressed: onRemove,
      minSize: isTouchPlatform ? AppControlSizes.touch : 0,
      builder: (context, state) => Container(
        padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 10, 4),
        decoration: BoxDecoration(
          color: state.hovered || state.pressed ? colors.tint : colors.fill,
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            avatar,
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.text(AppTextSizes.small, weight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 6),
            AppIcon(
              AppIcons.close,
              size: AppTextSizes.body,
              color: colors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
