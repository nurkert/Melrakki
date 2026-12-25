// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_bubble.dart';

/// How many chose an answer, in numbers and as a part of all.
typedef AppPollShare = ({String text, double part, bool isWinner});

/// One answer of an [AppPoll].
@immutable
final class AppPollOption {
  const AppPollOption({
    required this.text,
    required this.label,
    this.isOwn = false,
    this.share,
    this.found = const [],
  });

  final String text;

  /// All that is to be seen of it, in words.
  final String label;

  /// Whether the user chose it.
  final bool isOwn;

  /// Null while the result is not shown.
  final AppPollShare? share;

  /// What a search found in [text], in its order, without overlaps.
  final List<TextRange> found;
}

/// A poll in a bubble: its question, the answers with how many chose them, and
/// what is known about the result.
///
/// The question is part of the label of the message. Every answer, the line
/// below them and each note are read out by themselves.
class AppPoll extends StatelessWidget {
  const AppPoll({
    super.key,
    required this.question,
    this.found = const [],
    required this.rule,
    this.takesSeveral = false,
    required this.options,
    required this.status,
    this.notes = const [],
    this.onAccent = false,
    this.showLabel,
    this.onShow,
  });

  final String question;

  /// What a search found in [question], in its order, without overlaps.
  final List<TextRange> found;

  /// How many answers somebody can choose.
  final String rule;

  /// The own choice then stands in a square instead of a circle.
  final bool takesSeveral;
  final List<AppPollOption> options;

  /// How many have voted and whether it is over.
  final String status;

  /// What is uncertain about it, each in a sentence.
  final List<String> notes;

  /// Whether it lies on an own bubble.
  final bool onAccent;

  /// The way to the result, while it is not shown.
  final String? showLabel;
  final VoidCallback? onShow;

  static const width = 320.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = onAccent ? colors.onAccent : colors.text;
    final muted = onAccent ? color.withValues(alpha: 0.78) : colors.textMuted;
    final ground = onAccent ? colors.quoteOnAccent : colors.quoteTheirs;
    final small = theme.text(AppTextSizes.small, color: muted);
    final hasOwn = options.any((o) => o.isOwn);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: _Words(
              question,
              found: found,
              style: theme.text(
                AppTextSizes.title,
                weight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
          Semantics(container: true, child: Text(rule, style: small)),
          SizedBox(height: theme.space(6)),
          LayoutBuilder(
            builder: (context, box) {
              final size = MediaQuery.textScalerOf(context)
                  .scale(AppTextSizes.body);
              return Column(
                children: [
                  for (final option in options)
                    _Option(
                      option,
                      hasMark: hasOwn,
                      isSquare: takesSeveral,
                      isNarrow: box.maxWidth < 14 * size,
                      color: color,
                      ring: muted,
                      track: ground,
                    ),
                ],
              );
            },
          ),
          SizedBox(height: theme.space(6)),
          Semantics(container: true, child: Text(status, style: small)),
          for (final note in notes)
            Padding(
              padding: EdgeInsets.only(top: theme.space(4)),
              child: Semantics(
                container: true,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _OnFirstLine(
                      style: small,
                      child: AppIcon(
                        AppIcons.warning,
                        size: AppTextSizes.body,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        note,
                        style: theme.text(AppTextSizes.small, color: color),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (onShow != null)
            Padding(
              padding: EdgeInsets.only(top: theme.space(10)),
              child: AppPressable(
                onPressed: onShow,
                radius: AppRadii.m,
                minSize: AppControlSizes.touch,
                builder: (context, state) => Container(
                  constraints: const BoxConstraints(
                    minHeight: AppControlSizes.touch,
                  ),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: state.hovered
                        ? Color.alphaBlend(colors.hover, ground)
                        : ground,
                    borderRadius: theme.radius(AppRadii.m),
                  ),
                  child: Text(
                    showLabel!,
                    textAlign: TextAlign.center,
                    style: theme.text(
                      AppTextSizes.body,
                      weight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// An answer above its bar. The room for the bar is always there, so that the
/// answers stay where they are when the result comes.
class _Option extends StatelessWidget {
  const _Option(
    this.option, {
    required this.hasMark,
    required this.isSquare,
    required this.isNarrow,
    required this.color,
    required this.ring,
    required this.track,
  });

  final AppPollOption option;

  /// Whether a circle stands before it, empty or not.
  final bool hasMark;
  final bool isSquare;

  /// With large text the numbers get a line of their own, or they would leave
  /// no room for the words.
  final bool isNarrow;
  final Color color, ring, track;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final share = option.share;
    final weight = share?.isWinner ?? false ? FontWeight.w700 : FontWeight.w400;
    final style = theme.text(AppTextSizes.body, weight: weight, color: color);
    final numbers = share == null
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (share.isWinner) ...[
                AppIcon(AppIcons.check, size: AppTextSizes.title, color: color),
                const SizedBox(width: 4),
              ],
              Text(
                share.text,
                style: style.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          );
    return Semantics(
      container: true,
      label: option.label,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppControlSizes.touch),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.only(top: theme.space(6), bottom: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (hasMark) ...[
                    _OnFirstLine(
                      style: style,
                      child: _ChosenMark(
                        isOn: option.isOwn,
                        isSquare: isSquare,
                        color: color,
                        ring: ring,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: _Words(
                      option.text,
                      found: option.found,
                      style: style,
                    ),
                  ),
                  if (numbers != null && !isNarrow) ...[
                    const SizedBox(width: 10),
                    numbers,
                  ],
                ],
              ),
            ),
            if (numbers != null && isNarrow)
              Align(alignment: AlignmentDirectional.centerEnd, child: numbers),
            SizedBox(
              height: 5,
              width: double.infinity,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: share == null ? const Color(0x00000000) : track,
                  borderRadius: theme.radius(AppRadii.full),
                ),
                child: AnimatedFractionallySizedBox(
                  duration: theme.duration(AppDurations.base),
                  curve: Curves.easeOutCubic,
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: (share?.part ?? 0).clamp(0, 1),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: theme.radius(AppRadii.full),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(height: theme.space(5)),
          ],
        ),
      ),
    );
  }
}

/// A circle or a square with a filled one in it, so that it is not the colour
/// that says what was chosen. A check mark would say who has won.
class _ChosenMark extends StatelessWidget {
  const _ChosenMark({
    required this.isOn,
    required this.isSquare,
    required this.color,
    required this.ring,
  });

  final bool isOn, isSquare;
  final Color color, ring;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    BoxDecoration shape(double radius, {Color? fill, Color? edge}) =>
        BoxDecoration(
          color: fill,
          border: edge == null ? null : Border.all(color: edge, width: 1.5),
          borderRadius: isSquare
              ? BorderRadius.circular(radius)
              : theme.radius(AppRadii.full),
        );
    return Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: shape(AppRadii.xs - 1, edge: isOn ? color : ring),
      child: AnimatedScale(
        scale: isOn ? 1 : 0,
        duration: theme.duration(AppDurations.fast),
        child: Container(
          width: 9,
          height: 9,
          decoration: shape(AppRadii.xs / 2, fill: color),
        ),
      ),
    );
  }
}

/// Something small in the middle of the first line of a text beside it.
class _OnFirstLine extends StatelessWidget {
  const _OnFirstLine({required this.style, required this.child});

  final TextStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(
      minHeight:
          MediaQuery.textScalerOf(context).scale(style.fontSize!) *
          style.height!,
    ),
    child: Center(widthFactor: 1, heightFactor: 1, child: child),
  );
}

/// Words of somebody else. Signs that pile up on a letter stay in their room.
class _Words extends StatelessWidget {
  const _Words(this.text, {required this.found, required this.style});

  final String text;
  final List<TextRange> found;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final mark = foundTextStyle(AppTheme.of(context));
    return ClipRect(
      child: Text.rich(
        TextSpan(
          children: [
            for (final (start, end, isFound) in splitAt(found, 0, text.length))
              TextSpan(
                text: text.substring(start, end),
                style: isFound ? mark : null,
              ),
          ],
        ),
        style: style,
      ),
    );
  }
}
