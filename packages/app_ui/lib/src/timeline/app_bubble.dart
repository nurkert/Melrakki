// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import '../touch/app_swipe_to_reply.dart';

/// A part of a text that can be pressed.
@immutable
final class AppBubbleLink {
  const AppBubbleLink(this.start, this.end, this.onPressed);

  /// The first character, and the one after the last.
  final int start, end;
  final VoidCallback onPressed;
}

/// Pictures, a file or a place in a bubble, above the text.
@immutable
final class AppBubbleMedia {
  const AppBubbleMedia({
    required this.width,
    required this.builder,
    this.isFlush = false,
    this.speaks = false,
    this.fades = false,
    this.isBare = false,
  });

  /// How wide it is where at most [widest] is free. The bubble is as wide.
  final double Function(double widest) width;

  /// May be built twice at the same time: in the conversation and above it in
  /// the menu of the message. So it holds no global keys.
  final Widget Function(BuildContext context, double width) builder;

  /// Whether it goes up to the edge, as pictures do.
  final bool isFlush;

  /// Whether a screen reader finds parts in it, such as those of an album.
  /// Otherwise the label of the message says everything.
  final bool speaks;

  /// Whether the bubble is paler until the server has the message, as with a
  /// text. Pictures and files show by themselves how far they are.
  final bool fades;

  /// Whether it stands without a bubble, as a sticker does. It is as large as
  /// it wants to be then, and has no text.
  final bool isBare;
}

/// Says above a message that it stands in another lane than the main one.
@immutable
final class AppBubbleLane {
  const AppBubbleLane({
    required this.text,
    required this.color,
    required this.onPressed,
  });

  final String text;

  /// Never the only sign: a symbol and [text] say the same.
  final Color color;

  /// Leads to where the lane began. A screen reader has it among the
  /// [AppBubble.spokenActions].
  final VoidCallback onPressed;
}

/// One message.
class AppBubble extends StatefulWidget {
  const AppBubble({
    super.key,
    required this.text,
    required this.isMine,
    this.sender,
    this.lane,
    this.isLast = true,
    this.isQuiet = false,
    this.isPending = false,
    this.quote,
    this.media,
    this.card,
    this.mark,
    this.onMark,
    this.reactions,
    this.footer,
    this.links = const [],
    this.found = const [],
    this.isFocused = false,
    this.isCurrentHit = false,
    this.tools = const [],
    this.onMenu,
    this.menuHint,
    this.onDoublePress,
    this.onReply,
    this.spokenActions = const {},
    required this.semanticLabel,
  });

  /// Can be empty beside [media].
  final String text;
  final bool isMine;

  /// Above the first message of somebody in a group.
  final String? sender;

  /// Beside [sender], above the first message of a block. Part of
  /// [semanticLabel].
  final AppBubbleLane? lane;

  /// Whether the next message belongs to another block. The last one points to
  /// its writer.
  final bool isLast;

  /// Not words of the person but about the message, such as "deleted".
  final bool isQuiet;

  /// Not at the server yet.
  final bool isPending;

  /// The message that this one answers, see [AppQuote].
  final AppQuote? quote;
  final AppBubbleMedia? media;

  /// Below a text without [media], see `AppLinkCard`. It may be built twice, as
  /// [media].
  final Widget? card;

  /// Said about the text at its end, such as "edited", and what a press on it
  /// opens.
  final String? mark;
  final VoidCallback? onMark;

  /// Lies on the lower edge.
  final Widget? reactions;
  final Widget? footer;

  /// Who, when, what and in which state, read as one sentence.
  final String semanticLabel;

  /// In the order of the text, without overlaps.
  final List<AppBubbleLink> links;

  /// What a search found in the text, in its order, without overlaps.
  final List<TextRange> found;

  /// Whether the keyboard is at this message.
  final bool isFocused;

  /// The one of the found messages that somebody is at. It has the same ring:
  /// the keyboard is in the field of the search meanwhile.
  final bool isCurrentHit;

  /// Beside the message while a mouse is at it. The menu has the same.
  final List<Widget> tools;

  /// What can be done with the message, with the place of the bubble on the
  /// screen: by the other mouse button, a long press or a screen reader.
  final ValueChanged<Rect>? onMenu;

  /// What a screen reader says about [onMenu].
  final String? menuHint;

  /// Two quick presses of a mouse.
  final VoidCallback? onDoublePress;

  /// A finger pulls the message towards the middle.
  final VoidCallback? onReply;

  /// Named actions of a screen reader, for what else is a gesture or a small
  /// place in the bubble.
  final Map<String, VoidCallback> spokenActions;

  /// Fingers also reach it this far above and below what is drawn, because one
  /// line alone is a little too low for them. Part of its size.
  static double get reach => isTouchPlatform ? 2 : 0;

  static _AppBubbleState? _find(BuildContext context) {
    _AppBubbleState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element case StatefulElement(:final _AppBubbleState state)) {
        found = state;
      } else {
        element.visitChildElements(visit);
      }
    }

    context.visitChildElements(visit);
    return found;
  }

  /// The bubble below [context], or null.
  static AppBubble? below(BuildContext context) => _find(context)?.widget;

  /// Where it is on the screen.
  static Rect? placeBelow(BuildContext context) => _find(context)?.place;

  @override
  State<AppBubble> createState() => _AppBubbleState();
}

class _LaneLine extends StatelessWidget {
  const _LaneLine(this.lane);

  final AppBubbleLane lane;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    // The keyboard gets there through the menu of the message.
    return ExcludeFocus(
      child: AppPressable(
        onPressed: lane.onPressed,
        shrinks: false,
        builder: (context, state) => Container(
          constraints: BoxConstraints(
            minHeight: isTouchPlatform ? AppControlSizes.touch : 0,
            minWidth: isTouchPlatform ? AppControlSizes.touch : 0,
          ),
          padding: const EdgeInsets.only(bottom: 4),
          child: Align(
            alignment: AlignmentDirectional.bottomStart,
            widthFactor: 1,
            heightFactor: 1,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  AppIcons.thread,
                  size: AppTextSizes.title,
                  color: lane.color,
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    lane.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme
                        .text(
                          AppTextSizes.small,
                          weight: FontWeight.w600,
                          color: lane.color,
                        )
                        .copyWith(
                          decoration: state.hovered
                              ? TextDecoration.underline
                              : null,
                          decorationColor: lane.color,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AppBubbleState extends State<AppBubble> {
  final _look = GlobalKey();
  bool _hasMouse = false;

  /// When and where the mouse was pressed last.
  (Duration, Offset)? _press;

  Rect get place {
    final box = _look.currentContext!.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Not recognised as a gesture, because that would hold back every single
  /// press on a link.
  void _onDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryButton) {
      return;
    }
    final last = _press;
    final isSecond =
        last != null &&
        event.timeStamp - last.$1 < kDoubleTapTimeout &&
        (event.position - last.$2).distance < kDoubleTapTouchSlop;
    _press = isSecond ? null : (event.timeStamp, event.position);
    if (isSecond) widget.onDoublePress?.call();
  }

  void _setMouse(bool value) {
    if (_hasMouse != value) setState(() => _hasMouse = value);
  }

  @override
  Widget build(BuildContext context) {
    final AppBubble(
      :isMine,
      :isPending,
      :sender,
      :reactions,
      :footer,
      :onMenu,
      :onDoublePress,
      :onReply,
    ) = widget;
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    Widget bubble = Padding(
      padding: EdgeInsets.symmetric(vertical: AppBubble.reach),
      child: AppFocusRing(
        isVisible: widget.isFocused || widget.isCurrentHit,
        radius: AppRadii.xl,
        child: AnimatedOpacity(
          key: _look,
          opacity: isPending && (widget.media?.fades ?? true) ? 0.62 : 1,
          duration: theme.duration(AppDurations.base),
          child: AppBubbleLook(widget),
        ),
      ),
    );
    bubble = GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: onMenu == null ? null : (_) => onMenu(place),
      child: GestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        // A mouse has its other button.
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
        },
        onLongPressStart: onMenu == null
            ? null
            : (_) {
                AppHaptics.of(context).mark();
                onMenu(place);
              },
        child: bubble,
      ),
    );
    if (onDoublePress != null) {
      bubble = Listener(onPointerDown: _onDown, child: bubble);
    }
    final tools = _hasMouse && widget.tools.isNotEmpty
        ? ExcludeSemantics(
            child: ExcludeFocus(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: widget.tools,
                ),
              ),
            ),
          )
        : null;
    final spoken = Semantics(
      container: true,
      label: widget.semanticLabel,
      excludeSemantics: !(widget.media?.speaks ?? false),
      explicitChildNodes: widget.media?.speaks ?? false,
      focusable: true,
      focused: widget.isFocused,
      selected: widget.isCurrentHit ? true : null,
      onTap: onMenu == null ? null : () => onMenu(place),
      onTapHint: widget.menuHint,
      customSemanticsActions: {
        for (final MapEntry(:key, :value) in widget.spokenActions.entries)
          CustomSemanticsAction(label: key): value,
      },
      child: bubble,
    );
    Widget content = Column(
      crossAxisAlignment: isMine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sender != null || widget.lane != null)
          // Part of the label of the message.
          ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: LayoutBuilder(
                builder: (context, box) => Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (sender != null)
                      // A short name leaves the rest to the lane.
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: widget.lane == null
                              ? box.maxWidth
                              : box.maxWidth * 0.55,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            sender,
                            // The second for an ID that tells two people apart.
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(
                              AppTextSizes.small,
                              weight: FontWeight.w600,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    if (sender != null && widget.lane != null)
                      const SizedBox(width: 10),
                    if (widget.lane case final lane?)
                      Flexible(child: _LaneLine(lane)),
                  ],
                ),
              ),
            ),
          ),
        LayoutBuilder(
          builder: (context, box) {
            // Room for the tools, so that the text never moves for them.
            final room = widget.tools.isEmpty
                ? box.maxWidth
                : box.maxWidth - 2 * AppControlSizes.compact - 12;
            final widest = math.max(
              0,
              math.min(math.min(box.maxWidth * 0.78, room), 460),
            );
            final line = [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: widest.toDouble()),
                child: spoken,
              ),
              ?tools,
            ];
            return Row(
              mainAxisSize: MainAxisSize.min,
              textDirection: isMine == _isLtr(context)
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              children: line,
            );
          },
        ),
        ?reactions,
        ?footer,
      ],
    );
    if (onReply != null) {
      content = AppSwipeToReply(
        towardsEnd: !isMine,
        onReply: onReply,
        child: content,
      );
    }
    if (widget.tools.isEmpty) return content;
    return MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: (_) => _setMouse(true),
      onHover: (_) => _setMouse(true),
      onExit: (_) => _setMouse(false),
      child: content,
    );
  }

  static bool _isLtr(BuildContext context) =>
      Directionality.of(context) == TextDirection.ltr;
}

/// What an [AppBubble] looks like, without anything that can be done with it.
class AppBubbleLook extends StatefulWidget {
  const AppBubbleLook(this.bubble, {super.key});

  final AppBubble bubble;

  @override
  State<AppBubbleLook> createState() => _AppBubbleLookState();
}

class _AppBubbleLookState extends State<AppBubbleLook> {
  /// One for each link, in the same order, and the last for the mark.
  final _taps = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(AppBubbleLook old) {
    super.didUpdateWidget(old);
    _listen();
  }

  void _listen() {
    final presses = [
      for (final link in widget.bubble.links) link.onPressed,
      ?widget.bubble.onMark,
    ];
    while (_taps.length > presses.length) {
      _taps.removeLast().dispose();
    }
    while (_taps.length < presses.length) {
      _taps.add(TapGestureRecognizer());
    }
    for (final (i, press) in presses.indexed) {
      _taps[i].onTap = press;
    }
  }

  @override
  void dispose() {
    for (final tap in _taps) {
      tap.dispose();
    }
    super.dispose();
  }

  TextSpan _text(TextStyle small, TextStyle foundStyle) {
    final AppBubble(:text, :links, :found, :mark, :onMark) = widget.bubble;
    var end = 0;
    // What was found can begin inside a link and end behind it.
    List<InlineSpan> piece(int from, int to, [TapGestureRecognizer? tap]) => [
      for (final (start, stop, isFound) in splitAt(found, from, to))
        TextSpan(
          text: text.substring(start, stop),
          style: isFound ? foundStyle : null,
          mouseCursor: tap == null ? null : SystemMouseCursors.click,
          recognizer: tap,
        ),
    ];
    return TextSpan(
      children: [
        for (final (i, link) in links.indexed) ...[
          ...piece(end, link.start),
          TextSpan(
            style: const TextStyle(decoration: TextDecoration.underline),
            children: piece(link.start, end = link.end, _taps[i]),
          ),
        ],
        ...piece(end, text.length),
        if (mark != null)
          TextSpan(
            text: '  $mark',
            style: small,
            mouseCursor: onMark == null ? null : SystemMouseCursors.click,
            recognizer: onMark == null ? null : _taps.last,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppBubble(:isMine, :isLast, :isQuiet, :quote, :media, :card) =
        widget.bubble;
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final corner = theme.radius(AppRadii.xl).topLeft;
    final point = isLast ? theme.radius(AppRadii.xs).topLeft : corner;
    final corners = BorderRadiusDirectional.only(
      topStart: corner,
      topEnd: corner,
      bottomStart: isMine ? corner : point,
      bottomEnd: isMine ? point : corner,
    );
    final color = isQuiet
        ? colors.textMuted
        : isMine
        ? colors.onAccent
        : colors.text;
    final ground = isQuiet
        ? null
        : isMine
        ? colors.accent
        : colors.bubbleTheirs;
    final small = theme.text(
      AppTextSizes.caption,
      // On the dark bubble the muted colour would be hard to read.
      color: isMine ? color.withValues(alpha: 0.72) : colors.textMuted,
    );
    final text = Text.rich(
      _text(small, foundTextStyle(theme)),
      style: theme.text(AppTextSizes.body, color: color),
    );
    if (media != null && media.isBare) {
      return LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: isMine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (quote != null)
              ExcludeSemantics(
                child: Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: colors.bubbleTheirs,
                    borderRadius: BorderRadius.all(corner),
                  ),
                  child: quote,
                ),
              ),
            media.builder(context, media.width(box.maxWidth)),
          ],
        ),
      );
    }
    if (media != null) {
      final hasText =
          widget.bubble.text.isNotEmpty || widget.bubble.mark != null;
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: ground, borderRadius: corners),
        // A white picture ends somewhere too.
        foregroundDecoration: media.isFlush && !hasText && quote == null
            ? BoxDecoration(
                border: Border.all(color: colors.separator),
                borderRadius: corners,
              )
            : null,
        child: LayoutBuilder(
          builder: (context, box) {
            final side = media.isFlush ? 0.0 : 10.0;
            final width = media.width(box.maxWidth - 2 * side);
            return SizedBox(
              width: width + 2 * side,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (quote != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        6,
                        6,
                        6,
                        media.isFlush ? 6 : 0,
                      ),
                      child: ExcludeSemantics(child: quote),
                    ),
                  Padding(
                    padding: media.isFlush
                        ? EdgeInsets.zero
                        : EdgeInsets.fromLTRB(side, 10, side, hasText ? 0 : 10),
                    child: media.builder(context, width),
                  ),
                  if (hasText)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        14,
                        theme.space(8),
                        14,
                        theme.space(10),
                      ),
                      child: ExcludeSemantics(child: text),
                    ),
                ],
              ),
            );
          },
        ),
      );
    }
    return Container(
      padding: quote == null && card == null
          ? EdgeInsets.fromLTRB(16, theme.space(9), 16, theme.space(10))
          : EdgeInsets.fromLTRB(
              6,
              quote == null ? theme.space(9) : 6,
              6,
              card == null ? theme.space(10) : 6,
            ),
      decoration: BoxDecoration(
        color: ground,
        border: isQuiet ? Border.all(color: colors.separator) : null,
        borderRadius: corners,
      ),
      child: quote == null && card == null
          ? text
          : IntrinsicWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ?quote,
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      quote == null ? 0 : theme.space(7),
                      10,
                      card == null ? 0 : theme.space(8),
                    ),
                    child: text,
                  ),
                  ?card,
                ],
              ),
            ),
    );
  }
}

/// How a text looks where a search found something: bold on a ground of its
/// own, so that the colour is not the only sign.
TextStyle foundTextStyle(AppThemeData theme) => TextStyle(
  fontWeight: FontWeight.w700,
  color: theme.colors.markText,
  backgroundColor: theme.colors.mark,
);

/// Cuts the part of a text between [from] and [to] where one of the [ranges]
/// begins or ends, and says which pieces lie in one.
List<(int start, int end, bool isInside)> splitAt(
  List<TextRange> ranges,
  int from,
  int to,
) {
  final pieces = <(int, int, bool)>[];
  var at = from;
  for (final range in ranges) {
    final start = range.start.clamp(at, to);
    final end = range.end.clamp(at, to);
    if (end <= start) continue;
    if (start > at) pieces.add((at, start, false));
    pieces.add((start, end, true));
    at = end;
  }
  if (at < to) pieces.add((at, to, false));
  return pieces;
}

/// The message that another one answers, small above its text.
class AppQuote extends StatelessWidget {
  const AppQuote({
    super.key,
    required this.text,
    this.sender,
    this.isQuiet = false,
    this.onAccent = false,
    this.onPressed,
  });

  final String? sender;
  final String text;

  /// Said about the message instead of its words.
  final bool isQuiet;

  /// Whether it lies on an own bubble.
  final bool onAccent;

  /// Leads to the message.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = onAccent ? colors.onAccent : colors.text;
    final muted = onAccent ? color.withValues(alpha: 0.78) : colors.textMuted;
    return MouseRegion(
      cursor: onPressed == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          decoration: BoxDecoration(
            color: onAccent ? colors.quoteOnAccent : colors.quoteTheirs,
            borderRadius: theme.radius(AppRadii.l),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sender != null)
                Text(
                  sender!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.text(
                    AppTextSizes.small,
                    weight: FontWeight.w600,
                    color: color,
                  ),
                ),
              Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme
                    .text(AppTextSizes.small, color: muted)
                    .copyWith(fontStyle: isQuiet ? FontStyle.italic : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Time and state below a block of messages.
class AppMessageNote extends StatelessWidget {
  const AppMessageNote({
    super.key,
    required this.text,
    this.icon,
    this.warns = false,
    this.atEnd = false,
    this.actions = const [],
  });

  final String text;
  final AppIconData? icon;
  final bool warns;

  /// Below an own message, so that a second line stays at its side.
  final bool atEnd;

  /// They stay together when they do not fit beside the text.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = warns ? theme.colors.warning : theme.colors.textMuted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
      child: Wrap(
        alignment: atEnd ? WrapAlignment.end : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          // Part of the label of the message.
          ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  AppIcon(icon!, size: AppTextSizes.body, color: color),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    text,
                    style: theme.text(
                      AppTextSizes.caption,
                      weight: warns ? FontWeight.w600 : null,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (actions.isNotEmpty)
            Wrap(
              alignment: atEnd ? WrapAlignment.end : WrapAlignment.start,
              spacing: 4,
              children: actions,
            ),
        ],
      ),
    );
  }
}

/// The day of the messages below it.
class AppDayLabel extends StatelessWidget {
  const AppDayLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: EdgeInsets.only(top: theme.space(26), bottom: 4),
      child: Center(
        child: Semantics(
          header: true,
          child: Text(
            text,
            style: theme.text(
              AppTextSizes.caption,
              weight: FontWeight.w600,
              color: theme.colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the messages begin that nobody has seen yet.
class AppNewLabel extends StatelessWidget {
  const AppNewLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final line = Expanded(child: Container(height: 1, color: colors.separator));
    return Padding(
      padding: EdgeInsets.only(top: theme.space(20), bottom: 6),
      child: Semantics(
        header: true,
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              line,
              ConstrainedBox(
                // Something of the line always shows.
                constraints: BoxConstraints(
                  maxWidth: math.max(0, box.maxWidth - 48),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colors.unreadDot,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          text,
                          style: theme.text(
                            AppTextSizes.caption,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              line,
            ],
          ),
        ),
      ),
    );
  }
}
