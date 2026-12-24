// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../layers/app_context_menu.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../timeline/app_bubble.dart';
import '../tokens.g.dart';

/// The symbols to react with, and how to choose one.
@immutable
final class AppReactionChoice {
  const AppReactionChoice({
    required this.symbols,
    this.chosen = const {},
    required this.label,
    required this.moreLabel,
    required this.onSymbol,
    required this.onMore,
  });

  final List<String> symbols;

  /// The own ones. Choosing one again takes it back.
  final Set<String> chosen;

  /// Read aloud for the whole row.
  final String label;
  final String moreLabel;

  /// Gets the place of the symbol on the screen, from where it can fly.
  final void Function(String symbol, Rect from) onSymbol;

  /// Asks for all emoji, at this place.
  final ValueChanged<Rect> onMore;
}

/// Everything that can be done with one message. Its [bubble] rises from
/// [place] while the rest steps back; [reactions] stand above it and [entries]
/// below. Without a bubble only the reactions appear, beside the message.
///
/// Esc and a press beside it close it. The arrows and Tab move in it.
Future<void> showAppMessageMenu(
  BuildContext context, {
  required Rect place,
  AppBubble? bubble,
  required bool atEnd,
  AppReactionChoice? reactions,
  List<AppContextMenuEntry> entries = const [],
  required String closeLabel,
}) {
  final theme = AppTheme.of(context);
  final box = Navigator.of(context).context.findRenderObject()! as RenderBox;
  final from = box.globalToLocal(place.topLeft) & place.size;
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: true,
    barrierLabel: closeLabel,
    barrierColor: const Color(0x00000000),
    transitionDuration: theme.reduceMotion
        ? AppDurations.fast
        : AppDurations.base,
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (context, animation, _) => Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: _MessageMenu(
        animation: animation,
        from: from,
        bubble: bubble,
        isRight: atEnd == (Directionality.of(context) == TextDirection.ltr),
        reactions: reactions,
        entries: entries,
      ),
    ),
  );
}

class _MessageMenu extends StatefulWidget {
  const _MessageMenu({
    required this.animation,
    required this.from,
    required this.bubble,
    required this.isRight,
    required this.reactions,
    required this.entries,
  });

  final Animation<double> animation;
  final Rect from;
  final AppBubble? bubble;
  final bool isRight;
  final AppReactionChoice? reactions;
  final List<AppContextMenuEntry> entries;

  @override
  State<_MessageMenu> createState() => _MessageMenuState();
}

class _MessageMenuState extends State<_MessageMenu> {
  late final _value = CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  void _run(VoidCallback action) {
    Navigator.pop(context);
    action();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    final _MessageMenu(:bubble, :reactions, :entries, :isRight) = widget;
    final ground = theme.colors.dialogBackdrop;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (bubble != null)
          IgnorePointer(
            child: AnimatedBuilder(
              animation: _value,
              builder: (context, _) {
                final veil = ColoredBox(
                  color: ground.withValues(alpha: ground.a * _value.value),
                );
                return theme.reduceTransparency
                    ? veil
                    : BackdropFilter(
                        filter: ImageFilter.blur(
                          sigmaX: 9 * _value.value,
                          sigmaY: 9 * _value.value,
                        ),
                        child: veil,
                      );
              },
            ),
          ),
        CustomMultiChildLayout(
          delegate: _Places(
            // With reduced motion it is there at once and only fades.
            rise: theme.reduceMotion ? kAlwaysCompleteAnimation : _value,
            from: widget.from,
            isRight: isRight,
            safe:
                media.padding +
                EdgeInsets.only(bottom: media.viewInsets.bottom) +
                const EdgeInsets.all(12),
          ),
          children: [
            if (bubble != null)
              LayoutId(
                id: _Part.bubble,
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        fit: OverflowBoxFit.deferToChild,
                        maxHeight: double.infinity,
                        child: theme.reduceMotion
                            ? FadeTransition(
                                opacity: _value,
                                child: AppBubbleLook(bubble),
                              )
                            : AppBubbleLook(bubble),
                      ),
                    ),
                  ),
                ),
              ),
            if (reactions != null)
              LayoutId(
                id: _Part.reactions,
                child: _Row(
                  choice: reactions,
                  animation: widget.animation,
                  isRight: isRight,
                  run: _run,
                ),
              ),
            if (entries.isNotEmpty)
              LayoutId(
                id: _Part.entries,
                child: FadeTransition(
                  opacity: _value,
                  child: AppMenuEntries(
                    entries: entries,
                    takesFocus: reactions == null,
                    run: _run,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

enum _Part { reactions, bubble, entries }

class _Places extends MultiChildLayoutDelegate {
  _Places({
    required this.rise,
    required this.from,
    required this.isRight,
    required this.safe,
  }) : super(relayout: rise);

  final Animation<double> rise;
  final Rect from;
  final bool isRight;
  final EdgeInsets safe;

  static const _gap = 10.0;

  /// So much of the message always shows.
  static const _least = 44.0;

  @override
  void performLayout(Size size) {
    final room = safe.deflateRect(Offset.zero & size);
    final widest = BoxConstraints(maxWidth: math.max(0, room.width));
    final reactions = hasChild(_Part.reactions)
        ? layoutChild(_Part.reactions, widest)
        : Size.zero;
    final above = reactions.height == 0 ? 0.0 : reactions.height + _gap;
    double left(double width) => (isRight ? from.right - width : from.left)
        .clamp(room.left, math.max(room.left, room.right - width));

    if (!hasChild(_Part.bubble)) {
      if (!hasChild(_Part.reactions)) return;
      final fits = from.top - above > room.top;
      positionChild(
        _Part.reactions,
        Offset(
          left(reactions.width),
          (fits ? from.top - above : from.bottom + _gap).clamp(
            room.top,
            math.max(room.top, room.bottom - reactions.height),
          ),
        ),
      );
      return;
    }

    final forMessage = math.min(from.height, _least);
    final entries = hasChild(_Part.entries)
        ? layoutChild(
            _Part.entries,
            widest.copyWith(
              maxHeight: math.max(0, room.height - above - _gap - forMessage),
            ),
          )
        : Size.zero;
    final below = entries.height == 0 ? 0.0 : entries.height + _gap;
    final bubble = layoutChild(
      _Part.bubble,
      BoxConstraints(
        // A little more, or rounding could break a line.
        maxWidth: from.width + 1,
        maxHeight: math.min(from.height, room.height - above - below),
      ),
    );
    final top = from.top.clamp(
      room.top + above,
      math.max(room.top + above, room.bottom - below - bubble.height),
    );
    final now = lerpDouble(from.top, top, rise.value)!;
    positionChild(
      _Part.bubble,
      Offset(isRight ? from.right - bubble.width : from.left, now),
    );
    if (hasChild(_Part.reactions)) {
      positionChild(
        _Part.reactions,
        Offset(left(reactions.width), now - above),
      );
    }
    if (hasChild(_Part.entries)) {
      positionChild(
        _Part.entries,
        Offset(left(entries.width), now + bubble.height + _gap),
      );
    }
  }

  @override
  bool shouldRelayout(_Places old) =>
      from != old.from || isRight != old.isRight || safe != old.safe;
}

/// The few symbols that most people need, and a way to all others.
class _Row extends StatelessWidget {
  const _Row({
    required this.choice,
    required this.animation,
    required this.isRight,
    required this.run,
  });

  final AppReactionChoice choice;
  final Animation<double> animation;
  final bool isRight;
  final void Function(VoidCallback) run;

  static Rect _placeOf(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;

    /// One after the other, from the side of the message.
    Widget arriving(int i, Widget child) {
      if (theme.reduceMotion) return child;
      final order = isRight ? choice.symbols.length - i : i;
      final value = animation.drive(
        CurveTween(
          curve: Interval(
            (order * 0.06).clamp(0, 0.5),
            1,
            curve: Curves.easeOutBack,
          ),
        ),
      );
      return ScaleTransition(
        scale: value.drive(Tween(begin: 0.4, end: 1)),
        child: child,
      );
    }

    Widget ground(PressableState state, {required bool isOn, Widget? child}) =>
        AnimatedContainer(
          duration: theme.duration(AppDurations.fast),
          width: AppControlSizes.touch,
          height: AppControlSizes.touch,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isOn || state.hovered ? colors.tint : null,
            shape: BoxShape.circle,
            border: isOn ? Border.all(color: colors.accent, width: 1.5) : null,
          ),
          child: child,
        );

    return FadeTransition(
      opacity: animation,
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: choice.label,
        child: AppGlass(
          isSolid: true,
          radius: AppRadii.xxl,
          padding: const EdgeInsets.all(5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, symbol) in choice.symbols.indexed)
                Flexible(
                  child: arriving(
                    i,
                    Builder(
                      builder: (context) => AppPressable(
                        autofocus: i == 0,
                        label: symbol,
                        selected: choice.chosen.contains(symbol),
                        onPressed: () {
                          final from = _placeOf(context);
                          run(() => choice.onSymbol(symbol, from));
                        },
                        builder: (context, state) => ground(
                          state,
                          isOn: choice.chosen.contains(symbol),
                          child: AnimatedScale(
                            scale: state.hovered && !theme.reduceMotion
                                ? 1.18
                                : 1,
                            duration: theme.duration(AppDurations.fast),
                            child: Text(
                              symbol,
                              textScaler: TextScaler.noScaling,
                              style: theme
                                  .text(AppTextSizes.large)
                                  .copyWith(letterSpacing: 0),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Flexible(
                child: arriving(
                  choice.symbols.length,
                  Builder(
                    builder: (context) => AppTooltip(
                      text: choice.moreLabel,
                      child: AppPressable(
                        label: choice.moreLabel,
                        onPressed: () {
                          final from = _placeOf(context);
                          run(() => choice.onMore(from));
                        },
                        builder: (context, state) => ground(
                          state,
                          isOn: false,
                          child: AppIcon(
                            AppIcons.plus,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
