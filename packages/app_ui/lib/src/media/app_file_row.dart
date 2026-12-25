// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_picture.dart';

/// A file on one quiet line: what kind it is, its name, and its size or what is
/// wrong with it. What can be done now stands at its end.
class AppFileRow extends StatelessWidget {
  const AppFileRow({
    super.key,
    required this.icon,
    required this.name,
    required this.text,
    this.image,
    this.warning,
    this.onAccent = false,
    this.isRunning = false,
    this.progress,
    this.action,
  });

  final AppIconData icon;
  final String name;

  /// Below the name.
  final String text;

  /// Instead of the symbol.
  final ui.Image? image;

  /// What is wrong with it, on a line of its own.
  final String? warning;

  /// Whether it lies on an own bubble.
  final bool onAccent;

  /// See [AppProgressRing]. It surrounds the symbol.
  final bool isRunning;
  final double? progress;
  final AppFileAction? action;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = onAccent ? colors.onAccent : colors.text;
    final muted = onAccent ? color.withValues(alpha: 0.78) : colors.textMuted;
    final action = this.action;
    const side = AppControlSizes.touch;
    return Row(
      children: [
        Container(
          width: side,
          height: side,
          alignment: Alignment.center,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: onAccent ? colors.quoteOnAccent : colors.quoteTheirs,
            borderRadius: theme.radius(isRunning ? AppRadii.full : AppRadii.m),
          ),
          child: isRunning
              ? Stack(
                  alignment: Alignment.center,
                  children: [
                    AppProgressRing(
                      value: progress,
                      size: side - 4,
                      color: color,
                    ),
                    AppIcon(icon, size: AppTextSizes.title, color: color),
                  ],
                )
              : image != null
              ? AppPicture(image: image)
              : AppIcon(icon, color: color),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // The end says what it is, so it is never cut away.
              AppFileName(
                name,
                style: theme.text(
                  AppTextSizes.body,
                  weight: FontWeight.w600,
                  color: color,
                ),
              ),
              Text(text, style: theme.text(AppTextSizes.small, color: muted)),
              if (warning case final warning?)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: AppIcon(
                          AppIcons.warning,
                          size: AppTextSizes.body,
                          // On the dark bubble the warning colour is hard to
                          // read; the symbol and the words say it.
                          color: onAccent ? color : colors.warning,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          warning,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: FontWeight.w600,
                            color: onAccent ? color : colors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (action != null) ...[
          const SizedBox(width: 6),
          AppPressable(
            onPressed: action.onPressed,
            label: action.label,
            minSize: side,
            builder: (context, state) => AppIcon(action.icon, color: color),
          ),
        ],
      ],
    );
  }
}

/// The control at the end of an [AppFileRow].
@immutable
final class AppFileAction {
  const AppFileAction(this.icon, this.label, this.onPressed);

  final AppIconData icon;
  final String label;
  final VoidCallback onPressed;
}

/// The name of a file on at most two lines. What is too long is cut in the
/// middle: its end says what it is.
class AppFileName extends StatelessWidget {
  const AppFileName(this.name, {super.key, required this.style});

  final String name;
  final TextStyle style;

  static const _most = 2;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final whole = DefaultTextStyle.of(context).style.merge(style);
      final painter = TextPainter(
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: _most,
      );
      bool fits(String text) {
        painter
          ..text = TextSpan(text: text, style: whole)
          ..layout(maxWidth: box.maxWidth);
        return !painter.didExceedMaxLines;
      }

      var shown = name;
      if (!fits(name)) {
        final signs = name.characters;
        final end = signs.takeLast(12);
        var (low, high) = (0, signs.length - 12);
        while (low < high) {
          final middle = (low + high + 1) ~/ 2;
          fits('${signs.take(middle)}…$end') ? low = middle : high = middle - 1;
        }
        shown = '${signs.take(low)}…$end';
      }
      painter.dispose();
      return Semantics(
        label: name,
        excludeSemantics: true,
        child: Text(
          shown,
          maxLines: _most,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      );
    },
  );
}
