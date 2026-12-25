// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import 'lane_colors.dart';

/// A lane that a text can go to.
@immutable
final class AppLaneTab {
  const AppLaneTab({
    required this.id,
    required this.name,
    required this.label,
    required this.color,
    required this.icon,
    this.letter,
    this.count = 0,
  });

  /// The same as long as it is the same lane.
  final Object id;

  /// A few words, cut where there is no room.
  final String name;

  /// Read aloud, and shown while a pointer rests on it: everything the tab
  /// says, with [count] in words.
  final String label;
  final Color color;

  /// In front of the name, and all that is left of it in a narrow place. The
  /// [letter] takes its place if there is one.
  final AppIconData icon;
  final String? letter;

  /// Unread messages.
  final int count;
}

/// The button for the lanes that share one place, such as "+3".
@immutable
final class AppLaneRest {
  const AppLaneRest({
    required this.text,
    required this.label,
    required this.onPressed,
    this.count = 0,
  });

  final String text;

  /// Read aloud, with [count] in words.
  final String label;

  /// With its place on the screen.
  final ValueChanged<Rect> onPressed;
  final int count;
}

/// Says where the text in the field below goes, and lets somebody change that.
///
/// It has no height without [tabs]. The chosen one is filled and always shows
/// its name; the others give theirs up where it is narrow. The keyboard stops
/// here once: the arrows go from one to the next, Enter chooses.
class AppLaneTabs extends StatefulWidget {
  const AppLaneTabs({
    super.key,
    required this.label,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    this.onMenu,
    this.menuLabel = '',
    this.rest,
    this.isStill = false,
  });

  /// What all of them are, read aloud.
  final String label;
  final List<AppLaneTab> tabs;

  /// The [AppLaneTab.id] of the chosen one, which must be among [tabs].
  final Object? selected;

  /// Also for the one that is chosen already.
  final ValueChanged<Object> onSelected;

  /// By the other mouse button, a long press, the menu key or a screen reader,
  /// with the place of the tab on the screen.
  final void Function(Object id, Rect place)? onMenu;
  final String menuLabel;
  final AppLaneRest? rest;

  /// What is there now was there before anybody looked, so nothing moves.
  final bool isStill;

  /// Between two tabs, and between them and the field.
  static const gap = 6.0;

  /// With the gap to the field.
  static double heightOf(BuildContext context) =>
      _Sizes.of(context).height + gap;

  @override
  State<AppLaneTabs> createState() => AppLaneTabsState();
}

/// Sizes that follow the text.
final class _Sizes {
  _Sizes._(this.scale)
    : symbol = 20 * scale.clamp(1, 1.6),
      badge = 18 * scale.clamp(1, 1.6),
      pill = math.max(isTouchPlatform ? 40 : 34, 13 * 1.4 * scale + 14);

  factory _Sizes.of(BuildContext context) => _Sizes._(
    MediaQuery.textScalerOf(context).scale(AppTextSizes.small) /
        AppTextSizes.small,
  );

  final double scale;
  final double symbol;
  final double badge;

  /// The height that is drawn, and the one that reacts.
  final double pill;
  double get height => math.max(AppControlSizes.touch, pill);

  static const edge = 7.0;
  static const end = 14.0;

  /// So far a count covers the symbol where there is no name between them.
  static const cover = 8.0;
}

final class _Shown {
  _Shown(this.tab, {required this.grows});

  AppLaneTab tab;

  /// Whether it was not there from the beginning.
  final bool grows;
  bool isLeaving = false;
}

class AppLaneTabsState extends State<AppLaneTabs> {
  /// What is drawn. A tab that went away stays in it until it has closed.
  late List<_Shown> _shown = [
    for (final tab in widget.tabs) _Shown(tab, grows: false),
  ];
  final _nodes = <Object, FocusNode>{};
  final _keys = <Object, GlobalKey>{};
  final _scroll = ScrollController();

  /// The width and the scale of the text of the last layout. In another one
  /// everything is at its place at once.
  (double, double)? _room;

  static const _rest = Object();

  /// Whether the row comes up beside a field that was there without it.
  bool _opens = false;

  FocusNode _nodeOf(Object id) => _nodes[id] ??= FocusNode()
    ..addListener(() {
      if (mounted) setState(() {});
    });

  /// Takes the keyboard to the chosen tab.
  void focus() {
    if (widget.selected case final id?) _nodeOf(id).requestFocus();
  }

  /// Where the tab is on the screen, or null.
  Rect? placeOf(Object id) => switch (_keys[id]?.currentContext) {
    null => null,
    final context => _placeOf(context),
  };

  static Rect _placeOf(BuildContext context) {
    final box = context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  void didUpdateWidget(AppLaneTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    final tabs = widget.tabs;
    if (tabs.isEmpty) return;
    final wasEmpty = oldWidget.tabs.isEmpty;
    if (wasEmpty && _shown.isEmpty) _opens = true;
    final ids = {for (final tab in tabs) tab.id};
    final before = {
      if (!wasEmpty)
        for (final shown in _shown) shown.tab.id: shown,
    };
    final next = [
      for (final tab in tabs)
        switch (before[tab.id]) {
          final shown? when !shown.isLeaving => shown..tab = tab,
          // All at once with the row, one by one beside others.
          _ => _Shown(tab, grows: !wasEmpty && !widget.isStill),
        },
    ];
    // Whatever leaves does so beside the one it stood after.
    if (!wasEmpty) {
      for (final (i, shown) in _shown.indexed) {
        if (ids.contains(shown.tab.id)) continue;
        shown.isLeaving = true;
        final after = i == 0
            ? -1
            : next.indexWhere((s) => s.tab.id == _shown[i - 1].tab.id);
        next.insert(after + 1, shown);
      }
    }
    _shown = next;
    _nodes.removeWhere((id, node) {
      if (id == _rest || ids.contains(id)) return false;
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
      return true;
    });
    _keys.removeWhere((id, _) => _shown.every((s) => s.tab.id != id));
    if (oldWidget.selected != widget.selected ||
        oldWidget.tabs.length != tabs.length) {
      _reveal();
    }
  }

  /// Brings the chosen one into view, in case not all fit.
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (_scroll.position.maxScrollExtent <= 0) return;
      final context = _keys[widget.selected]?.currentContext;
      if (context == null) return;
      unawaited(
        Scrollable.ensureVisible(
          context,
          alignment: 0.5,
          duration: AppTheme.of(context).duration(AppDurations.base),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent || !_isPlain(event)) return KeyEventResult.ignored;
    final ids = [
      for (final tab in widget.tabs) tab.id,
      if (widget.rest != null) _rest,
    ];
    final at = ids.indexWhere((id) => _nodes[id]?.hasPrimaryFocus ?? false);
    if (at < 0) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final to = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight => at + forward,
      LogicalKeyboardKey.arrowLeft => at - forward,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => ids.length - 1,
      _ => null,
    };
    if (to != null) {
      final id = ids[to.clamp(0, ids.length - 1)];
      _nodeOf(id).requestFocus();
      if (_keys[id]?.currentContext case final context?) {
        unawaited(Scrollable.ensureVisible(context, alignment: 0.5));
      }
      return KeyEventResult.handled;
    }
    final isMenu =
        event.logicalKey == LogicalKeyboardKey.contextMenu ||
        event.logicalKey == LogicalKeyboardKey.f10 &&
            HardwareKeyboard.instance.isShiftPressed;
    if (!isMenu || ids[at] == _rest || widget.onMenu == null) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) widget.onMenu!(ids[at], placeOf(ids[at])!);
    return KeyEventResult.handled;
  }

  static bool _isPlain(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    return !keyboard.isAltPressed &&
        !keyboard.isControlPressed &&
        !keyboard.isMetaPressed &&
        (!keyboard.isShiftPressed ||
            event.logicalKey == LogicalKeyboardKey.f10);
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final isEmpty = widget.tabs.isEmpty;
    if (isEmpty && _shown.isEmpty) {
      return const SizedBox(width: double.infinity);
    }
    final height = isEmpty ? 0.0 : AppLaneTabs.heightOf(context);
    return TweenAnimationBuilder(
      // The first value counts only when the row appears.
      tween: Tween(begin: _opens ? 0 : height, end: height),
      duration: widget.isStill
          ? Duration.zero
          : theme.duration(AppDurations.base),
      curve: Curves.easeOutCubic,
      onEnd: () {
        if (widget.tabs.isEmpty) setState(() => _shown = []);
      },
      builder: (context, value, child) => ClipRect(
        clipBehavior: value == height ? Clip.none : Clip.hardEdge,
        child: Align(
          // The first tab stays below the first lane.
          alignment: AlignmentDirectional.topStart,
          heightFactor: value / AppLaneTabs.heightOf(context),
          child: child,
        ),
      ),
      child: IgnorePointer(
        ignoring: isEmpty,
        child: ExcludeSemantics(
          excluding: isEmpty,
          child: ExcludeFocus(
            excluding: isEmpty,
            child: Padding(
              padding: const EdgeInsets.only(bottom: AppLaneTabs.gap),
              child: LayoutBuilder(builder: _row),
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, BoxConstraints box) {
    final sizes = _Sizes.of(context);
    final style = DefaultTextStyle.of(context).style.merge(
      AppTheme.of(context).text(AppTextSizes.small, weight: FontWeight.w600),
    );
    double wide(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    double badge(int count) => count == 0
        ? 0
        : math.max(
            sizes.badge,
            wide('$count', style.copyWith(fontSize: AppTextSizes.caption)) + 10,
          );

    final tabs = [
      for (final shown in _shown)
        if (!shown.isLeaving) shown.tab,
    ];
    final rest = widget.rest;
    final restWidth = rest == null
        ? 0.0
        : math.max(
            AppControlSizes.touch,
            wide(rest.text, style) +
                24 +
                (rest.count == 0 ? 0 : badge(rest.count) + 6),
          );
    final widths = _widths(
      [
        for (final tab in tabs)
          (
            tight: math.max(
              AppControlSizes.touch,
              2 * _Sizes.edge +
                  sizes.symbol +
                  (tab.count == 0 ? 0 : badge(tab.count) - _Sizes.cover),
            ),
            // A long name does not take the place of the others.
            full:
                _Sizes.edge +
                sizes.symbol +
                7 +
                math.min(wide(tab.name, style), 200 * sizes.scale) +
                (tab.count == 0 ? 0 : badge(tab.count) + 7 - 5) +
                _Sizes.end,
          ),
      ],
      chosen: tabs.indexWhere((tab) => tab.id == widget.selected),
      room:
          box.maxWidth -
          AppLaneTabs.gap * (tabs.length - (rest == null ? 1 : 0)) -
          restWidth,
      scale: sizes.scale,
    );
    final width = {for (final (i, tab) in tabs.indexed) tab.id: widths[i]};
    final sum =
        widths.fold(0.0, (a, b) => a + b) +
        AppLaneTabs.gap * (tabs.length - (rest == null ? 1 : 0)) +
        restWidth;
    final room = (box.maxWidth, sizes.scale);
    final isSame = _room == null || _room == room;
    _room = room;
    final focused = _nodes.entries
        .where((e) => e.value.hasPrimaryFocus)
        .firstOrNull
        ?.key;
    final stop = focused ?? widget.selected;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onKey,
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        primary: false,
        clipBehavior: sum > box.maxWidth + 0.01 ? Clip.hardEdge : Clip.none,
        child: Row(
          children: [
            Semantics(
              container: true,
              explicitChildNodes: true,
              role: SemanticsRole.tabBar,
              label: widget.label,
              child: Row(
                children: [
                  for (final shown in _shown)
                    _Tab(
                      key: _keys[shown.tab.id] ??= GlobalKey(),
                      tab: shown.tab,
                      sizes: sizes,
                      badge: badge(shown.tab.count),
                      style: style,
                      width: shown.isLeaving ? 0 : width[shown.tab.id]!,
                      isFirst: identical(shown, _shown.first),
                      isLeaving: shown.isLeaving,
                      grows: shown.grows,
                      jumps: !isSame,
                      isChosen: shown.tab.id == widget.selected,
                      node: shown.isLeaving
                          ? null
                          : (_nodeOf(shown.tab.id)
                              ..skipTraversal = shown.tab.id != stop),
                      menuLabel: widget.menuLabel,
                      onPressed: () => widget.onSelected(shown.tab.id),
                      onMenu: widget.onMenu == null
                          ? null
                          : (place) => widget.onMenu!(shown.tab.id, place),
                      onGone: () => setState(
                        () => _shown.removeWhere(
                          (s) => s.isLeaving && s.tab.id == shown.tab.id,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (rest != null) ...[
              const SizedBox(width: AppLaneTabs.gap),
              _RestButton(
                rest: rest,
                sizes: sizes,
                style: style,
                width: restWidth,
                badge: badge(rest.count),
                node: _nodeOf(_rest)..skipTraversal = stop != _rest,
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The chosen tab comes first. What is left is shared by the others, whose
  /// names go all together once too little of them would be seen.
  static List<double> _widths(
    List<({double tight, double full})> tabs, {
    required int chosen,
    required double room,
    required double scale,
  }) {
    double sum(Iterable<double> widths) => widths.fold(0, (a, b) => a + b);
    if (sum(tabs.map((t) => t.full)) <= room) {
      return [for (final tab in tabs) tab.full];
    }
    final others = [
      for (final (i, tab) in tabs.indexed)
        if (i != chosen) tab,
    ];
    final own = chosen < 0 ? null : tabs[chosen];
    // So much of its name is always there.
    final least = own == null
        ? 0.0
        : math.min(own.full, own.tight + 56 * scale);
    final forOwn = own == null
        ? 0.0
        : math.max(
            least,
            math.min(own.full, room - sum(others.map((t) => t.tight))),
          );
    var left = room - forOwn;
    var open = others.length;
    final share = <double>[];
    // Short names first, so that the long ones get what these leave.
    final byLength = [...others]..sort((a, b) => a.full.compareTo(b.full));
    final given = <({double tight, double full}), double>{};
    for (final tab in byLength) {
      final width = math.min(tab.full, left / open);
      given[tab] = width;
      left -= width;
      open--;
    }
    final isTight = others.any(
      (tab) => given[tab]! < tab.full && given[tab]! < tab.tight + 48 * scale,
    );
    for (final tab in tabs) {
      share.add(
        identical(tab, own)
            ? forOwn
            : isTight
            ? tab.tight
            : given[tab]!,
      );
    }
    if (own != null && chosen >= 0) share[chosen] = forOwn;
    return share;
  }
}

/// What moves in a tab.
@immutable
final class _Look {
  const _Look(this.width, this.chosen);

  final double width;

  /// From 0 to 1.
  final double chosen;

  @override
  bool operator ==(Object other) =>
      other is _Look && other.width == width && other.chosen == chosen;

  @override
  int get hashCode => Object.hash(width, chosen);
}

class _LookTween extends Tween<_Look> {
  _LookTween({super.begin, super.end});

  @override
  _Look lerp(double t) => _Look(
    lerpDouble(begin!.width, end!.width, t)!,
    lerpDouble(begin!.chosen, end!.chosen, t)!,
  );
}

class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    required this.tab,
    required this.sizes,
    required this.badge,
    required this.style,
    required this.width,
    required this.isFirst,
    required this.isLeaving,
    required this.grows,
    required this.jumps,
    required this.isChosen,
    required this.node,
    required this.menuLabel,
    required this.onPressed,
    required this.onMenu,
    required this.onGone,
  });

  final AppLaneTab tab;
  final _Sizes sizes;
  final double badge;
  final TextStyle style;
  final double width;
  final bool isFirst, isLeaving, grows, jumps, isChosen;
  final FocusNode? node;
  final String menuLabel;
  final VoidCallback onPressed;
  final ValueChanged<Rect>? onMenu;
  final VoidCallback onGone;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final target = _Look(width, isChosen ? 1 : 0);
    final look = TweenAnimationBuilder(
      // Every change begins where the last one is, so a quick second choice
      // turns it round.
      tween: _LookTween(begin: grows ? const _Look(0, 0) : target, end: target),
      duration: jumps ? Duration.zero : theme.duration(AppDurations.base),
      curve: Curves.easeOutCubic,
      onEnd: isLeaving ? onGone : null,
      builder: (context, look, _) => _content(context, theme, look),
    );
    return IgnorePointer(
      ignoring: isLeaving,
      child: ExcludeSemantics(excluding: isLeaving, child: look),
    );
  }

  Widget _content(BuildContext context, AppThemeData theme, _Look look) {
    final least = 2 * _Sizes.edge + sizes.symbol;
    final width = math.max(0.0, look.width);
    // The gap comes and goes with the tab.
    final gap = isFirst ? 0.0 : AppLaneTabs.gap * math.min(1, width / least);
    Rect place() => AppLaneTabsState._placeOf(context);
    final pressable = AppPressable(
      label: tab.label,
      role: SemanticsRole.tab,
      selected: isChosen,
      focusNode: node,
      onPressed: onPressed,
      spokenActions: {
        if (onMenu case final onMenu?) menuLabel: () => onMenu(place()),
      },
      builder: (context, state) => _pill(
        theme,
        look,
        width,
        least,
        state,
        isRtl: Directionality.of(context) == TextDirection.rtl,
      ),
    );
    return Padding(
      padding: EdgeInsetsDirectional.only(start: gap),
      child: SizedBox(
        width: width,
        height: sizes.height,
        child: AppTooltip(
          text: tab.label,
          child: GestureDetector(
            excludeFromSemantics: true,
            onSecondaryTapUp: onMenu == null ? null : (_) => onMenu!(place()),
            child: GestureDetector(
              excludeFromSemantics: true,
              supportedDevices: const {
                PointerDeviceKind.touch,
                PointerDeviceKind.stylus,
              },
              onLongPress: onMenu == null
                  ? null
                  : () {
                      AppHaptics.of(context).mark();
                      onMenu!(place());
                    },
              child: pressable,
            ),
          ),
        ),
      ),
    );
  }

  Widget _pill(
    AppThemeData theme,
    _Look look,
    double width,
    double least,
    PressableState state, {
    required bool isRtl,
  }) {
    final colors = theme.colors;
    final lane = tab.color;
    final quiet = theme.laneGround(lane);
    final onLane = theme.onLane(lane);
    final ground = Color.lerp(quiet, lane, look.chosen)!;
    final ink = Color.lerp(colors.text, onLane, look.chosen)!;
    final symbol = Color.lerp(lane, onLane, look.chosen)!;
    final onSymbol = Color.lerp(onLane, lane, look.chosen)!;
    final hasCount = tab.count > 0;
    final forName =
        width -
        _Sizes.edge -
        sizes.symbol -
        7 -
        (hasCount ? badge + 7 + 2 : _Sizes.end);
    return Container(
      width: width,
      height: sizes.pill,
      clipBehavior: width < least ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: state.hovered ? Color.alphaBlend(colors.hover, ground) : ground,
        borderRadius: theme.radius(AppRadii.full),
      ),
      child: OverflowBox(
        alignment: AlignmentDirectional.centerStart,
        minWidth: math.max(width, least),
        // The count keeps its room in the row although it is moved.
        maxWidth: math.max(width, least + (hasCount ? badge : 0)),
        child: Row(
          children: [
            const SizedBox(width: _Sizes.edge),
            Container(
              width: sizes.symbol,
              height: sizes.symbol,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: symbol, shape: BoxShape.circle),
              child: switch (tab.letter) {
                final letter? => Text(
                  letter,
                  textScaler: TextScaler.noScaling,
                  style: style.copyWith(
                    fontSize: sizes.symbol * 0.58,
                    height: 1,
                    fontWeight: FontWeight.w700,
                    color: onSymbol,
                  ),
                ),
                null => AppIcon(
                  tab.icon,
                  size: sizes.symbol * 0.68,
                  color: onSymbol,
                ),
              },
            ),
            if (forName >= 12) ...[
              const SizedBox(width: 7),
              SizedBox(
                width: forName,
                child: Opacity(
                  opacity: math.min(1, forName / 32),
                  child: Text(
                    tab.name,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(color: ink),
                  ),
                ),
              ),
            ],
            if (hasCount) ...[
              if (forName >= 12) const SizedBox(width: 2),
              Transform.translate(
                offset: Offset(
                  forName >= 12
                      ? 0
                      : isRtl
                      ? _Sizes.cover
                      : -_Sizes.cover,
                  0,
                ),
                child: _Count(
                  count: tab.count,
                  width: badge,
                  height: sizes.badge,
                  style: style,
                  ground: symbol,
                  ink: onSymbol,
                  // Keeps the two apart where one covers the other.
                  rim: forName >= 12 ? null : ground,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({
    required this.count,
    required this.width,
    required this.height,
    required this.style,
    required this.ground,
    required this.ink,
    this.rim,
  });

  final int count;
  final double width, height;
  final TextStyle style;
  final Color ground, ink;
  final Color? rim;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: ground,
      borderRadius: AppTheme.of(context).radius(AppRadii.full),
      boxShadow: [
        if (rim case final rim?) BoxShadow(color: rim, spreadRadius: 1.5),
      ],
    ),
    child: Text(
      '$count',
      maxLines: 1,
      softWrap: false,
      style: style.copyWith(
        fontSize: AppTextSizes.caption,
        height: 1.2,
        color: ink,
      ),
    ),
  );
}

class _RestButton extends StatelessWidget {
  const _RestButton({
    required this.rest,
    required this.sizes,
    required this.style,
    required this.width,
    required this.badge,
    required this.node,
  });

  final AppLaneRest rest;
  final _Sizes sizes;
  final TextStyle style;
  final double width, badge;
  final FocusNode node;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final lane = theme.laneColor(null);
    return SizedBox(
      width: width,
      height: sizes.height,
      child: AppTooltip(
        text: rest.label,
        child: AppPressable(
          label: rest.label,
          focusNode: node,
          onPressed: () => rest.onPressed(AppLaneTabsState._placeOf(context)),
          builder: (context, state) => Container(
            width: width,
            height: sizes.pill,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: state.hovered
                  ? Color.alphaBlend(colors.hover, theme.laneGround(lane))
                  : theme.laneGround(lane),
              borderRadius: theme.radius(AppRadii.full),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(rest.text, maxLines: 1, style: style),
                if (rest.count > 0) ...[
                  const SizedBox(width: 6),
                  _Count(
                    count: rest.count,
                    width: badge,
                    height: sizes.badge,
                    style: style,
                    ground: lane,
                    ink: theme.onLane(lane),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
