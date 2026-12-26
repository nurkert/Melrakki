// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_bubble.dart';
import 'app_timeline_view.dart';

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
    this.isAt = false,
    this.onPressed,
  });

  final String text;

  /// What is to be seen of it, in words. That it is chosen is said besides, if
  /// it can be pressed.
  final String label;

  /// Whether the user chose it.
  final bool isOwn;

  /// Null while the result is not shown.
  final AppPollShare? share;

  /// What a search found in [text], in its order, without overlaps.
  final List<TextRange> found;

  /// Whether the keyboard is at this answer. The message around it has the
  /// focus.
  final bool isAt;

  /// Chooses it, or takes it back. Null where nobody can choose.
  final VoidCallback? onPressed;
}

/// A poll in a bubble: its question, the answers with how many chose them, and
/// what is known about the result.
///
/// The question is part of the label of the message. Every answer and each line
/// below them are read out by themselves, in the order they stand in.
class AppPoll extends StatelessWidget {
  const AppPoll({
    super.key,
    required this.question,
    this.found = const [],
    required this.rule,
    this.takesSeveral = false,
    required this.options,
    required this.status,
    this.votesLabel,
    this.onVotes,
    this.isWaiting = false,
    this.ownNote,
    this.doubt,
    this.moreLabel,
    this.onMore,
    this.onAccent = false,
    this.showLabel,
    this.onShow,
  });

  final String question;

  /// What a search found in [question], in its order, without overlaps.
  final List<TextRange> found;

  /// How many answers somebody can choose.
  final String rule;

  /// The sign of the own choice is then a square instead of a circle.
  final bool takesSeveral;
  final List<AppPollOption> options;

  /// How many have voted and whether it is over.
  final String status;

  /// The way to who voted for what, on the line of the [status].
  final String? votesLabel;
  final VoidCallback? onVotes;

  /// Whether the own choice is not at the server yet. The [status] says it too.
  final bool isWaiting;

  /// Why the own vote does not count. No warning, but never hidden.
  final String? ownNote;

  /// What matters most of all that is uncertain, in a few words with the sign
  /// of a warning. Everything else is behind [onMore].
  final String? doubt;

  /// The way to everything there is to know about the result, if there is
  /// something. It is one target together with the [doubt].
  final String? moreLabel;
  final VoidCallback? onMore;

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
    final hasMarks = options.any((o) => o.isOwn || o.onPressed != null);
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
                      hasMark: hasMarks,
                      isWaiting: isWaiting,
                      isSquare: takesSeveral,
                      isNarrow: box.maxWidth < 14 * size,
                      color: color,
                      track: ground,
                    ),
                ],
              );
            },
          ),
          SizedBox(height: theme.space(6)),
          if (onVotes == null)
            Semantics(container: true, child: Text(status, style: small))
          else
            AppPressable(
              label: [status, votesLabel!].join(', '),
              onPressed: onVotes,
              radius: AppRadii.s,
              minSize: AppControlSizes.touch,
              builder: (context, state) => _LeadingLine(
                text: status,
                label: votesLabel!,
                color: muted,
                labelColor: color,
                line: state.hovered ? color : muted,
              ),
            ),
          if (ownNote case final note?)
            Padding(
              padding: EdgeInsets.only(top: theme.space(4)),
              child: Semantics(
                container: true,
                child: Text(
                  note,
                  style: theme.text(
                    AppTextSizes.small,
                    weight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ),
          if (onMore != null)
            AppPressable(
              label: [?doubt, moreLabel!].join(', '),
              onPressed: onMore,
              radius: AppRadii.s,
              minSize: AppControlSizes.touch,
              builder: (context, state) => _LeadingLine(
                text: doubt,
                warns: doubt != null,
                label: moreLabel!,
                color: color,
                line: state.hovered ? color : muted,
              ),
            ),
          if (onShow != null)
            Padding(
              padding: EdgeInsets.only(top: theme.space(10)),
              child: AppPressable(
                onPressed: onShow,
                radius: AppRadii.m,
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
    required this.isWaiting,
    required this.isNarrow,
    required this.color,
    required this.track,
  });

  final AppPollOption option;

  /// Whether there is room for the sign of the own choice, so that all answers
  /// begin at the same place. An empty one is something to press: where nobody
  /// can choose, what was not chosen has none.
  final bool hasMark;
  final bool isSquare;

  /// The own choice is paler, as a message on its way.
  final bool isWaiting;

  /// With large text the numbers get a line of their own, or they would leave
  /// no room for the words.
  final bool isNarrow;
  final Color color, track;

  @override
  Widget build(BuildContext context) {
    final onPressed = option.onPressed;
    return onPressed == null
        ? Semantics(
            container: true,
            label: option.label,
            excludeSemantics: true,
            child: _look(context, isHovered: false),
          )
        : _KeyboardAt(
            isAt: option.isAt,
            child: AppPressable(
              label: option.label,
              selected: option.isOwn,
              onPressed: onPressed,
              radius: AppRadii.m,
              shrinks: false,
              builder: (context, state) =>
                  _look(context, isHovered: state.hovered || state.pressed),
            ),
          );
  }

  Widget _look(BuildContext context, {required bool isHovered}) {
    final theme = AppTheme.of(context);
    final share = option.share;
    final weight = share?.isWinner ?? false ? FontWeight.w700 : FontWeight.w400;
    final style = theme.text(AppTextSizes.body, weight: weight, color: color);
    Widget? numbers;
    if (share != null) {
      final text = Text(
        share.text,
        style: style.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      numbers = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (share.isWinner) ...[
            AppIcon(AppIcons.check, size: AppTextSizes.title, color: color),
            const SizedBox(width: 4),
          ],
          if (isNarrow) Flexible(child: text) else text,
        ],
      );
    }
    return ConstrainedBox(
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
                    child: option.isOwn || option.onPressed != null
                        ? _ChosenMark(
                            isOn: option.isOwn,
                            isWaiting: isWaiting,
                            isSquare: isSquare,
                            color: color,
                            ground: isHovered ? track : null,
                          )
                        : const SizedBox(width: _ChosenMark.size),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: _Words(option.text, found: option.found, style: style),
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
    );
  }
}

/// Shows that the keyboard is at an answer, and brings that into view.
class _KeyboardAt extends StatefulWidget {
  const _KeyboardAt({required this.isAt, required this.child});

  final bool isAt;
  final Widget child;

  @override
  State<_KeyboardAt> createState() => _KeyboardAtState();
}

class _KeyboardAtState extends State<_KeyboardAt> {
  @override
  void initState() {
    super.initState();
    _reveal(false);
  }

  @override
  void didUpdateWidget(_KeyboardAt old) {
    super.didUpdateWidget(old);
    _reveal(old.isAt);
  }

  void _reveal(bool wasAt) {
    if (!widget.isAt || wasAt) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppTimelineView.reveal(context);
    });
  }

  @override
  Widget build(BuildContext context) => AppFocusRing(
    isVisible: widget.isAt,
    radius: AppRadii.m,
    child: widget.child,
  );
}

/// A circle or a square, with a filled one in it if it [isOn], so that it is not
/// the colour that says what was chosen. A check mark would say who has won.
class _ChosenMark extends StatelessWidget {
  const _ChosenMark({
    required this.isOn,
    required this.isWaiting,
    required this.isSquare,
    required this.color,
    required this.ground,
  });

  static const size = 18.0;

  final bool isOn;
  final bool isWaiting;
  final bool isSquare;
  final Color color;

  /// While a mouse is at it.
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    BoxDecoration shape(double radius, {Color? fill, Border? edge}) =>
        BoxDecoration(
          color: fill,
          border: edge,
          borderRadius: isSquare
              ? BorderRadius.circular(radius)
              : theme.radius(AppRadii.full),
        );
    return AnimatedOpacity(
      opacity: isOn && isWaiting ? 0.62 : 1,
      duration: theme.duration(AppDurations.base),
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: shape(
          AppRadii.xs - 1,
          fill: ground,
          edge: Border.all(color: color, width: 1.5),
        ),
        child: AnimatedScale(
          scale: isOn ? 1 : 0,
          duration: theme.duration(AppDurations.fast),
          curve: Curves.easeOutCubic,
          child: Container(
            width: 9,
            height: 9,
            decoration: shape(AppRadii.xs / 2, fill: color),
          ),
        ),
      ),
    );
  }
}

/// A line that ends with the way to more.
class _LeadingLine extends StatelessWidget {
  const _LeadingLine({
    required this.text,
    this.warns = false,
    required this.label,
    required this.color,
    Color? labelColor,
    required this.line,
  }) : labelColor = labelColor ?? color;

  final String? text;
  final bool warns;
  final String label;
  final Color color, labelColor;

  /// Below the [label].
  final Color line;

  @override
  Widget build(BuildContext context) {
    final style = AppTheme.of(context).text(AppTextSizes.small, color: color);
    return Row(
      children: [
        if (warns) ...[
          AppIcon(AppIcons.warning, size: AppTextSizes.body, color: color),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                if (text != null) TextSpan(text: '$text · '),
                TextSpan(
                  // In one piece on the next line rather than on two.
                  text: label.replaceAll(' ', '\u00A0'),
                  style: TextStyle(
                    color: labelColor,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                    decorationColor: line,
                  ),
                ),
              ],
            ),
            style: style,
          ),
        ),
      ],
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
