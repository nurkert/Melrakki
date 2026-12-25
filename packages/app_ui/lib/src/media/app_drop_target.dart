// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Lies over the place that takes files while they hang over the window, and
/// says what happens when they are let go. It takes no press itself.
class AppDropTarget extends StatelessWidget {
  const AppDropTarget({
    super.key,
    required this.isVisible,
    required this.text,
    required this.note,
    this.padding = const EdgeInsets.all(12),
  });

  final bool isVisible;
  final String text;
  final String note;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: theme.duration(AppDurations.fast),
        child: !isVisible
            ? const SizedBox.expand()
            : Semantics(
                key: const ValueKey('target'),
                container: true,
                liveRegion: true,
                child: ColoredBox(
                  color: colors.window.withValues(alpha: 0.72),
                  child: Padding(
                    padding: padding,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.dialog.withValues(alpha: 0.9),
                        border: Border.all(color: colors.accent, width: 2),
                        borderRadius: theme.radius(AppRadii.xxl),
                      ),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AppIcon(
                                AppIcons.clip,
                                size: AppTextSizes.hero,
                                color: colors.text,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                text,
                                textAlign: TextAlign.center,
                                style: theme.text(
                                  AppTextSizes.heading,
                                  weight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                note,
                                textAlign: TextAlign.center,
                                style: theme.text(
                                  AppTextSizes.small,
                                  color: colors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
