// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';

enum AppButtonKind { primary, secondary }

/// A button with a text and optionally an icon before it.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.secondary,
    this.icon,
    this.autofocus = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final Widget? icon;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final primary = kind == AppButtonKind.primary;
    final foreground = primary ? colors.window : colors.text;
    return AppPressable(
      onPressed: onPressed,
      autofocus: autofocus,
      minSize: AppControlSizes.touch,
      builder: (context, state) => AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        constraints: const BoxConstraints(minHeight: AppControlSizes.regular),
        padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 8),
        decoration: BoxDecoration(
          color: primary
              ? colors.text
              : Color.alphaBlend(
                  state.hovered ? colors.hover : const Color(0x00000000),
                  colors.tint,
                ),
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              IconTheme(
                data: IconThemeData(
                  color: foreground,
                  size: AppTextSizes.title,
                ),
                child: icon!,
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: theme.text(
                  AppTextSizes.body,
                  weight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A round button that shows only an icon. [label] is read aloud and appears
/// as the tooltip, so it is required.
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.touch = false,
  });

  final Widget icon;
  final String label;
  final VoidCallback? onPressed;

  /// Whether fingers use it. The reacting area grows, the circle too.
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final size = touch ? AppControlSizes.touch : AppControlSizes.compact;
    return AppPressable(
      onPressed: onPressed,
      label: label,
      builder: (context, state) => AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: state.hovered || state.pressed
              ? theme.colors.hover
              : const Color(0x00000000),
          shape: BoxShape.circle,
        ),
        child: IconTheme(
          data: IconThemeData(
            color: theme.colors.text,
            size: AppTextSizes.heading,
          ),
          child: icon,
        ),
      ),
    );
  }
}
