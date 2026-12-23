// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_keyboard_space.dart';

/// Scrolls messages with the newest at the bottom.
///
/// Somebody who reads older messages keeps their place when new ones arrive
/// below or older ones load above. At the bottom the view follows.
class AppTimelineView extends StatefulWidget {
  const AppTimelineView({
    super.key,
    required this.ids,
    required this.itemBuilder,
    required this.toNewestLabel,
    this.controller,
    this.header,
    this.onNearTop,
    this.onAtNewest,
    this.onFocus,
    this.onActivate,
    this.onLeave,
    this.topPadding = 0,
    this.bottomPadding = 0,
  });

  /// One stable ID per item, newest first.
  final List<String> ids;
  final Widget Function(BuildContext context, int index) itemBuilder;

  /// Names the button at the bottom. It gets the number of items that arrived
  /// below since the newest was in view.
  final String Function(int arrived) toNewestLabel;
  final AppTimelineController? controller;

  /// Above the oldest item, such as a sign that more is loading.
  final Widget? header;

  /// Called while the top is close, possibly many times.
  final VoidCallback? onNearTop;

  /// Whether the newest item is in view, whenever that changes.
  final ValueChanged<bool>? onAtNewest;

  /// The item that the keyboard is at, or null.
  final ValueChanged<String?>? onFocus;

  /// Enter on an item, with the middle of it on the screen.
  final void Function(String id, Offset position)? onActivate;

  /// Esc on an item, or a step beyond the newest one.
  final VoidCallback? onLeave;

  /// What floating controls cover at the edges.
  final double topPadding;
  final double bottomPadding;

  /// Whether the keyboard is at the item around [context].
  static bool isFocused(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ItemFocus>()?.hasFocus ??
      false;

  @override
  State<AppTimelineView> createState() => _AppTimelineViewState();
}

/// Moves an [AppTimelineView] from outside.
class AppTimelineController {
  _AppTimelineViewState? _view;

  void toNewest() => _view?._toNewest();

  void toOldest() => _view?._toOldest();

  /// Almost one screen, so that a line stays to go on from.
  void pageUp() => _view?._page(1);
  void pageDown() => _view?._page(-1);

  /// Takes the keyboard to the item above or below the current one. Without
  /// one it begins at the lowest item in view.
  void focusOlder() => _view?._moveFocus(1);
  void focusNewer() => _view?._moveFocus(-1);
}

class _AppTimelineViewState extends State<AppTimelineView> {
  static const _near = 600.0;

  /// Closer to the bottom than this, the newest item counts as seen.
  static const _seenDistance = 48.0;

  final _scroll = ScrollController();

  /// The list that begins at the fixed point.
  var _center = GlobalKey();

  /// Items that lie above the fixed point. Everything newer grows downwards
  /// from there, so nothing that is on the screen moves.
  late Set<String> _above;
  int _newer = 0;
  bool _isAway = false;
  bool? _isAtNewest;

  /// What was there when the newest item was last in view.
  Set<String> _seen = const {};
  List<String>? _seenIds;
  int _arrived = 0;

  /// The items that are built now.
  final _items = <String, _ItemState>{};
  String? _focused;

  /// Where a running animation goes, so that fast presses add up.
  double? _target;

  @override
  void initState() {
    super.initState();
    _above = widget.ids.toSet();
    widget.controller?._view = this;
    _checkLater();
  }

  @override
  void didUpdateWidget(AppTimelineView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller?._view == this) old.controller?._view = null;
      widget.controller?._view = this;
    }
    if (identical(old.ids, widget.ids)) return;
    final ids = widget.ids;
    final known = ids.indexWhere(_above.contains);
    _newer = known < 0 ? 0 : known;
    _above = ids.skip(_newer).toSet();
    _checkLater();
  }

  /// A change of the items is followed by a new layout only if it is visible.
  void _checkLater() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _onMetrics(_scroll.position);
  });

  @override
  void dispose() {
    if (widget.controller?._view == this) widget.controller?._view = null;
    _scroll.dispose();
    super.dispose();
  }

  void _toNewest() {
    // Messages that were added just now are laid out first.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final position = _scroll.position;
        final distance = position.pixels - position.minScrollExtent;
        if (distance < 1) return;
        final duration = AppTheme.of(context).duration(AppDurations.base);
        if (_newer == 0 &&
            duration > Duration.zero &&
            distance < position.viewportDimension * 2) {
          unawaited(
            position.animateTo(
              0,
              duration: duration,
              curve: Curves.easeOutCubic,
            ),
          );
          return;
        }
        // The heights in between are only estimates. With the fixed point at
        // the newest message, zero is exactly the bottom.
        setState(() {
          _newer = 0;
          _above = widget.ids.toSet();
          // A new list, because the old one remembers other places.
          _center = GlobalKey();
        });
        position.jumpTo(0);
      })
      ..scheduleFrame();
  }

  /// As far as messages are loaded. More of them load there.
  void _toOldest() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final duration = AppTheme.of(context).duration(AppDurations.slow);
    // The heights on the way are only estimates, so the end is set at last.
    void end() => position.jumpTo(position.maxScrollExtent);
    if (duration == Duration.zero) return end();
    unawaited(
      position
          .animateTo(
            position.maxScrollExtent,
            duration: duration,
            curve: Curves.easeOutCubic,
          )
          .then((_) {
            if (mounted && !position.isScrollingNotifier.value) end();
          }),
    );
  }

  /// Up is positive, as in the reversed list.
  void _page(int direction) {
    if (!_scroll.hasClients) return;
    final room = _scroll.position.viewportDimension;
    final page = room - widget.topPadding - widget.bottomPadding;
    _scrollBy(direction * math.max(page * 0.9, room * 0.3));
  }

  void _scrollBy(double distance) {
    final position = _scroll.position;
    final to = ((_target ?? position.pixels) + distance).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final duration = AppTheme.of(context).duration(AppDurations.base);
    if (duration == Duration.zero) return position.jumpTo(to);
    _target = to;
    unawaited(
      position
          .animateTo(to, duration: duration, curve: Curves.easeOutCubic)
          .whenComplete(() {
            if (_target == to) _target = null;
          }),
    );
  }

  /// The place of an item in the view, or null while it is not built.
  Rect? _placeOf(String id) {
    final item = _items[id]?.context.findRenderObject();
    final view = context.findRenderObject();
    if (item is! RenderBox || !item.hasSize || view is! RenderBox) return null;
    return item.localToGlobal(Offset.zero, ancestor: view) & item.size;
  }

  void _moveFocus(int by) {
    final ids = widget.ids;
    final now = _focused == null ? -1 : ids.indexOf(_focused!);
    if (now < 0) {
      final height = context.size!.height;
      final lowest = ids.indexWhere((id) {
        final place = _placeOf(id);
        return place != null &&
            place.top < height - widget.bottomPadding &&
            place.bottom > widget.topPadding;
      });
      if (lowest >= 0) _focus(ids[lowest]);
    } else if (now + by < 0) {
      widget.onLeave?.call();
    } else if (now + by < ids.length) {
      _focus(ids[now + by]);
    }
  }

  void _focus(String id) {
    final place = _placeOf(id);
    // The neighbour of an item in view is always built.
    if (place == null) return;
    _items[id]!._node.requestFocus();
    final bottom = context.size!.height - widget.bottomPadding;
    final top = widget.topPadding;
    if (place.top < top) {
      _scrollBy(top - place.top + 12);
    } else if (place.bottom > bottom) {
      // The top of a tall one is where reading begins.
      _scrollBy(-math.min(place.bottom - bottom + 6, place.top - top));
    }
  }

  void _onItemFocus(String id, bool hasFocus) {
    if (hasFocus ? _focused == id : _focused != id) return;
    _focused = hasFocus ? id : null;
    widget.onFocus?.call(_focused);
  }

  bool _onMetrics(ScrollMetrics metrics) {
    if (metrics.maxScrollExtent - metrics.pixels < _near) {
      widget.onNearTop?.call();
    }
    final distance = metrics.pixels - metrics.minScrollExtent;
    final isAtNewest = distance < _seenDistance;
    final ids = widget.ids;
    if (isAtNewest && !identical(_seenIds, ids)) {
      _seenIds = ids;
      _seen = ids.toSet();
    }
    final known = isAtNewest ? 0 : ids.indexWhere(_seen.contains);
    final arrived = math.max(0, known);
    final isAway = distance > 240 || arrived > 0;
    if (isAway != _isAway || arrived != _arrived) {
      setState(() {
        _isAway = isAway;
        _arrived = arrived;
      });
    }
    if (isAtNewest != _isAtNewest) {
      _isAtNewest = isAtNewest;
      widget.onAtNewest?.call(isAtNewest);
    }
    return false;
  }

  Widget _item(BuildContext context, int index) {
    final id = widget.ids[index];
    return _Item(
      key: ValueKey(id),
      id: id,
      view: this,
      child: Builder(builder: (context) => widget.itemBuilder(context, index)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final height = math.max(1, box.maxHeight);
        return Stack(
          fit: StackFit.expand,
          children: [
            NotificationListener<ScrollMetricsNotification>(
              onNotification: (n) => _onMetrics(n.metrics),
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (n) => _onMetrics(n.metrics),
                child: Semantics(
                  explicitChildNodes: true,
                  child: AppKeyboardHandle(
                    child: CustomScrollView(
                      controller: _scroll,
                      reverse: true,
                      center: _center,
                      // The fixed point lies above the floating field.
                      anchor: (widget.bottomPadding / height).clamp(0, 1),
                      physics: const _FollowNewest(),
                      slivers: [
                        SliverToBoxAdapter(
                          child: SizedBox(height: widget.bottomPadding),
                        ),
                        // Laid out away from the fixed point, so the order is
                        // the other way round.
                        SliverList.builder(
                          itemCount: _newer,
                          itemBuilder: (context, i) =>
                              _item(context, _newer - 1 - i),
                        ),
                        SliverList.builder(
                          key: _center,
                          itemCount: widget.ids.length - _newer,
                          itemBuilder: (context, i) =>
                              _item(context, _newer + i),
                        ),
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.only(top: widget.topPadding),
                            child: widget.header,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 20,
              right: 20,
              bottom: widget.bottomPadding - 4,
              child: Center(
                child: AnimatedSwitcher(
                  duration: theme.duration(AppDurations.base),
                  child: _isAway
                      ? _ToNewest(
                          label: widget.toNewestLabel(_arrived),
                          showsLabel: _arrived > 0,
                          onPressed: _toNewest,
                        )
                      : const SizedBox(),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Says what arrived below, and leads there.
class _ToNewest extends StatelessWidget {
  const _ToNewest({
    required this.label,
    required this.showsLabel,
    required this.onPressed,
  });

  final String label;
  final bool showsLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Semantics(
      liveRegion: showsLabel,
      child: AppGlass(
        isSolid: true,
        child: AppPressable(
          label: label,
          onPressed: onPressed,
          minSize: AppControlSizes.touch,
          builder: (context, state) => Padding(
            padding: showsLabel
                ? const EdgeInsetsDirectional.fromSTEB(12, 8, 18, 8)
                : EdgeInsets.zero,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  AppIcons.chevronDown,
                  size: AppTextSizes.heading,
                  color: theme.colors.text,
                ),
                if (showsLabel) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.text(
                        AppTextSizes.small,
                        weight: FontWeight.w600,
                      ),
                    ),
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

/// Lets the keyboard reach one item. Tab passes by, or it would take a press
/// for every message.
class _Item extends StatefulWidget {
  const _Item({
    super.key,
    required this.id,
    required this.view,
    required this.child,
  });

  final String id;
  final _AppTimelineViewState view;
  final Widget child;

  @override
  State<_Item> createState() => _ItemState();
}

class _ItemState extends State<_Item> {
  final _node = FocusNode(skipTraversal: true);
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    widget.view._items[widget.id] = this;
  }

  @override
  void dispose() {
    final items = widget.view._items;
    if (items[widget.id] == this) items.remove(widget.id);
    if (_hasFocus && widget.view.mounted) {
      // The view may not change while its items go.
      scheduleMicrotask(() {
        if (widget.view.mounted) widget.view._onItemFocus(widget.id, false);
      });
    }
    _node.dispose();
    super.dispose();
  }

  void _onFocus(bool _) {
    final hasFocus = _node.hasPrimaryFocus;
    if (hasFocus == _hasFocus) return;
    setState(() => _hasFocus = hasFocus);
    widget.view._onItemFocus(widget.id, hasFocus);
  }

  /// Fixed keys, because they mean something only here.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_node.hasPrimaryFocus || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final view = widget.view;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      view.widget.onLeave?.call();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.contextMenu) {
      final box = context.findRenderObject()! as RenderBox;
      view.widget.onActivate?.call(
        widget.id,
        box.localToGlobal(box.size.center(Offset.zero)),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    // The bubble says it itself, together with its text.
    includeSemantics: false,
    onFocusChange: _onFocus,
    onKeyEvent: _onKey,
    child: _ItemFocus(hasFocus: _hasFocus, child: widget.child),
  );
}

class _ItemFocus extends InheritedWidget {
  const _ItemFocus({required this.hasFocus, required super.child});

  final bool hasFocus;

  @override
  bool updateShouldNotify(_ItemFocus old) => hasFocus != old.hasFocus;
}

/// Stays at the newest message if it was there before the content changed, and
/// below the finger while the space changes.
class _FollowNewest extends ScrollPhysics {
  const _FollowNewest({super.parent});

  @override
  _FollowNewest applyTo(ScrollPhysics? ancestor) =>
      _FollowNewest(parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (!isScrolling &&
        newPosition.minScrollExtent < oldPosition.minScrollExtent &&
        oldPosition.pixels - oldPosition.minScrollExtent < 1) {
      return newPosition.minScrollExtent;
    }
    // The keyboard leaves with the finger that scrolls. The messages stay
    // below the finger instead of moving twice.
    final growth =
        newPosition.viewportDimension - oldPosition.viewportDimension;
    if (isScrolling && growth != 0) {
      return math.max(newPosition.minScrollExtent, newPosition.pixels - growth);
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}
