// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../layers/app_glass.dart';
import '../layers/app_measured.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_input.dart' show isTouchPlatform;

/// One thing above the field that somebody should know or decide.
@immutable
final class AppComposerBar {
  const AppComposerBar({
    required this.id,
    required this.name,
    required this.build,
    this.room = 168,
  });

  /// The same as long as it is about the same thing, so that it keeps its
  /// state when it moves.
  final String id;

  /// What it is about in a few words, said while it waits behind another.
  final String name;

  /// About how high it is with text of normal size, until it is measured. With
  /// less it is asked to be tight: one line, from which everything else can
  /// still be reached.
  final double room;
  final Widget Function(BuildContext context, {required bool isTight}) build;
}

/// The field and what stands above it.
///
/// Of [bars] only the first is shown. A button at its end says how many wait
/// behind it and opens them, one above the other. What was there stays where it
/// is, because everything grows upwards from the field.
class AppComposerArea extends StatefulWidget {
  const AppComposerArea({
    super.key,
    required this.composer,
    this.tabs,
    this.panel,
    this.bars = const [],
    required this.maxHeight,
    this.isOpen = false,
    required this.onToggle,
    required this.more,
    required this.moreLabel,
    required this.less,
    this.shortcut = const [],
  });

  final Widget composer;

  /// Directly above the field: where the text goes.
  final Widget? tabs;

  /// Takes the place of the keyboard on a phone, and stands above everything
  /// here on a computer.
  final Widget? panel;

  /// In the order of their rank.
  final List<AppComposerBar> bars;

  /// For everything but [panel]. The rest belongs to the messages. One line of
  /// each part is always there, however little this is.
  final double maxHeight;

  /// Whether all [bars] are shown.
  final bool isOpen;

  /// With whether they are to be shown now.
  final ValueChanged<bool> onToggle;

  /// Such as "2 more", and the same with the names of what waits.
  final String more;
  final String moreLabel;

  /// Closes them again.
  final String less;
  final List<String> shortcut;

  /// Between two of its parts.
  static const gap = 8.0;

  @override
  State<AppComposerArea> createState() => _AppComposerAreaState();
}

class _AppComposerAreaState extends State<AppComposerArea> {
  /// What is there from the beginning does not move in.
  bool _isNew = true;

  /// The bar that has the keyboard.
  String? _focused;

  /// Another one came before the bar that has the keyboard. Both are shown
  /// until whoever is outside knows.
  bool _isHeld = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _isNew = false);
  }

  @override
  void didUpdateWidget(AppComposerArea old) {
    super.didUpdateWidget(old);
    final bars = widget.bars;
    _heights.removeWhere((key, _) => bars.every((bar) => bar.id != key.$1));
    if (widget.isOpen || bars.length < 2) {
      _isHeld = false;
    } else if (!old.isOpen &&
        _focused != null &&
        _focused == old.bars.firstOrNull?.id &&
        _focused != bars.first.id &&
        bars.any((bar) => bar.id == _focused)) {
      _isHeld = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isHeld) widget.onToggle(true);
      });
    }
  }

  void _onFocus(String id, bool hasFocus) {
    if (hasFocus) {
      _focused = id;
    } else if (_focused == id) {
      _focused = null;
    }
  }

  /// How high a bar was, by its ID, whether the button stood beside it, and
  /// whether it was tight.
  final _heights = <(String, bool, bool), double>{};
  (double, double)? _measuredFor;

  void _onHeight((String, bool, bool) bar, double height) {
    if (height <= 0 || _heights[bar] == height) return;
    setState(() => _heights[bar] = height);
  }

  Widget _bars(BuildContext context, BoxConstraints box) {
    final available = box.maxHeight;
    final bars = widget.bars;
    final isOpen = (widget.isOpen || _isHeld) && bars.length > 1;
    final shown = isOpen ? bars : bars.take(1).toList();
    final scale = _scale(context);
    if (_measuredFor != (box.maxWidth, scale)) {
      _measuredFor = (box.maxWidth, scale);
      _heights.clear();
    }
    (String, bool, bool) key(int i, {required bool isTight}) =>
        (shown[i].id, i == 0 && bars.length > 1, isTight);
    // The first guess is the only one that is not measured.
    double full(int i) =>
        (_heights[key(i, isTight: false)] ?? shown[i].room * scale) +
        AppComposerArea.gap;
    var needed = 0.0;
    for (var i = 0; i < shown.length; i++) {
      needed += full(i);
    }
    // Opening the others leaves the first one as it is, unless none of them
    // could be seen beside it.
    final least = shown.length > 1
        ? AppControlSizes.touch + AppComposerArea.gap
        : 0;
    bool isTight(int i) => (i == 0 ? full(0) + least : needed) > available;
    var height = 0.0;
    for (var i = 0; i < shown.length; i++) {
      height += isTight(i)
          ? (_heights[key(i, isTight: true)] ?? AppControlSizes.touch) +
                AppComposerArea.gap
          : full(i);
    }
    final child = SingleChildScrollView(
      primary: false,
      clipBehavior: Clip.none,
      // The others begin beside the first one, which is at the field.
      reverse: isOpen,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, bar) in shown.indexed.toList().reversed)
            _Rising(
              key: ValueKey(bar.id),
              isStill: _isNew,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppComposerArea.gap),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        includeSemantics: false,
                        onFocusChange: (hasFocus) => _onFocus(bar.id, hasFocus),
                        child: AppMeasured(
                          onHeight: (height) =>
                              _onHeight(key(i, isTight: isTight(i)), height),
                          child: bar.build(context, isTight: isTight(i)),
                        ),
                      ),
                    ),
                    if (i == 0 && bars.length > 1) ...[
                      const SizedBox(width: AppComposerArea.gap),
                      _More(area: widget, isOpen: isOpen),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    // What scrolls ends above and below, but its shadows end on no side.
    return ClipRect(
      clipper: const _Scrolled(),
      clipBehavior: height > available ? Clip.hardEdge : Clip.none,
      child: child,
    );
  }

  static double _scale(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(AppTextSizes.body) /
      AppTextSizes.body;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final AppComposerArea(:tabs, :panel, :bars) = widget;
    // One line of text with the room around it.
    final leastField = math.max(
      AppControlSizes.touch + 10,
      AppTextSizes.body * 1.4 * _scale(context) + 32,
    );
    final leastBar = bars.isEmpty
        ? 0.0
        : AppControlSizes.touch + AppComposerArea.gap;
    final height = math.max(widget.maxHeight, leastField + leastBar);
    // Every part keeps its place in the list, or the field would begin anew
    // whenever something else comes.
    const nothing = SizedBox(width: double.infinity);
    // A press on a bar does not take the keyboard away from the field.
    return TextFieldTapRegion(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          isTouchPlatform || panel == null ? nothing : panel,
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: height),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  // Esc closes the list at once, also from a button whose name is
                  // shown.
                  child: AppOwnEscape(
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final content = bars.isEmpty
                            ? nothing
                            : _bars(context, box);
                        return theme.reduceMotion
                            ? content
                            : AnimatedSize(
                                duration: AppDurations.base,
                                curve: Curves.easeOutCubic,
                                alignment: Alignment.bottomCenter,
                                clipBehavior: Clip.none,
                                child: content,
                              );
                      },
                    ),
                  ),
                ),
                tabs ?? nothing,
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height - leastBar),
                  child: widget.composer,
                ),
              ],
            ),
          ),
          isTouchPlatform && panel != null ? panel : nothing,
        ],
      ),
    );
  }
}

class _Scrolled extends CustomClipper<Rect> {
  const _Scrolled();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-40, 0, size.width + 40, size.height);

  @override
  bool shouldReclip(_Scrolled old) => false;
}

/// Says how many wait and shows them. Its width stays, so that nothing beside
/// it moves when it is pressed.
class _More extends StatelessWidget {
  const _More({required this.area, required this.isOpen});

  final AppComposerArea area;
  final bool isOpen;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    Widget text(String text, {required bool isVisible}) => Opacity(
      opacity: isVisible ? 1 : 0,
      child: Text(
        text,
        maxLines: 1,
        style: theme.text(AppTextSizes.small, weight: FontWeight.w600),
      ),
    );
    final label = isOpen ? area.less : area.moreLabel;
    return AppGlass(
      isSolid: true,
      child: AppTooltip(
        text: label,
        shortcut: area.shortcut,
        child: MergeSemantics(
          child: Semantics(
            expanded: isOpen,
            child: AppPressable(
              label: label,
              onPressed: () => area.onToggle(!isOpen),
              builder: (context, state) => Container(
                height: AppControlSizes.touch,
                constraints: const BoxConstraints(
                  minWidth: AppControlSizes.touch,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: state.hovered ? theme.colors.hover : null,
                  borderRadius: theme.radius(AppRadii.full),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    text(area.more, isVisible: !isOpen),
                    text(area.less, isVisible: isOpen),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Comes up from the field.
class _Rising extends StatefulWidget {
  const _Rising({super.key, required this.isStill, required this.child});

  final bool isStill;
  final Widget child;

  @override
  State<_Rising> createState() => _RisingState();
}

class _RisingState extends State<_Rising> with SingleTickerProviderStateMixin {
  late final _rise = AnimationController(
    vsync: this,
    duration: AppDurations.base,
    value: widget.isStill ? 1 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rise.isCompleted) return;
    AppTheme.of(context).reduceMotion
        ? _rise.value = 1
        : unawaited(_rise.forward());
  }

  @override
  void dispose() {
    _rise.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _rise,
    builder: (context, child) {
      final value = Curves.easeOutCubic.transform(_rise.value);
      return Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - value)),
          child: child,
        ),
      );
    },
    child: widget.child,
  );
}
