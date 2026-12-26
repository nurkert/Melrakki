// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../lanes/app_lane_tabs.dart';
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
    this.warns = false,
  });

  /// The same as long as it is about the same thing, so that it keeps its
  /// state when it moves.
  final String id;

  /// What it is about in a few words, said while it waits behind another.
  final String name;

  /// About how high it is with text of normal size. It is measured before
  /// anything is decided by its height; until then this says whether it can be
  /// shown.
  final double room;

  /// Nobody may overlook it. While it waits behind another, the button says so.
  final bool warns;

  /// With too little room it is asked to be tight: one line, from which
  /// everything else can still be reached.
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
    this.reveal,
    required this.onToggle,
    required this.more,
    required this.moreLabel,
    required this.less,
    this.shortcut = const [],
  });

  final Widget composer;

  /// Directly above the field: where the text goes.
  final AppLaneTabs? tabs;

  /// Takes the place of the keyboard on a phone, and stands above everything
  /// here on a computer.
  final Widget? panel;

  /// In the order of their rank.
  final List<AppComposerBar> bars;

  /// For everything but [panel]. The rest belongs to the messages. One line of
  /// each part is always there, however little this is, and the words of one
  /// that waited while the list is open.
  final double maxHeight;

  /// Whether all [bars] are shown.
  final bool isOpen;

  /// The ID of the bar to look at in the open list, if there is not room for
  /// all. Without one that is the first that waited.
  final String? reveal;

  /// With whether they are to be shown now.
  final ValueChanged<bool> onToggle;

  /// Such as "+2", and what that means with the names of what waits.
  final String more;
  final String moreLabel;

  /// What the button does then.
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

  /// Something was at the field already, so what comes takes its place.
  bool _isTaken = false;

  /// Every bar keeps its state when it moves between the field and the list.
  final _places = <String, GlobalKey>{};
  Timer? _resizing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _isNew = false);
    if (widget.isOpen) _reveal(widget.reveal);
  }

  @override
  void dispose() {
    _resizing?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(AppComposerArea old) {
    super.didUpdateWidget(old);
    final bars = widget.bars;
    bool isGone(String id) => bars.every((bar) => bar.id != id);
    _heights.removeWhere((key, _) => isGone(key.$1));
    _places.removeWhere((id, _) => isGone(id));
    _isTaken = old.bars.isNotEmpty;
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
    if (widget.isOpen && (!old.isOpen || old.reveal != widget.reveal)) {
      _reveal(widget.reveal);
    }
  }

  void _onFocus(String id, bool hasFocus) {
    if (hasFocus) {
      _focused = id;
      if (widget.isOpen) _reveal(id);
    } else if (_focused == id) {
      _focused = null;
    }
  }

  /// Scrolls the list to [id], until the bars have found their heights.
  void _reveal(String? id, [int again = 2]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.isOpen) return;
      final bar =
          _places[id ?? widget.bars.elementAtOrNull(1)?.id]?.currentContext;
      if (bar == null) return;
      final list = Scrollable.maybeOf(bar)?.position.viewportDimension ?? 0;
      final height = bar.size?.height ?? 0;
      // Of a line that is cut the middle, where its words are. The gap below
      // it belongs to its height.
      final cut = height - list;
      final middle = cut <= 0
          ? 0.0
          : math.min(1.0, 0.5 + AppComposerArea.gap / 2 / cut);
      unawaited(Scrollable.ensureVisible(bar, alignment: middle));
      if (again > 0) _reveal(id, again - 1);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// How high a bar was, by its ID, whether the button stood beside it, and
  /// whether it was tight.
  final _heights = <(String, bool, bool), double>{};

  /// The same for another width or size of the text, so only a guess.
  final _former = <(String, bool, bool), double>{};
  (double, double)? _measuredFor;
  int _measuring = 0;

  void _onHeight((String, bool, bool) bar, double height) {
    if (height <= 0 || _heights[bar] == height) return;
    setState(() => _heights[bar] = height);
  }

  /// While a window is resized nothing begins anew with every frame.
  void _measureAgain() {
    _resizing?.cancel();
    _resizing = Timer(AppDurations.base, () {
      setState(() {
        _measuring++;
        _former
          ..clear()
          ..addAll(_heights);
        _heights.clear();
      });
    });
  }

  /// One line of a bar.
  static double _line(BuildContext context) => math.max(
    AppControlSizes.touch,
    AppTextSizes.body * 1.4 * _scale(context),
  );

  /// So much of the list can always be seen: the words of one line.
  static double _leastOfList(BuildContext context) =>
      math.max(30, AppTextSizes.small * 1.5 * _scale(context));

  Widget _bars(BuildContext context, BoxConstraints box) {
    const gap = AppComposerArea.gap;
    final available = box.maxHeight;
    final bars = widget.bars;
    final hasMore = bars.length > 1;
    final isOpen = (widget.isOpen || _isHeld) && hasMore;
    final scale = _scale(context);
    if (_measuredFor != (box.maxWidth, scale)) {
      if (_measuredFor != null) _measureAgain();
      _measuredFor = (box.maxWidth, scale);
    }
    final line = _line(context) + gap;

    /// How high [bar] is in full, once that is known well enough to say
    /// whether it fits into [room].
    double? full(AppComposerBar bar, double room, {required bool isFirst}) {
      final isBeside = isFirst && hasMore;
      final exact = _heights[(bar.id, isBeside, false)];
      if (exact != null) return exact + gap;
      // Beside the button nothing is lower than without it.
      final other = _heights[(bar.id, !isBeside, false)];
      if (other == null || isBeside != other + gap > room) return null;
      return other + gap;
    }

    double tight(AppComposerBar bar, {required bool isFirst}) {
      final height = _heights[(bar.id, isFirst && hasMore, true)];
      return height == null ? line : height + gap;
    }

    Widget part(
      AppComposerBar bar,
      double room, {
      required bool isFirst,
      required bool isTight,
      required bool isKnown,
    }) {
      final key = (bar.id, isFirst && hasMore, isTight);
      // It is built in full once to be measured. Nobody sees that if it will
      // probably be too high.
      final guess = (_former[key] ?? bar.room * scale) + gap;
      return _Rising(
        key: _places.putIfAbsent(bar.id, GlobalKey.new),
        // What takes the place of another is there at once: in between nothing
        // would be.
        isStill: _isNew || isFirst && _isTaken,
        isHidden: !isKnown && guess > room,
        child: Padding(
          padding: const EdgeInsets.only(bottom: gap),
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
                    of: (key, _measuring),
                    onHeight: (height) => _onHeight(key, height),
                    child: bar.build(context, isTight: isTight),
                  ),
                ),
              ),
              if (isFirst && hasMore) ...[
                const SizedBox(width: gap),
                _More(area: widget, isOpen: isOpen),
              ],
            ],
          ),
        ),
      );
    }

    // Opening the others leaves the first one as it is, unless none of them
    // could be seen beside it.
    final forFirst = available - (isOpen ? line : 0);
    final height = full(bars.first, forFirst, isFirst: true);
    final isTight = (height ?? 0) > forFirst;
    final first = part(
      bars.first,
      forFirst,
      isFirst: true,
      isTight: isTight,
      isKnown: height != null,
    );
    final heightOfFirst = isTight
        ? tight(bars.first, isFirst: true)
        : height ?? math.min(bars.first.room * scale + gap, forFirst);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isOpen)
          _list(
            bars.skip(1).toList(),
            math.max(_leastOfList(context), available - heightOfFirst),
            line,
            full: full,
            tight: tight,
            part: part,
          ),
        Flexible(
          child: SingleChildScrollView(
            primary: false,
            clipBehavior: Clip.none,
            child: first,
          ),
        ),
      ],
    );
  }

  /// What waited, above the first one, which stays where it is.
  Widget _list(
    List<AppComposerBar> bars,
    double room,
    double line, {
    required double? Function(
      AppComposerBar bar,
      double room, {
      required bool isFirst,
    })
    full,
    required double Function(AppComposerBar bar, {required bool isFirst}) tight,
    required Widget Function(
      AppComposerBar bar,
      double room, {
      required bool isFirst,
      required bool isTight,
      required bool isKnown,
    })
    part,
  }) {
    final heights = [for (final bar in bars) full(bar, room, isFirst: false)];
    final isTight = heights.nonNulls.fold(0.0, (a, b) => a + b) > room;
    final height = isTight
        ? bars.fold(0.0, (sum, bar) => sum + tight(bar, isFirst: false))
        : 0.0;
    final scrolls = height > room;
    var shown = room;
    if (scrolls && room >= line) {
      // Never ends with the empty edge of the next one: half of a line says
      // that there is more, and one whole line is worth more than that.
      final rest = room % line - AppComposerArea.gap;
      if (rest < line / 2 - AppComposerArea.gap) {
        shown = room < 2 * line
            ? line
            : (room ~/ line - 1) * line + AppComposerArea.gap + line / 2;
      }
    }
    // What scrolls ends above and below, but its shadows end on no side.
    return ClipRect(
      clipper: const _Scrolled(),
      clipBehavior: scrolls ? Clip.hardEdge : Clip.none,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: shown),
        child: SingleChildScrollView(
          primary: false,
          clipBehavior: Clip.none,
          // The others begin beside the first one, which is at the field.
          reverse: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, bar) in bars.indexed.toList().reversed)
                part(
                  bar,
                  room,
                  isFirst: false,
                  isTight: isTight,
                  isKnown: isTight || heights[i] != null,
                ),
            ],
          ),
        ),
      ),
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
        : _line(context) +
              AppComposerArea.gap +
              (widget.isOpen && bars.length > 1 ? _leastOfList(context) : 0);
    final forTabs = tabs == null || tabs.tabs.isEmpty
        ? 0.0
        : AppLaneTabs.heightOf(context);
    final height = math.max(widget.maxHeight, leastField + leastBar + forTabs);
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
                  constraints: BoxConstraints(
                    maxHeight: height - leastBar - forTabs,
                  ),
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

/// Says how many wait and shows them, with a sign if one of them may not be
/// overlooked. Its width stays, so that nothing beside it moves when it is
/// pressed.
class _More extends StatelessWidget {
  const _More({required this.area, required this.isOpen});

  final AppComposerArea area;
  final bool isOpen;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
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
                padding: const EdgeInsets.symmetric(horizontal: 11),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: state.hovered ? colors.hover : null,
                  borderRadius: theme.radius(AppRadii.full),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: isOpen ? 0 : 1,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (area.bars.skip(1).any((bar) => bar.warns)) ...[
                            AppIcon(
                              AppIcons.warning,
                              size: AppTextSizes.body,
                              color: colors.warning,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            area.more,
                            maxLines: 1,
                            style: theme.text(
                              AppTextSizes.small,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (isOpen)
                      AppIcon(
                        AppIcons.chevronDown,
                        size: AppTextSizes.title,
                        color: colors.text,
                      ),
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
  const _Rising({
    super.key,
    required this.isStill,
    required this.isHidden,
    required this.child,
  });

  final bool isStill;

  /// For the one frame in which it is measured.
  final bool isHidden;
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
        opacity: widget.isHidden ? 0 : value,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - value)),
          child: child,
        ),
      );
    },
    child: widget.child,
  );
}
