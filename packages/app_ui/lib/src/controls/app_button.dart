// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_pressable.dart';
import 'app_spinner.dart';
import 'app_tooltip.dart';

enum AppButtonKind {
  primary,
  secondary,

  /// Destroys something. Only for the last step, after an explanation.
  danger,

  /// Text only, for a way that is there but not recommended.
  quiet,
}

/// A button with a text and optionally an icon before it.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.secondary,
    this.icon,
    this.autofocus = false,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final Widget? icon;
  final bool autofocus;

  /// Shows that the work has begun. Presses do nothing meanwhile, but the
  /// button keeps the keyboard focus.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final (ground, foreground) = switch (kind) {
      AppButtonKind.primary => (colors.text, colors.window),
      AppButtonKind.secondary => (colors.tint, colors.text),
      AppButtonKind.danger => (colors.warning, colors.window),
      AppButtonKind.quiet => (const Color(0x00000000), colors.text),
    };
    final leading = busy
        ? AppSpinner(size: AppTextSizes.title, color: foreground)
        : icon;
    return AppPressable(
      onPressed: busy && onPressed != null ? () {} : onPressed,
      autofocus: autofocus,
      minSize: AppControlSizes.touch,
      builder: (context, state) => AnimatedContainer(
        duration: theme.duration(AppDurations.fast),
        constraints: const BoxConstraints(minHeight: AppControlSizes.regular),
        padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 8),
        decoration: BoxDecoration(
          // Filled buttons already stand out; the press answers there.
          color:
              state.hovered &&
                  (kind == AppButtonKind.secondary ||
                      kind == AppButtonKind.quiet)
              ? Color.alphaBlend(colors.hover, ground)
              : ground,
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (leading != null) ...[
              IconTheme(
                data: IconThemeData(
                  color: foreground,
                  size: AppTextSizes.title,
                ),
                child: leading,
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
/// as the tooltip together with [shortcut].
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.touch = false,
    this.shortcut = const [],
  });

  final Widget icon;
  final String label;

  /// The translated keys of the action, from the registry.
  final List<String> shortcut;
  final VoidCallback? onPressed;

  /// Whether fingers use it. The reacting area grows, the circle too.
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final size = touch ? AppControlSizes.touch : AppControlSizes.compact;
    return AppTooltip(
      text: label,
      shortcut: shortcut,
      child: AppPressable(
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
      ),
    );
  }
}

/// A small way to act inside a line of text.
class AppTextLink extends StatelessWidget {
  const AppTextLink({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return AppPressable(
      onPressed: onPressed,
      // On phones as large as every other control.
      minSize: isTouchPlatform ? AppControlSizes.touch : 26,
      builder: (context, state) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          label,
          style: theme
              .text(AppTextSizes.caption, weight: FontWeight.w600)
              .copyWith(
                decoration: TextDecoration.underline,
                decorationColor: state.hovered
                    ? theme.colors.text
                    : theme.colors.textMuted,
              ),
        ),
      ),
    );
  }
}
