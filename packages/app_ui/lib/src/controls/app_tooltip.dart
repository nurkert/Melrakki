// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_key_cap.dart';

/// Names a control without a text while the pointer rests on it, and teaches
/// its shortcut. Screen readers get the name from the control itself.
class AppTooltip extends StatelessWidget {
  const AppTooltip({
    super.key,
    required this.text,
    this.shortcut = const [],
    required this.child,
  });

  final String text;
  final List<String> shortcut;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Overlay.maybeOf(context) == null) return child;
    final theme = AppTheme.of(context);
    return RawTooltip(
      semanticsTooltip: null,
      hoverDelay: const Duration(milliseconds: 500),
      ignorePointer: true,
      positionDelegate: (position) => positionDependentBox(
        size: position.overlaySize,
        childSize: position.tooltipSize,
        target: position.target,
        verticalOffset: position.targetSize.height / 2 + 6,
        preferBelow: true,
      ),
      tooltipBuilder: (context, animation) => FadeTransition(
        opacity: animation,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8),
          padding: const EdgeInsets.fromLTRB(11, 6, 11, 6),
          decoration: BoxDecoration(
            color: theme.colors.dialog,
            borderRadius: theme.radius(AppRadii.s),
            boxShadow: theme.shadow(theme.colors.floatingShadow),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(text, style: theme.text(AppTextSizes.small)),
              ),
              if (shortcut.isNotEmpty) ...[
                const SizedBox(width: 9),
                AppKeyCaps(shortcut),
              ],
            ],
          ),
        ),
      ),
      child: child,
    );
  }
}
