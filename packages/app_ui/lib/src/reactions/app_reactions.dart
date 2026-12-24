// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_overlap.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';

/// The spring for what may overshoot a little, from [from] to 1.
Simulation popSpring({double from = 0}) {
  const spring = AppSprings.pop;
  final pace = 2 * math.pi / spring.response;
  return SpringSimulation(
    SpringDescription(
      mass: 1,
      stiffness: pace * pace,
      damping: 2 * spring.damping * pace,
    ),
    from,
    1,
    0,
    snapToEnd: true,
    tolerance: const Tolerance(distance: 0.002, velocity: 0.02),
  );
}

/// One symbol below a message and how many people chose it.
@immutable
final class AppReaction {
  const AppReaction({
    required this.symbol,
    required this.count,
    required this.isMine,
    required this.label,
    this.people = '',
    this.isPending = false,
    required this.onPressed,
  });

  final String symbol;
  final int count;
  final bool isMine;

  /// Read aloud: the symbol and who chose it.
  final String label;

  /// Who chose it, while the pointer rests on it.
  final String people;

  /// Not at the server yet.
  final bool isPending;

  /// Adds or takes back the own one. Null if that is not possible.
  final VoidCallback? onPressed;
}

/// The reactions to a message, on the lower edge of its bubble.
class AppReactions extends StatelessWidget {
  const AppReactions({
    super.key,
    required this.reactions,
    this.arriving,
    this.more = 0,
    this.moreLabel,
    required this.onDetails,
  }) : assert(more == 0 || moreLabel != null);

  final List<AppReaction> reactions;

  /// A symbol that is on its way here and not shown until then.
  final String? arriving;

  /// Further symbols that are not shown, and their name.
  final int more;
  final String? moreLabel;

  /// Shows who reacted: a long press, or the other mouse button.
  final VoidCallback onDetails;

  /// The place of [symbol] below [context] on the screen, or null.
  static Rect? placeBelow(BuildContext context, String symbol) {
    Rect? place;
    void visit(Element element) {
      if (place != null) return;
      if (element.widget case _Chip(:final reaction)
          when reaction.symbol == symbol) {
        final box = element.findRenderObject()! as RenderBox;
        place = box.localToGlobal(Offset.zero) & box.size;
        return;
      }
      element.visitChildElements(visit);
    }

    context.visitChildElements(visit);
    return place;
  }

  /// What is drawn is lower than what a finger needs.
  static double get _slack =>
      isTouchPlatform ? (AppControlSizes.touch - _Chip.height) / 2 : 0;

  @override
  Widget build(BuildContext context) => AppOverlap(
    above: 6 + _slack,
    below: _slack,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Wrap(
        spacing: isTouchPlatform ? 0 : 4,
        runSpacing: isTouchPlatform ? 0 : 4,
        children: [
          for (final reaction in reactions)
            _Chip(
              key: ValueKey(reaction.symbol),
              reaction: reaction,
              isArriving: reaction.symbol == arriving,
              onDetails: onDetails,
            ),
          if (more > 0)
            _Chip(
              key: const ValueKey('more'),
              reaction: AppReaction(
                symbol: '+$more',
                count: 1,
                isMine: false,
                label: moreLabel!,
                onPressed: onDetails,
              ),
              isArriving: false,
              onDetails: onDetails,
            ),
        ],
      ),
    ),
  );
}

class _Chip extends StatefulWidget {
  const _Chip({
    super.key,
    required this.reaction,
    required this.isArriving,
    required this.onDetails,
  });

  static const height = 26.0;

  final AppReaction reaction;
  final bool isArriving;
  final VoidCallback onDetails;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> with SingleTickerProviderStateMixin {
  late final _size = AnimationController.unbounded(vsync: this, value: 1);

  @override
  void didUpdateWidget(_Chip old) {
    super.didUpdateWidget(old);
    final hasLanded = old.isArriving && !widget.isArriving;
    if (!hasLanded && widget.reaction.count <= old.reaction.count) return;
    if (AppTheme.of(context).reduceMotion) return;
    unawaited(_size.animateWith(popSpring(from: 0.7)));
  }

  @override
  void dispose() {
    _size.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final AppReaction(:symbol, :count, :isMine, :isPending, :people) =
        widget.reaction;
    final chip = GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTap: widget.onDetails,
      child: GestureDetector(
        excludeFromSemantics: true,
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
        },
        onLongPress: () {
          AppHaptics.of(context).mark();
          widget.onDetails();
        },
        child: AppPressable(
          onPressed: widget.reaction.onPressed ?? widget.onDetails,
          label: widget.reaction.label,
          selected: isMine,
          minSize: isTouchPlatform ? AppControlSizes.touch : 0,
          builder: (context, state) => Opacity(
            opacity: widget.isArriving
                ? 0
                : isPending
                ? 0.62
                : 1,
            child: Container(
              constraints: const BoxConstraints(minHeight: _Chip.height),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: isMine
                    ? Color.alphaBlend(colors.fill, colors.window)
                    : state.hovered
                    ? Color.alphaBlend(colors.hover, colors.card)
                    : colors.card,
                borderRadius: theme.radius(AppRadii.full),
                border: isMine
                    ? Border.all(color: colors.accent, width: 1.5)
                    : null,
                // Keeps it apart from the bubble below.
                boxShadow: [BoxShadow(color: colors.window, spreadRadius: 2)],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    // Other apps can send anything.
                    constraints: const BoxConstraints(maxWidth: 90),
                    child: ScaleTransition(
                      scale: _size,
                      child: Text(
                        symbol,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.text(AppTextSizes.small),
                      ),
                    ),
                  ),
                  if (count > 1) ...[
                    const SizedBox(width: 5),
                    Text(
                      '$count',
                      style: theme.text(
                        AppTextSizes.caption,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return people.isEmpty || isTouchPlatform
        ? chip
        : AppTooltip(text: people, child: chip);
  }
}

/// Lets [symbol] fly from where it was chosen to its place below a message.
/// Completes on arrival, with reduced motion at once.
Future<void> flyEmoji(
  BuildContext context, {
  required String symbol,
  required Rect from,
  required Rect to,
}) async {
  final overlay = Overlay.of(context);
  final theme = AppTheme.of(context);
  if (theme.reduceMotion) return;
  final flight = AnimationController(
    vsync: overlay,
    duration: AppDurations.slow,
  );
  final way = CurvedAnimation(parent: flight, curve: Curves.easeInOutCubic);
  final box = overlay.context.findRenderObject()! as RenderBox;
  final start = box.globalToLocal(from.center);
  final end = box.globalToLocal(to.center);
  // Upwards first, as something that is thrown.
  final high = Offset((start.dx + end.dx) / 2, math.min(start.dy, end.dy) - 44);
  final entry = OverlayEntry(
    builder: (_) => AnimatedBuilder(
      animation: way,
      builder: (_, child) {
        final t = way.value;
        final at = Offset.lerp(
          Offset.lerp(start, high, t),
          Offset.lerp(high, end, t),
          t,
        )!;
        return Positioned(
          left: at.dx - 24,
          top: at.dy - 24,
          child: IgnorePointer(
            child: Transform.scale(scale: 1.9 - 0.9 * t * t, child: child),
          ),
        );
      },
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: Text(
              symbol,
              maxLines: 1,
              style: theme.text(AppTextSizes.small),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    await flight.forward();
  } on TickerCanceled {
    // The screen has gone.
  } finally {
    entry
      ..remove()
      ..dispose();
    way.dispose();
    flight.dispose();
  }
}
