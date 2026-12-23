// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';

/// A part of a text that can be pressed.
@immutable
final class AppBubbleLink {
  const AppBubbleLink(this.start, this.end, this.onPressed);

  /// The first character, and the one after the last.
  final int start, end;
  final VoidCallback onPressed;
}

/// One text message.
class AppBubble extends StatefulWidget {
  const AppBubble({
    super.key,
    required this.text,
    required this.isMine,
    this.sender,
    this.isLast = true,
    this.isQuiet = false,
    this.isPending = false,
    this.footer,
    this.links = const [],
    this.isFocused = false,
    this.onMenu,
    this.menuHint,
    required this.semanticLabel,
  });

  final String text;
  final bool isMine;

  /// Above the first message of somebody in a group.
  final String? sender;

  /// Whether the next message belongs to another block. The last one points to
  /// its writer.
  final bool isLast;

  /// Not words of the person but about the message, such as "deleted".
  final bool isQuiet;

  /// Not at the server yet.
  final bool isPending;
  final Widget? footer;

  /// Who, when, what and in which state, read as one sentence.
  final String semanticLabel;

  /// In the order of the text, without overlaps.
  final List<AppBubbleLink> links;

  /// Whether the keyboard is at this message.
  final bool isFocused;

  /// What can be done with the message, asked for at a place on the screen: by
  /// the other mouse button, a long press or a screen reader.
  final ValueChanged<Offset>? onMenu;

  /// What a screen reader says about [onMenu].
  final String? menuHint;

  /// Fingers also reach it this far above and below what is drawn, because one
  /// line alone is a little too low for them. Part of its size.
  static double get reach => isTouchPlatform ? 2 : 0;

  @override
  State<AppBubble> createState() => _AppBubbleState();
}

class _AppBubbleState extends State<AppBubble> {
  /// One for each link, in the same order.
  final _taps = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(AppBubble old) {
    super.didUpdateWidget(old);
    _listen();
  }

  void _listen() {
    while (_taps.length > widget.links.length) {
      _taps.removeLast().dispose();
    }
    while (_taps.length < widget.links.length) {
      _taps.add(TapGestureRecognizer());
    }
    for (final (i, link) in widget.links.indexed) {
      _taps[i].onTap = link.onPressed;
    }
  }

  @override
  void dispose() {
    for (final tap in _taps) {
      tap.dispose();
    }
    super.dispose();
  }

  TextSpan get _text {
    final AppBubble(:text, :links) = widget;
    var end = 0;
    return TextSpan(
      children: [
        for (final (i, link) in links.indexed) ...[
          TextSpan(text: text.substring(end, link.start)),
          TextSpan(
            text: text.substring(link.start, end = link.end),
            style: const TextStyle(decoration: TextDecoration.underline),
            mouseCursor: SystemMouseCursors.click,
            recognizer: _taps[i],
          ),
        ],
        TextSpan(text: text.substring(end)),
      ],
    );
  }

  /// A screen reader names no place, so the menu opens on the bubble.
  void _openMenu() {
    final box = context.findRenderObject()! as RenderBox;
    widget.onMenu!(box.localToGlobal(box.size.center(Offset.zero)));
  }

  @override
  Widget build(BuildContext context) {
    final AppBubble(
      :isMine,
      :isLast,
      :isQuiet,
      :isPending,
      :sender,
      :footer,
      :semanticLabel,
      :onMenu,
    ) = widget;
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final corner = theme.radius(AppRadii.xl).topLeft;
    final point = isLast ? theme.radius(AppRadii.xs).topLeft : corner;
    final bubble = AnimatedOpacity(
      opacity: isPending ? 0.62 : 1,
      duration: theme.duration(AppDurations.base),
      child: Container(
        padding: EdgeInsets.fromLTRB(16, theme.space(9), 16, theme.space(10)),
        decoration: BoxDecoration(
          color: isQuiet
              ? null
              : isMine
              ? colors.accent
              : colors.bubbleTheirs,
          border: isQuiet ? Border.all(color: colors.separator) : null,
          borderRadius: BorderRadiusDirectional.only(
            topStart: corner,
            topEnd: corner,
            bottomStart: isMine ? corner : point,
            bottomEnd: isMine ? point : corner,
          ),
        ),
        child: Text.rich(
          _text,
          style: theme.text(
            AppTextSizes.body,
            color: isQuiet
                ? colors.textMuted
                : isMine
                ? colors.onAccent
                : colors.text,
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: isMine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          label: semanticLabel,
          excludeSemantics: true,
          focusable: true,
          focused: widget.isFocused,
          onTap: onMenu == null ? null : _openMenu,
          onTapHint: widget.menuHint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sender != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 4),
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
              LayoutBuilder(
                builder: (context, box) => ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: (box.maxWidth * 0.78).clamp(0, 460),
                  ),
                  child: GestureDetector(
                    excludeFromSemantics: true,
                    onSecondaryTapUp: onMenu == null
                        ? null
                        : (tap) => onMenu(tap.globalPosition),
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
                          : (press) {
                              AppHaptics.of(context).mark();
                              onMenu(press.globalPosition);
                            },
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: AppBubble.reach,
                        ),
                        child: AppFocusRing(
                          isVisible: widget.isFocused,
                          radius: AppRadii.xl,
                          child: bubble,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        ?footer,
      ],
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
