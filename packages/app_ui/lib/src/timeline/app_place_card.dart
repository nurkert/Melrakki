// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_bubble.dart';

/// A place in a bubble: its numbers, what kind of place it is, what the sender
/// calls it, and the way to a map. There is no picture of a map, because
/// loading one would tell somebody else.
///
/// Only the way to the map is read out by itself. The rest is part of the label
/// of the message.
class AppPlaceCard extends StatelessWidget {
  const AppPlaceCard({
    super.key,
    required this.coordinates,
    required this.text,
    this.name,
    this.found = const [],
    this.onAccent = false,
    required this.openLabel,
    required this.onOpen,
  });

  /// Always the first and the largest, so that no name hides them.
  final String coordinates;

  /// What it is, and how exactly it is known.
  final String text;

  /// In the words of the sender.
  final String? name;

  /// What a search found in [name], in its order, without overlaps.
  final List<TextRange> found;

  /// Whether it lies on an own bubble.
  final bool onAccent;
  final String openLabel;
  final VoidCallback onOpen;

  static const width = 300.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = onAccent ? colors.onAccent : colors.text;
    final muted = onAccent ? color.withValues(alpha: 0.78) : colors.textMuted;
    final ground = onAccent ? colors.quoteOnAccent : colors.quoteTheirs;
    const side = AppControlSizes.touch;
    final name = this.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              Container(
                width: side,
                height: side,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: ground,
                  borderRadius: theme.radius(AppRadii.m),
                ),
                child: AppIcon(AppIcons.place, color: color),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      coordinates,
                      style: theme
                          .text(
                            AppTextSizes.body,
                            weight: FontWeight.w600,
                            color: color,
                          )
                          .copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    Text(
                      text,
                      style: theme.text(AppTextSizes.small, color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (name != null)
          // Signs that pile up on a letter must not reach the numbers.
          ClipRect(
            child: Padding(
              padding: EdgeInsets.fromLTRB(4, theme.space(10), 4, 0),
              child: ExcludeSemantics(
                child: Text.rich(
                  TextSpan(
                    children: [
                      for (final (start, end, isFound) in splitAt(
                        found,
                        0,
                        name.length,
                      ))
                        TextSpan(
                          text: name.substring(start, end),
                          style: isFound ? foundTextStyle(theme) : null,
                        ),
                    ],
                  ),
                  style: theme.text(AppTextSizes.body, color: color),
                ),
              ),
            ),
          ),
        SizedBox(height: theme.space(10)),
        AppPressable(
          onPressed: onOpen,
          radius: AppRadii.m,
          minSize: side,
          builder: (context, state) => Container(
            constraints: const BoxConstraints(minHeight: side),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: state.hovered
                  ? Color.alphaBlend(colors.hover, ground)
                  : ground,
              borderRadius: theme.radius(AppRadii.m),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AppIcon(AppIcons.open, size: AppTextSizes.title, color: color),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    openLabel,
                    textAlign: TextAlign.center,
                    style: theme.text(
                      AppTextSizes.body,
                      weight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
