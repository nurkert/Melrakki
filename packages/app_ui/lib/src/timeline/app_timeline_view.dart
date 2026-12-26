// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../layers/app_glass.dart';
import '../layers/app_measured.dart';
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
    this.startAt,
    this.notice,
    this.header,
    this.onNearTop,
    this.onAtNewest,
    this.onFocus,
    this.onActivate,
    this.onLeave,
    this.onSideways,
    this.onUpDown,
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

  /// The item to begin with, near the top, such as the first unread one. It
  /// begins at the newest without one, or if everything below fits.
  final String? startAt;

  /// Floats above what is at the bottom, such as an [AppToast].
  final Widget? notice;

  /// Above the oldest item, such as a sign that more is loading.
  final Widget? header;

  /// Called while the top is close, possibly many times.
  final VoidCallback? onNearTop;

  /// Whether the newest item is in view, whenever that changes.
  final ValueChanged<bool>? onAtNewest;

  /// The item that the keyboard is at, or null.
  final ValueChanged<String?>? onFocus;

  /// Enter on an item. The context is the one of the item.
  final void Function(String id, BuildContext item)? onActivate;

  /// Esc on an item, or a step beyond the newest one.
  final VoidCallback? onLeave;

  /// The arrow to the left (-1) or right (1) on an item with parts beside each
  /// other, such as an album. False if it has none.
  final bool Function(String id, int by)? onSideways;

  /// The same for the arrows up (-1) and down (1) on an item with parts below
  /// each other, such as a poll. Alt with an arrow is left alone.
  final bool Function(String id, int by)? onUpDown;

  /// What floating controls cover at the edges.
  final double topPadding;
  final double bottomPadding;

  /// Whether the keyboard is at the item around [context].
  static bool isFocused(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ItemFocus>()?.hasFocus ??
      false;

  /// Moves only as far as [part] of an item needs to be seen, clear of what
  /// floats at the edges.
  static void reveal(BuildContext part) =>
      part.findAncestorStateOfType<_AppTimelineViewState>()?._reveal(part);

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

  /// Brings an item into view and lets it glow for a moment. It can be any
  /// distance away. With [takesFocus] the keyboard goes there too.
  void show(String id, {bool takesFocus = false}) =>
      _view?._show(id, takesFocus: takesFocus);

  /// Call it right before the view is built anew with other items, such as when
  /// lanes are hidden, or with the same items in other heights. The item closest
  /// to the middle that stays keeps its place, also while the view scrolls.
  /// [part] names what must not move inside an item whose own height can change,
  /// such as the bubble above a time.
  void hold({RenderBox? Function(BuildContext item)? part}) =>
      _view?._hold(part);

  /// The item, as long as it is on the screen or close to it.
  BuildContext? contextOf(String id) => _view?._items[id]?.context;
}

class _AppTimelineViewState extends State<AppTimelineView> {
  static const _near = 600.0;

  /// Closer to the bottom than this, the newest item counts as seen.
  static const _seenDistance = 48.0;

  late final _scroll = _Controller(
    comesBack: _comeBack,
    toOldest: _roomToOldest,
  );

  /// How far up the oldest item reaches the upper edge, during a layout. Flutter
  /// always lets somebody scroll as far as the fixed point, which can lie below
  /// that: then nothing but empty space would follow above the oldest one.
  double? _roomToOldest() {
    if (_newer == 0) return null;
    final center = _center.currentContext?.findRenderObject();
    final viewport = center?.parent;
    if (center is! RenderSliver || viewport is! RenderViewport) return null;
    var above = 0.0;
    for (
      RenderSliver? sliver = center;
      sliver != null;
      sliver = viewport.childAfter(sliver)
    ) {
      above += sliver.geometry?.scrollExtent ?? 0;
    }
    return above - viewport.size.height * (1 - viewport.anchor);
  }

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

  /// How far the messages step up for the notice, so that it does not lie on
  /// the newest one. Only who looks at that sees them move.
  double _noticeHeight = 0;
  bool _makesRoom = false;

  /// The items that are built now.
  final _items = <String, _ItemState>{};
  String? _focused;

  /// The running animation of the view.
  _Glide? _glide;

  /// The item that was shown last, and how often one was.
  String? _glowing;
  int _shows = 0;

  /// Who wants to know whether it can be seen.
  final _sights = <_AppSightState>{};
  bool _willLook = false;

  void _lookLater() {
    if (_willLook || _sights.isEmpty) return;
    _willLook = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _willLook = false;
      if (!mounted) return;
      for (final sight in [..._sights]) {
        sight._look();
      }
    });
  }

  /// Whether at least half of [box] is neither outside nor below what floats at
  /// the edges.
  bool _sees(RenderBox box) {
    final view = context.findRenderObject();
    if (view is! RenderBox || !box.hasSize) return false;
    final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    final seen =
        math.min(
          top + box.size.height,
          view.size.height - widget.bottomPadding,
        ) -
        math.max(top, widget.topPadding);
    return seen >= box.size.height / 2;
  }

  /// False for the one frame that is needed to measure the first place.
  bool _isPlaced = true;
  bool _isPlacing = false;

  /// What can be held, best first, with how far its part begins above the
  /// lower edge of the item. Only until the next frame.
  List<(String, double)>? _holdable;
  RenderBox? Function(BuildContext item)? _heldPart;

  /// What is held during this layout.
  (String, double)? _held;
  bool _isHolding = false;

  /// Too few items were left to fill the view around the held one. It stays
  /// where it is until somebody scrolls.
  bool _isApart = false;

  /// The keyboard goes back to an item that was built anew.
  bool _regainsFocus = false;

  @override
  void initState() {
    super.initState();
    final start = widget.startAt == null
        ? -1
        : widget.ids.indexOf(widget.startAt!);
    if (start > 0) {
      _newer = start;
      _seen = widget.ids.skip(start + 1).toSet();
      _isPlaced = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _isPlaced = true);
        _placeFixed(0);
      });
    }
    _above = widget.ids.skip(_newer).toSet();
    widget.controller?._view = this;
    _checkLater();
  }

  /// Moves the item at the fixed point up from the lower edge. [share] is the
  /// part of the free room that stays above it.
  void _placeFixed(double share) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final free =
        position.viewportDimension - widget.topPadding - widget.bottomPadding;
    final height = _placeOf(widget.ids[_newer])?.height ?? 0;
    final to = -math.max(0.0, (free - height) * (1 - share));
    position.jumpTo(
      to.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  void _show(String id, {required bool takesFocus}) {
    final index = widget.ids.indexOf(id);
    if (index < 0 || !_scroll.hasClients) return;
    setState(() {
      _glowing = id;
      _shows++;
    });
    final place = _placeOf(id);
    if (place != null) {
      if (takesFocus) _items[id]!._node.requestFocus();
      final height = context.size!.height;
      final (top, bottom) = (widget.topPadding, height - widget.bottomPadding);
      if (place.top >= top && place.bottom <= bottom) return;
      final middle = (top + bottom) / 2;
      // Of a tall one its beginning.
      final at = math.min(place.center.dy, place.top + (bottom - top) / 2);
      return _scrollBy(middle - at);
    }
    // The heights in between are only estimates, so it becomes the fixed
    // point.
    setState(() {
      _newer = index;
      _above = widget.ids.skip(index).toSet();
      _center = GlobalKey();
    });
    _isPlacing = true;
    _scroll.position.jumpTo(0);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _isPlacing = false;
        if (!mounted || _newer >= widget.ids.length) return;
        _placeFixed(0.5);
        if (takesFocus) _items[id]?._node.requestFocus();
      })
      ..scheduleFrame();
  }

  @override
  void didUpdateWidget(AppTimelineView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller?._view == this) old.controller?._view = null;
      widget.controller?._view = this;
    }
    if (old.notice == null && widget.notice != null) {
      _makesRoom = _isAtNewest ?? true;
    } else if (widget.notice == null) {
      _noticeHeight = 0;
    }
    // What floats below grows and shrinks from the lower edge. Whoever looks at
    // the newest item sees it make room, for everybody else nothing moves.
    final grown = widget.bottomPadding - old.bottomPadding;
    if (grown != 0 && !(_isAtNewest ?? true) && _scroll.hasClients) {
      _scroll.position.correctBy(grown);
      _glide?.move(grown);
    }
    if (_holdable?.isNotEmpty ?? false) return _keepPlace(old.ids);
    if (identical(old.ids, widget.ids)) return;
    final ids = widget.ids;
    final known = ids.indexWhere(_above.contains);
    _newer = known < 0 ? 0 : known;
    _above = ids.skip(_newer).toSet();
    _checkLater();
  }

  void _hold(RenderBox? Function(BuildContext item)? part) {
    if (!_scroll.hasClients) return;
    final height = context.size!.height;
    final middle = (widget.topPadding + height - widget.bottomPadding) / 2;
    final near = <(String, double)>[];
    for (final id in _items.keys) {
      final place = _placeOf(id);
      if (place == null || _spotOf(id).keptAlive) continue;
      final away = math.max(place.top - middle, middle - place.bottom);
      near.add((id, math.max(0, away)));
    }
    near.sort((a, b) => a.$2.compareTo(b.$2));
    _heldPart = part;
    _holdable = [for (final (id, _) in near) (id, _partOf(id))];
    WidgetsBinding.instance.addPostFrameCallback((_) => _holdable = null);
  }

  /// Makes the held item the fixed point, without moving it.
  void _keepPlace(List<String> before) {
    final ids = widget.ids;
    final left = ids.toSet();
    final (middle, _) = _holdable!.first;
    _held = _holdable!.where((item) => left.contains(item.$1)).firstOrNull;
    final id = _held?.$1 ?? _nearest(before, middle, left);
    final moved = _fromFixed(_held?.$1 ?? middle);
    _scroll.position.correctBy(moved);
    _glide?.move(moved);
    _newer = id == null ? 0 : ids.indexOf(id);
    _above = ids.skip(_newer).toSet();
    // New lists, because the old ones remember other places.
    _center = GlobalKey();
    _isHolding = true;
    final focused = _focused;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isHolding = false;
      _held = null;
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      _isApart = position.outOfRange && !position.isScrollingNotifier.value;
      if (focused != null) {
        _regainFocus(_items[focused] ?? _items[id ?? ids.firstOrNull]);
      }
    });
    _checkLater();
  }

  /// All items were built anew, and the keyboard was at one of them.
  void _regainFocus(_ItemState? item) {
    if (item == null) return;
    _regainsFocus = true;
    item._node.requestFocus();
    // The items that went report their loss before this.
    scheduleMicrotask(() => _regainsFocus = false);
  }

  /// The closest item in the order that is left, if none on the screen is.
  static String? _nearest(List<String> ids, String id, Set<String> left) {
    final at = ids.indexOf(id);
    for (var by = 1; by < ids.length; by++) {
      for (final i in [at - by, at + by]) {
        if (i >= 0 && i < ids.length && left.contains(ids[i])) return ids[i];
      }
    }
    return null;
  }

  SliverMultiBoxAdaptorParentData _spotOf(String id) {
    RenderObject? box = _items[id]!.context.findRenderObject();
    while (box!.parentData is! SliverMultiBoxAdaptorParentData) {
      box = box.parent;
    }
    return box.parentData! as SliverMultiBoxAdaptorParentData;
  }

  /// How far the lower edge of a built item lies below the fixed point.
  /// Independent of the scrolling since the last layout.
  double _fromFixed(String id) {
    final offset = _spotOf(id).layoutOffset!;
    return _above.contains(id) ? -offset : offset + _rowOf(id)!.height;
  }

  _RenderRow? _rowOf(String id) =>
      _items[id]?.context.findRenderObject() as _RenderRow?;

  double _partOf(String id) {
    final row = _rowOf(id)!;
    final part = _heldPart?.call(_items[id]!.context);
    if (part == null) return 0;
    return row.height - part.localToGlobal(Offset.zero, ancestor: row).dy;
  }

  /// Called in the layout: how much the held item grew below its part.
  double _grownBelowPart() {
    final held = _held;
    if (held == null || _rowOf(held.$1) == null) return 0;
    final now = _partOf(held.$1);
    _held = (held.$1, now);
    _glide?.move(now - held.$2);
    return now - held.$2;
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
          _glideTo(0, duration, _Goal.newest);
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
    _glideTo(position.maxScrollExtent, duration, _Goal.oldest, onArrived: end);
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
    // Fast presses add up.
    final from = switch (_glide) {
      _Glide(goal: _Goal.place, :final to) => to,
      _ => position.pixels,
    };
    final to = (from + distance).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final duration = AppTheme.of(context).duration(AppDurations.base);
    if (duration == Duration.zero) return position.jumpTo(to);
    _glideTo(to, duration, _Goal.place);
  }

  /// Like [ScrollPosition.animateTo], but a hold can move the whole way.
  void _glideTo(
    double to,
    Duration duration,
    _Goal goal, {
    VoidCallback? onArrived,
  }) {
    final position = _scroll.position as _Position;
    if ((to - position.pixels).abs() < 0.01) {
      position.jumpTo(to);
      onArrived?.call();
      return;
    }
    late final _Glide glide;
    glide = _Glide(
      position,
      vsync: position.context.vsync,
      from: position.pixels,
      to: to,
      duration: duration,
      goal: goal,
      onEnd: ({required isArrived}) {
        if (_glide == glide) _glide = null;
        if (isArrived && mounted && !position.isScrollingNotifier.value) {
          onArrived?.call();
          // After a hold the way there was only an estimate.
          if (goal == _Goal.newest && glide.isMoved) _toNewest();
        }
      },
    );
    position.beginActivity(glide);
    _glide = glide;
  }

  /// The wheel turns while too few items are left around the held one: they go
  /// to the lower edge. False if there is nothing to do.
  bool _comeBack() {
    final position = _scroll.position;
    if (!position.outOfRange) return false;
    if (_glide?.goal == _Goal.edge) return true;
    if (!_isApart) return false;
    _isApart = false;
    final to = position.pixels.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final duration = AppTheme.of(context).duration(AppDurations.base);
    if (duration == Duration.zero) {
      position.jumpTo(to);
    } else {
      _glideTo(to, duration, _Goal.edge);
    }
    return true;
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

  void _reveal(BuildContext part) {
    final box = part.findRenderObject();
    final view = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || view is! RenderBox) return;
    final place = box.localToGlobal(Offset.zero, ancestor: view) & box.size;
    final top = widget.topPadding + 12;
    final bottom = view.size.height - widget.bottomPadding - 12;
    if (place.top < top) {
      _scrollBy(top - place.top);
    } else if (place.bottom > bottom) {
      _scrollBy(-math.min(place.bottom - bottom, place.top - top));
    }
  }

  void _onItemFocus(String id, bool hasFocus) {
    if (hasFocus ? _focused == id : _focused != id) return;
    _focused = hasFocus ? id : null;
    widget.onFocus?.call(_focused);
  }

  bool _onMetrics(ScrollMetrics metrics) {
    _lookLater();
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
    _glide?.stayWithin(metrics);
    return false;
  }

  Widget _item(BuildContext context, int index) {
    final id = widget.ids[index];
    return _Item(
      key: ValueKey(id),
      id: id,
      view: this,
      glow: id == _glowing ? _shows : null,
      child: Builder(builder: (context) => widget.itemBuilder(context, index)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppTheme.of(context).duration(AppDurations.base);
    return LayoutBuilder(
      builder: (context, box) => TweenAnimationBuilder(
        tween: Tween<double>(end: _makesRoom ? _noticeHeight : 0),
        duration: duration,
        curve: Curves.easeOutCubic,
        builder: (context, room, _) =>
            _build(context, math.max(1, box.maxHeight), room),
      ),
    );
  }

  Widget _build(BuildContext context, double height, double room) {
    _lookLater();
    final theme = AppTheme.of(context);
    final bottom = widget.bottomPadding + room;
    return Stack(
      fit: StackFit.expand,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) => _onMetrics(n.metrics),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is ScrollStartNotification && n.dragDetails != null) {
                _isApart = false;
              }
              return n is ScrollUpdateNotification && _onMetrics(n.metrics);
            },
            child: Semantics(
              explicitChildNodes: true,
              child: Opacity(
                opacity: _isPlaced ? 1 : 0,
                child: AppKeyboardHandle(
                  child: CustomScrollView(
                    controller: _scroll,
                    reverse: true,
                    center: _center,
                    // The fixed point lies above the floating field.
                    anchor: (bottom / height).clamp(0, 1),
                    physics: _FollowNewest(
                      isPlacing: () => _isPlacing,
                      isHolding: () => _isHolding,
                      isApart: () => _isApart,
                      grownBelowPart: _grownBelowPart,
                    ),
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: bottom)),
                      // Laid out away from the fixed point, so the order is
                      // the other way round.
                      SliverList.builder(
                        key: ValueKey(_center),
                        itemCount: _newer,
                        itemBuilder: (context, i) =>
                            _item(context, _newer - 1 - i),
                      ),
                      SliverList.builder(
                        key: _center,
                        itemCount: widget.ids.length - _newer,
                        itemBuilder: (context, i) => _item(context, _newer + i),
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
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: widget.bottomPadding - 4,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSwitcher(
                duration: theme.duration(AppDurations.base),
                child: _isAway
                    ? _ToNewest(
                        label: widget.toNewestLabel(_arrived),
                        showsLabel: _arrived > 0,
                        onPressed: _toNewest,
                      )
                    : const SizedBox(),
              ),
              AnimatedSwitcher(
                duration: theme.duration(AppDurations.base),
                child: widget.notice == null
                    ? const SizedBox()
                    : Padding(
                        padding: EdgeInsets.only(top: _isAway ? 8 : 0),
                        child: AppMeasured(
                          // The one before may still be fading out.
                          key: ValueKey(widget.notice!.key),
                          onHeight: (height) {
                            if (widget.notice == null) return;
                            setState(() => _noticeHeight = height + 8);
                          },
                          child: widget.notice!,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Says whether [child] can be seen in the [AppTimelineView] around it. The view
/// keeps items somewhat beyond its edges, so being built says nothing. Outside of
/// one, such as in a menu, it always counts as seen.
class AppSight extends StatefulWidget {
  const AppSight({super.key, required this.onChanged, required this.child});

  /// Called after a frame, at first only if it is seen.
  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<AppSight> createState() => _AppSightState();
}

class _AppSightState extends State<AppSight> {
  late final _view = context.findAncestorStateOfType<_AppTimelineViewState>();
  bool _isSeen = false;

  @override
  void initState() {
    super.initState();
    _view?._sights.add(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  void _look() {
    if (!mounted) return;
    final isSeen =
        _view?._sees(context.findRenderObject()! as RenderBox) ?? true;
    if (isSeen == _isSeen) return;
    _isSeen = isSeen;
    widget.onChanged(isSeen);
  }

  @override
  void dispose() {
    _view?._sights.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
    required this.glow,
    required this.child,
  });

  final String id;
  final _AppTimelineViewState view;

  /// Another number lets it glow again.
  final int? glow;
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
  void activate() {
    super.activate();
    widget.view._items[widget.id] = this;
  }

  @override
  void deactivate() {
    final items = widget.view._items;
    if (items[widget.id] == this) items.remove(widget.id);
    super.deactivate();
  }

  @override
  void dispose() {
    if (_hasFocus && widget.view.mounted) {
      // The view may not change while its items go.
      scheduleMicrotask(() {
        final view = widget.view;
        if (view.mounted && !view._regainsFocus) {
          view._onItemFocus(widget.id, false);
        }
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
        event.logicalKey == LogicalKeyboardKey.space ||
        event.logicalKey == LogicalKeyboardKey.contextMenu) {
      view.widget.onActivate?.call(widget.id, context);
      return KeyEventResult.handled;
    }
    final down = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (down != 0 &&
        !HardwareKeyboard.instance.isAltPressed &&
        (view.widget.onUpDown?.call(widget.id, down) ?? false)) {
      return KeyEventResult.handled;
    }
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (by != 0 && !HardwareKeyboard.instance.isAltPressed) {
      final moves = view.widget.onSideways?.call(
        widget.id,
        Directionality.of(context) == TextDirection.ltr ? by : -by,
      );
      if (moves ?? false) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => _Row(
    child: Focus(
      focusNode: _node,
      // The bubble says it itself, together with its text.
      includeSemantics: false,
      onFocusChange: _onFocus,
      onKeyEvent: _onKey,
      child: _ItemFocus(
        hasFocus: _hasFocus,
        child: widget.glow == null
            ? widget.child
            : _Glow(key: ValueKey(widget.glow), child: widget.child),
      ),
    ),
  );
}

class _Row extends SingleChildRenderObjectWidget {
  const _Row({required super.child});

  @override
  _RenderRow createRenderObject(BuildContext context) => _RenderRow();
}

/// Remembers its height, because the size of a render object may not be read
/// from outside during the layout.
class _RenderRow extends RenderProxyBox {
  double height = 0;

  @override
  void performLayout() {
    super.performLayout();
    height = size.height;
  }
}

/// Shows which item was looked for.
class _Glow extends StatelessWidget {
  const _Glow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = theme.colors.fill;
    return TweenAnimationBuilder(
      tween: Tween<double>(begin: 1, end: 0),
      // Also with reduced motion: it only fades.
      duration: AppDurations.glow,
      curve: const Interval(0.4, 1, curve: Curves.easeOut),
      builder: (context, value, child) => DecoratedBox(
        decoration: BoxDecoration(
          color: color.withValues(alpha: color.a * value),
        ),
        child: child,
      ),
      child: child,
    );
  }
}

class _ItemFocus extends InheritedWidget {
  const _ItemFocus({required this.hasFocus, required super.child});

  final bool hasFocus;

  @override
  bool updateShouldNotify(_ItemFocus old) => hasFocus != old.hasFocus;
}

/// Where an animation goes: to one of both ends, to a place in between, or back
/// to where the items end.
enum _Goal { newest, oldest, place, edge }

/// An animation of the view whose way can be moved while it runs. The one of
/// Flutter goes on to its old place after a hold.
class _Glide extends ScrollActivity {
  _Glide(
    super.delegate, {
    required TickerProvider vsync,
    required this._from,
    required this._to,
    required Duration duration,
    required this.goal,
    required this._onEnd,
  }) {
    _time = AnimationController(
      vsync: vsync,
      duration: duration,
      animationBehavior: AnimationBehavior.preserve,
    )..addListener(_tick);
    unawaited(_time.forward().whenComplete(_arrive));
  }

  static const _curve = Curves.easeOutCubic;

  final _Goal goal;
  final void Function({required bool isArrived}) _onEnd;
  late final AnimationController _time;
  double _from, _to;
  var isMoved = false;
  var _isOver = false;

  double get to => _to;

  double get _now => _from + (_to - _from) * _curve.transform(_time.value);

  /// The fixed point changed, and with it all places.
  void move(double by) {
    _from += by;
    _to += by;
    isMoved = true;
  }

  /// After a hold there may be less to scroll through, or more until the end.
  void stayWithin(ScrollMetrics metrics) {
    if (!isMoved) return;
    final to = switch (goal) {
      _Goal.newest => metrics.minScrollExtent,
      _Goal.oldest => metrics.maxScrollExtent,
      _ => _to.clamp(metrics.minScrollExtent, metrics.maxScrollExtent),
    };
    final left = 1 - _curve.transform(_time.value);
    if (to == _to || left < 0.001) return;
    // From where it is now, without a jump.
    _from = to - (to - _now) / left;
    _to = to;
  }

  void _tick() {
    if (delegate.setPixels(_now).abs() >= precisionErrorTolerance) {
      delegate.goIdle();
    }
  }

  void _arrive() {
    if (_isOver) return;
    delegate.goBallistic(0);
    _onEnd(isArrived: true);
  }

  @override
  void dispatchOverscrollNotification(
    ScrollMetrics metrics,
    BuildContext context,
    double overscroll,
  ) => OverscrollNotification(
    metrics: metrics,
    context: context,
    overscroll: overscroll,
    velocity: velocity,
  ).dispatch(context);

  @override
  bool get shouldIgnorePointer => true;

  @override
  bool get isScrolling => true;

  @override
  double get velocity {
    const step = 0.001;
    final at = _time.value.clamp(step, 1 - step);
    final slope =
        (_curve.transform(at + step) - _curve.transform(at - step)) /
        (2 * step);
    return (_to - _from) * slope * _time.velocity;
  }

  @override
  void dispose() {
    _isOver = true;
    _time.dispose();
    super.dispose();
    _onEnd(isArrived: false);
  }
}

class _Controller extends ScrollController {
  _Controller({required this.comesBack, required this.toOldest});

  final ValueGetter<bool> comesBack;
  final ValueGetter<double?> toOldest;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _Position(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    comesBack: comesBack,
    toOldest: toOldest,
  );
}

class _Position extends ScrollPositionWithSingleContext {
  _Position({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required this.comesBack,
    required this.toOldest,
  });

  final ValueGetter<bool> comesBack;
  final ValueGetter<double?> toOldest;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) =>
      super.applyContentDimensions(minScrollExtent, switch (toOldest()) {
        final end? when end < maxScrollExtent => math.max(minScrollExtent, end),
        _ => maxScrollExtent,
      });

  /// The wheel.
  @override
  void pointerScroll(double delta) {
    if (delta != 0 && comesBack()) return;
    super.pointerScroll(delta);
  }
}

/// Stays at the newest message if it was there before the content changed, and
/// below the finger while the space changes.
class _FollowNewest extends ScrollPhysics {
  const _FollowNewest({
    required this.isPlacing,
    required this.isHolding,
    required this.isApart,
    required this.grownBelowPart,
    super.parent,
  });

  /// While the view goes to another message on purpose.
  final ValueGetter<bool> isPlacing;

  /// While items go or come around a message that stays, and afterwards if they
  /// do not fill the view.
  final ValueGetter<bool> isHolding, isApart;
  final ValueGetter<double> grownBelowPart;

  @override
  _FollowNewest applyTo(ScrollPhysics? ancestor) => _FollowNewest(
    isPlacing: isPlacing,
    isHolding: isHolding,
    isApart: isApart,
    grownBelowPart: grownBelowPart,
    parent: buildParent(ancestor),
  );

  /// Flutter begins a fling anew whenever the length of the list changes, here
  /// almost in every frame. The way it slows down on macOS begins anew too, so
  /// the fling would go another way after each change. The one of iOS does not.
  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    // The held message would be pulled to where the items end.
    if ((isHolding() || isApart()) && position.outOfRange) return null;
    final parent = this.parent;
    return parent is BouncingScrollPhysics
        ? BouncingScrollPhysics(parent: parent.parent)
              .createBallisticSimulation(position, velocity)
        : super.createBallisticSimulation(position, velocity);
  }

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (isPlacing()) return newPosition.pixels;
    if (isHolding()) return newPosition.pixels + grownBelowPart();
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
