// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../layers/app_glass.dart';
import '../layers/app_toast.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import '../touch/app_swipe.dart';
import '../window/app_window_frame.dart';

/// Opens an [AppViewer] above everything else, on the layer of the dialogs.
Future<void> showAppViewer(
  BuildContext context, {
  required WidgetBuilder builder,
}) => Navigator.of(context).push(
  _ViewerRoute(
    theme: AppTheme.of(context),
    themes: InheritedTheme.capture(
      from: context,
      to: Navigator.of(context).context,
    ),
    builder: builder,
  ),
);

class _ViewerRoute extends PopupRoute<void> {
  _ViewerRoute({
    required this.theme,
    required this.themes,
    required this.builder,
  });

  final AppThemeData theme;
  final CapturedThemes themes;
  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration =>
      theme.reduceMotion ? AppDurations.fast : AppDurations.base;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => themes.wrap(Builder(builder: builder));
}

/// One of the pictures of an [AppViewer].
@immutable
final class AppViewerPicture {
  const AppViewerPicture({
    required this.id,
    required this.pixels,
    required this.builder,
  });

  /// Stays the same as long as it is the same picture.
  final String id;

  /// Null if nobody said it.
  final Size? pixels;

  /// Fills the room it gets.
  final WidgetBuilder builder;

  /// Such as a picture of a whole page. It begins at its top, wide enough to
  /// be read.
  bool get isTall => pixels != null && pixels!.height > pixels!.width * 2.2;
}

/// What can be done with the picture that is shown.
@immutable
final class AppViewerAction {
  const AppViewerAction(
    this.icon,
    this.label,
    this.onPressed, {
    this.shortcut = const [],
  });

  final AppIconData icon;
  final String label;
  final List<String> shortcut;
  final VoidCallback? onPressed;
}

/// Zooms and closes an [AppViewer] from outside.
class AppViewerController {
  _AppViewerState? _view;

  void zoomIn() => _view?._zoomBy(1.6);
  void zoomOut() => _view?._zoomBy(1 / 1.6);

  /// Back to the size it began with.
  void zoomToFit() => _view?._zoomToFit();

  /// One picture further, with its movement. -1 is the older one.
  void move(int by) => _view?._turn(by);
}

/// One picture in large, which grew out of its place and goes back into it.
///
/// Two fingers, the wheel, or a double click zoom. A swipe to the side turns
/// the page, and one down or up puts the picture back. Every gesture can be
/// caught again while it still moves.
class AppViewer extends StatefulWidget {
  const AppViewer({
    super.key,
    required this.current,
    this.older,
    this.newer,
    required this.onMove,
    required this.placeOf,
    required this.controller,
    required this.title,
    this.subtitle,
    this.caption,
    this.warning,
    this.status,
    this.notice,
    this.actions = const [],
    this.closeLabel = '',
    this.olderLabel = '',
    this.newerLabel = '',
    this.onSpace,
    this.keys = const {},
    this.track,
    this.hidesControls = false,
  });

  final AppViewerPicture current;
  final AppViewerPicture? older;
  final AppViewerPicture? newer;

  /// Another one is shown now, by -1 or 1. The next build has it as [current].
  final ValueChanged<int> onMove;

  /// Where a picture is on the screen below, or null if it is not there.
  final Rect? Function(String id) placeOf;
  final AppViewerController controller;
  final String title;
  final String? subtitle;
  final String? caption;

  /// What one should know about this picture, in `warning`. A press on it says
  /// more.
  final ({String text, VoidCallback onPressed})? warning;

  /// In the middle, in its own size however large the picture is: how far it
  /// is, or what is wrong.
  final Widget? status;

  /// Said for a moment above the caption, such as an [AppToast].
  final Widget? notice;
  final List<AppViewerAction> actions;
  final String closeLabel;
  final String olderLabel;
  final String newerLabel;

  /// The space bar, for something that moves.
  final VoidCallback? onSpace;

  /// More fixed keys for what is shown, before those of every picture.
  final Map<LogicalKeyboardKey, VoidCallback> keys;

  /// Below the picture, such as an [AppPlayerBar].
  final Widget? track;

  /// Whether the controls go by themselves while nobody moves, as over a film.
  final bool hidesControls;

  @override
  State<AppViewer> createState() => _AppViewerState();
}

/// What the fingers do now.
enum _Hold { undecided, zoom, turn, pan, close }

class _AppViewerState extends State<AppViewer> with TickerProviderStateMixin {
  /// Between two pictures while the page turns.
  static const _gap = 24.0;

  /// Down to here a picture lets itself be made small, before it springs back.
  static const _least = 0.7;

  final _focus = FocusNode();

  /// Moves whatever was let go to its place.
  late final _moving = AnimationController.unbounded(vsync: this)
    ..addListener(_onMoving);

  double _scale = 1;
  Offset _offset = Offset.zero;

  /// The page beside the finger, and the picture on its way out.
  double _turned = 0;
  Offset _pulled = Offset.zero;

  /// Where [_moving] begins and ends.
  ({double scale, Offset offset, double turned, Offset pulled})? _from, _to;
  VoidCallback? _then;

  _Hold _hold = _Hold.undecided;
  double _startScale = 1;
  Offset _startOffset = Offset.zero;
  Offset _startPoint = Offset.zero;
  Offset _doubleTap = Offset.zero;
  bool _isMarked = false;
  bool _showsControls = true;

  /// Runs while the controls wait to go.
  Timer? _lingering;

  Size _screen = Size.zero;
  EdgeInsets _margin = EdgeInsets.zero;

  /// The place on the screen below, and where the picture was when it began to
  /// go back.
  Rect? _place;
  Rect? _leaving;
  Animation<double>? _flight;
  bool _hasBegun = false;

  @override
  void initState() {
    super.initState();
    widget.controller._view = this;
    _place = widget.placeOf(widget.current.id);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final flight = ModalRoute.of(context)?.animation;
    if (flight != _flight) {
      _flight?.removeStatusListener(_onFlight);
      _flight = flight?..addStatusListener(_onFlight);
    }
    final size = MediaQuery.sizeOf(context);
    final isWide = size.width > 700;
    _margin = isWide
        ? const EdgeInsets.fromLTRB(84, 76, 84, 76)
        : EdgeInsets.zero;
    if (size != _screen) {
      _screen = size;
      _moving.stop();
      _reset();
    }
  }

  @override
  void didUpdateWidget(AppViewer old) {
    super.didUpdateWidget(old);
    if (old.hidesControls != widget.hidesControls) _wake();
    if (old.controller != widget.controller) {
      widget.controller._view = this;
    }
    if (old.current.id != widget.current.id) {
      // Turned by the finger already, or chosen by somebody else.
      _moving.stop();
      _reset();
    }
  }

  @override
  void dispose() {
    if (widget.controller._view == this) widget.controller._view = null;
    _lingering?.cancel();
    _flight?.removeStatusListener(_onFlight);
    _moving.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Somebody is there: the controls come back, and wait again.
  void _wake() {
    _lingering?.cancel();
    if (!_showsControls) {
      // Also called while the viewer is built anew.
      scheduleMicrotask(() {
        if (mounted) setState(() => _showsControls = true);
      });
    }
    if (!widget.hidesControls) return;
    _lingering = Timer(AppDurations.linger, () {
      if (!mounted) return;
      // Nobody loses what the keyboard or a screen reader is at.
      final isAtControls = _focus.hasFocus && !_focus.hasPrimaryFocus;
      if (isAtControls || MediaQuery.accessibleNavigationOf(context)) {
        return _wake();
      }
      setState(() => _showsControls = false);
    });
  }

  bool get _isReduced => AppTheme.of(context).reduceMotion;

  void _onFlight(AnimationStatus status) {
    if (status != AnimationStatus.reverse || _leaving != null) return;
    final rect = _rectOf(widget.current);
    setState(() {
      _leaving = rect;
      _place = widget.placeOf(widget.current.id);
      // It may have scrolled away while another one was looked at.
      if (_place case final place?
          when !place.overlaps(Offset.zero & _screen)) {
        _place = null;
      }
    });
  }

  void _reset() {
    _turned = 0;
    _pulled = Offset.zero;
    _scale = _initial(widget.current);
    _offset = _initialOffset(widget.current, _scale);
  }

  // Sizes and places.

  Size _fit(AppViewerPicture picture) {
    final room = _margin.deflateSize(_screen);
    final pixels = picture.pixels ?? const Size(4, 3) * 1000;
    if (pixels.isEmpty || room.isEmpty) return room;
    final scale = math.min(
      // A tiny one is not blown up to the whole screen.
      2.0,
      math.min(room.width / pixels.width, room.height / pixels.height),
    );
    return pixels * scale;
  }

  double _initial(AppViewerPicture picture) {
    if (!picture.isTall) return 1;
    final width = _fit(picture).width;
    final room = math.min(_margin.deflateSize(_screen).width, 760.0);
    final wanted = math.min(room, picture.pixels!.width);
    return width <= 0 ? 1 : math.max(1, wanted / width);
  }

  Offset _initialOffset(AppViewerPicture picture, double scale) {
    if (scale == 1) return Offset.zero;
    // It begins at its top.
    return _clamp(picture, Offset(0, _fit(picture).height * scale), scale);
  }

  double get _most {
    final pixels = widget.current.pixels;
    final width = _fit(widget.current).width;
    return math.max(
      4,
      pixels == null || width <= 0 ? 4 : 2 * pixels.width / width,
    );
  }

  /// How far the picture can be moved before its edge comes into view.
  Offset _reach(AppViewerPicture picture, double scale) {
    final size = _fit(picture) * scale;
    return Offset(
      math.max(0, (size.width - _screen.width) / 2),
      math.max(0, (size.height - _screen.height) / 2),
    );
  }

  Offset _clamp(AppViewerPicture picture, Offset offset, double scale) {
    final reach = _reach(picture, scale);
    return Offset(
      offset.dx.clamp(-reach.dx, reach.dx),
      offset.dy.clamp(-reach.dy, reach.dy),
    );
  }

  Rect _rectOf(AppViewerPicture picture, {int side = 0}) {
    final isCurrent = side == 0;
    final scale = isCurrent ? _scale : _initial(picture);
    final offset = isCurrent
        ? _offset + _pulled
        : _initialOffset(picture, scale);
    // What is pulled out of the way gets smaller, as if it was picked up.
    final away = isCurrent ? _away : 0.0;
    final size = _fit(picture) * scale * (1 - 0.25 * away);
    return Rect.fromCenter(
      center:
          _screen.center(Offset.zero) +
          offset +
          Offset(_turned + side * (_screen.width + _gap), 0),
      width: size.width,
      height: size.height,
    );
  }

  /// From 0 to 1, how far the picture is pulled out of the way.
  double get _away => _screen.height <= 0
      ? 0
      : (_pulled.dy.abs() / (_screen.height * 0.6)).clamp(0, 1);

  // Movement after a finger.

  void _onMoving() {
    final from = _from;
    final to = _to;
    if (from == null || to == null) return;
    final t = _moving.value;
    setState(() {
      _scale = from.scale + (to.scale - from.scale) * t;
      _offset = Offset.lerp(from.offset, to.offset, t)!;
      _turned = from.turned + (to.turned - from.turned) * t;
      _pulled = Offset.lerp(from.pulled, to.pulled, t)!;
    });
  }

  /// [velocity] is in shares of the way per second.
  void _moveTo({
    double? scale,
    Offset? offset,
    double turned = 0,
    double velocity = 0,
    VoidCallback? then,
  }) {
    _from = (scale: _scale, offset: _offset, turned: _turned, pulled: _pulled);
    final end = _to = (
      scale: scale ?? _scale,
      offset: offset ?? _offset,
      turned: turned,
      pulled: Offset.zero,
    );
    _then = then;
    if (_isReduced) {
      _moving.stop();
      setState(() {
        _scale = end.scale;
        _offset = end.offset;
        _turned = 0;
        _pulled = Offset.zero;
      });
      return _finish();
    }
    _moving.value = 0;
    unawaited(
      _moving
          .animateWith(
            swipeSpring(from: 0, to: 1, velocity: velocity, extent: 400),
          )
          .then((_) => _finish()),
    );
  }

  void _finish() {
    final then = _then;
    _then = null;
    then?.call();
  }

  /// Whoever turns quickly does not wait for the page before.
  void _hurry() {
    if (!_moving.isAnimating) return;
    _moving.stop();
    final end = _to;
    if (end == null) return;
    _scale = end.scale;
    _offset = end.offset;
    _finish();
  }

  void _turn(int by, {double velocity = 0}) {
    if (_leaving != null) return;
    if (velocity == 0) _hurry();
    final next = by < 0 ? widget.older : widget.newer;
    if (next == null) return _moveTo();
    final way = _screen.width + _gap;
    _moveTo(
      turned: -by * way,
      velocity: velocity.abs() / way,
      then: () {
        if (mounted) widget.onMove(by);
      },
    );
  }

  void _zoomTo(double scale, Offset point) {
    final next = scale.clamp(1.0, _most);
    _moveTo(
      scale: next,
      offset: _clamp(widget.current, _around(point, next), next),
    );
  }

  /// The offset with which [point] stays where it is.
  Offset _around(Offset point, double scale) {
    final focus = point - _screen.center(Offset.zero);
    return focus - (focus - _offset) * (scale / _scale);
  }

  void _zoomBy(double factor) =>
      _zoomTo(_scale * factor, _screen.center(Offset.zero));

  void _zoomToFit() {
    final scale = _initial(widget.current);
    // From there the whole of a long one.
    final next = (_scale - scale).abs() < 0.01 ? 1.0 : scale;
    _moveTo(scale: next, offset: _initialOffset(widget.current, next));
  }

  // Gestures.

  void _onStart(ScaleStartDetails details) {
    if (_leaving != null) return;
    // A page that turns is there at once, everything else is caught.
    _then == null ? _moving.stop() : _hurry();
    _hold = _Hold.undecided;
    _startScale = _scale;
    _startOffset = _offset;
    _startPoint = details.localFocalPoint;
    _isMarked = false;
  }

  void _onUpdate(ScaleUpdateDetails details) {
    if (_leaving != null) return;
    final moved = details.localFocalPoint - _startPoint;
    final isPinch = (details.scale - 1).abs() > 0.02;
    if (_hold == _Hold.undecided || isPinch && _hold != _Hold.zoom) {
      if (isPinch) {
        _hold = _Hold.zoom;
        _startScale = _scale / details.scale;
        _startOffset = _offset;
        _startPoint = details.localFocalPoint;
        _turned = 0;
        _pulled = Offset.zero;
      } else if (moved.distance < 6) {
        return;
      } else {
        final reach = _reach(widget.current, _scale);
        if (moved.dx.abs() > moved.dy.abs()) {
          final isAtEdge = moved.dx > 0
              ? _offset.dx >= reach.dx - 0.5
              : _offset.dx <= -reach.dx + 0.5;
          _hold = isAtEdge ? _Hold.turn : _Hold.pan;
        } else {
          final isAtEdge = moved.dy > 0
              ? _offset.dy >= reach.dy - 0.5
              : reach.dy == 0;
          _hold = isAtEdge ? _Hold.close : _Hold.pan;
        }
      }
    }
    setState(() {
      switch (_hold) {
        case _Hold.undecided:
          break;
        case _Hold.zoom:
          final next = (_startScale * details.scale).clamp(_least, _most * 1.2);
          _offset = _around(_startPoint, next) + details.focalPointDelta;
          _startPoint = details.localFocalPoint;
          _scale = next;
        case _Hold.pan:
          _offset = _clamp(widget.current, _startOffset + moved, _scale);
        case _Hold.turn:
          final next = moved.dx > 0 ? widget.older : widget.newer;
          // At the end it gives way only a little.
          _turned = next == null ? moved.dx * 0.25 : moved.dx;
        case _Hold.close:
          _pulled = moved;
          if (!_isMarked && _away > 0.25) {
            _isMarked = true;
            AppHaptics.of(context).mark();
          }
      }
    });
  }

  void _onEnd(ScaleEndDetails details) {
    if (_leaving != null) return;
    final velocity = details.velocity.pixelsPerSecond;
    switch (_hold) {
      case _Hold.undecided:
        break;
      case _Hold.zoom:
        final next = _scale.clamp(1.0, _most);
        _moveTo(
          scale: next,
          offset: _clamp(widget.current, _around(_startPoint, next), next),
        );
      case _Hold.pan:
        final to = _clamp(
          widget.current,
          _offset + velocity * AppSprings.soft.response,
          _scale,
        );
        _moveTo(offset: to);
      case _Hold.turn:
        final way = _screen.width + _gap;
        final by = _turned > 0 ? -1 : 1;
        final next = by < 0 ? widget.older : widget.newer;
        final speed = velocity.dx * -by / way;
        next != null && swipeCounts(_turned.abs() / way, speed)
            ? _turn(by, velocity: math.max(1, velocity.dx.abs()))
            : _moveTo();
      case _Hold.close:
        final speed = velocity.dy * _pulled.dy.sign / _screen.height;
        _away > 0.25 || swipeCounts(_away, speed) ? _close() : _moveTo();
    }
    _hold = _Hold.undecided;
  }

  void _close() => Navigator.pop(context);

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _leaving != null) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (event) {
      final by = math.exp(-(event as PointerScrollEvent).scrollDelta.dy / 400);
      final next = (_scale * by).clamp(1.0, _most);
      _moving.stop();
      setState(() {
        _offset = _clamp(
          widget.current,
          _around(event.localPosition, next),
          next,
        );
        _scale = next;
      });
    });
  }

  void _onTap(TapUpDetails details) {
    if (details.kind != PointerDeviceKind.mouse) {
      if (!_showsControls) return _wake();
      _lingering?.cancel();
      return setState(() => _showsControls = false);
    }
    // As beside a dialog.
    if (!_rectOf(widget.current).contains(details.localPosition)) _close();
  }

  void _onDoubleTap() {
    final isLarge = _scale > _initial(widget.current) + 0.01;
    isLarge ? _zoomToFit() : _zoomTo(_scale * 2.5, _doubleTap);
  }

  /// Fixed keys, because they mean something only here. The registry has the
  /// same commands with modifiers.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (widget.hidesControls) _wake();
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final reach = _reach(widget.current, _scale);
    final step = _screen.shortestSide / 3;
    // Where it is going to be, for somebody who presses quickly.
    final at = (_moving.isAnimating ? _to?.offset : null)?.dx ?? _offset.dx;
    void pan(double dx, double dy) => _moveTo(
      offset: _clamp(widget.current, _offset + Offset(dx, dy), _scale),
    );
    if (widget.keys[event.logicalKey] case final action?) {
      action();
      return KeyEventResult.handled;
    }
    final action = switch (event.logicalKey) {
      LogicalKeyboardKey.escape => _close,
      // At its edge the next one comes, as for a finger.
      LogicalKeyboardKey.arrowLeft =>
        () => at < reach.dx - 0.5 ? pan(step, 0) : _turn(-1),
      LogicalKeyboardKey.arrowRight =>
        () => at > -reach.dx + 0.5 ? pan(-step, 0) : _turn(1),
      LogicalKeyboardKey.arrowUp => () => pan(0, step),
      LogicalKeyboardKey.arrowDown => () => pan(0, -step),
      LogicalKeyboardKey.pageUp => () => _turn(-1),
      LogicalKeyboardKey.pageDown => () => _turn(1),
      LogicalKeyboardKey.add ||
      LogicalKeyboardKey.equal ||
      LogicalKeyboardKey.numpadAdd => () => _zoomBy(1.6),
      LogicalKeyboardKey.minus ||
      LogicalKeyboardKey.numpadSubtract => () => _zoomBy(1 / 1.6),
      LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0 => _zoomToFit,
      // Only here, because a button takes it for itself.
      LogicalKeyboardKey.space when node.hasPrimaryFocus => widget.onSpace,
      _ => null,
    };
    if (action == null) return KeyEventResult.ignored;
    action();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final flight = _flight ?? kAlwaysCompleteAnimation;
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: widget.title,
      onDismiss: _close,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _onKey,
        child: AnimatedBuilder(
          animation: flight,
          builder: (context, _) => MouseRegion(
            opaque: false,
            cursor: _showsControls
                ? MouseCursor.defer
                : SystemMouseCursors.none,
            onHover: widget.hidesControls ? (_) => _wake() : null,
            child: _stage(context, flight),
          ),
        ),
      ),
    );
  }

  Widget _stage(BuildContext context, Animation<double> flight) {
    final theme = AppTheme.of(context);
    final t = Curves.easeOutCubic.transform(flight.value);
    if (flight.isCompleted) _hasBegun = true;
    // Its own picture is on the ground at once, and nothing else yet.
    final isFlying = !flight.isCompleted;
    final shows = _showsControls && _away == 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Shows a little of the chat while the picture is pulled away.
        ColoredBox(
          color: theme.colors.window.withValues(alpha: t * (1 - 0.7 * _away)),
        ),
        Listener(
          onPointerSignal: _onSignal,
          onPointerDown: widget.hidesControls && _showsControls
              ? (_) => _wake()
              : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onScaleStart: _onStart,
            onScaleUpdate: _onUpdate,
            onScaleEnd: _onEnd,
            onTapUp: _onTap,
            onDoubleTapDown: (details) => _doubleTap = details.localPosition,
            onDoubleTap: _onDoubleTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final (side, picture) in [
                  (-1, widget.older),
                  (0, widget.current),
                  (1, widget.newer),
                ])
                  if (picture != null && (side == 0 || _hasBegun))
                    _picture(theme, picture, side, t, isFlying: isFlying),
                // Inside, so that a finger that begins on it still turns the
                // page. A press beside its button means nothing.
                if (widget.status case final status?
                    when !isFlying && _away == 0)
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: GestureDetector(
                        excludeFromSemantics: true,
                        onTap: () {},
                        child: status,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        IgnorePointer(
          ignoring: !shows || _leaving != null,
          child: ExcludeFocus(
            excluding: !shows,
            child: AnimatedOpacity(
              opacity: shows ? 1 : 0,
              duration: theme.duration(AppDurations.fast),
              child: Listener(
                // Whoever holds something there is not done.
                onPointerDown: widget.hidesControls ? (_) => _wake() : null,
                onPointerMove: widget.hidesControls ? (_) => _wake() : null,
                child: Opacity(opacity: t, child: _controls(theme)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _picture(
    AppThemeData theme,
    AppViewerPicture picture,
    int side,
    double t, {
    required bool isFlying,
  }) {
    final isCurrent = side == 0;
    var rect = isCurrent && _leaving != null
        ? _leaving!
        : _rectOf(picture, side: side);
    var opacity = 1.0;
    var corner = 0.0;
    if (isFlying && isCurrent) {
      final place = _place;
      if (place == null || theme.reduceMotion) {
        opacity = t;
        if (!theme.reduceMotion) {
          rect = Rect.lerp(rect.deflate(rect.shortestSide * 0.04), rect, t)!;
        }
      } else {
        rect = Rect.lerp(place, rect, t)!;
        corner = theme.radius(AppRadii.l).topLeft.x * (1 - t);
      }
    } else if (isFlying) {
      opacity = _leaving == null ? 1 : 0;
    }
    final fit = _fit(picture);
    return Positioned.fromRect(
      key: ValueKey(picture.id),
      rect: rect,
      child: ExcludeSemantics(
        excluding: !isCurrent,
        child: Opacity(
          opacity: opacity,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(corner),
            // On its way it is cut as in its place.
            child: FittedBox(
              fit: BoxFit.cover,
              alignment: picture.isTall
                  ? Alignment.topCenter
                  : Alignment.center,
              child: SizedBox.fromSize(
                size: fit.isEmpty ? const Size.square(1) : fit,
                child: Builder(builder: picture.builder),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _controls(AppThemeData theme) {
    final media = MediaQuery.of(context);
    final isTouch = isTouchPlatform;
    final colors = theme.colors;
    AppIconButton button(AppViewerAction action) => AppIconButton(
      icon: AppIcon(action.icon),
      label: action.label,
      shortcut: action.shortcut,
      touch: isTouch,
      onPressed: action.onPressed,
    );
    Widget side(AppIconData icon, String label, int by) => Align(
      alignment: by < 0 ? Alignment.centerLeft : Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: AppGlass(
          isSolid: true,
          padding: const EdgeInsets.all(5),
          child: AppIconButton(
            icon: AppIcon(icon),
            label: label,
            onPressed: () => _turn(by),
          ),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned(
          top: 0,
          left: media.padding.left,
          right: media.padding.right,
          child: AppWindowRow(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                AppGlass(
                  isSolid: true,
                  padding: const EdgeInsets.all(3),
                  child: AppIconButton(
                    icon: AppIcon(AppIcons.close),
                    label: widget.closeLabel,
                    touch: isTouch,
                    onPressed: _close,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: AppGlass(
                      isSolid: true,
                      radius: AppRadii.xl,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 5,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(
                              AppTextSizes.small,
                              weight: FontWeight.w600,
                            ),
                          ),
                          if (widget.subtitle case final text?)
                            Text(
                              text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.text(
                                AppTextSizes.caption,
                                color: colors.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (!isTouch && widget.actions.isNotEmpty)
                  AppGlass(
                    isSolid: true,
                    padding: const EdgeInsets.all(5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [for (final a in widget.actions) button(a)],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (!isTouch && widget.older != null)
          side(AppIcons.back, widget.olderLabel, -1),
        if (!isTouch && widget.newer != null)
          side(AppIcons.chevron, widget.newerLabel, 1),
        Positioned(
          left: media.padding.left + 14,
          right: media.padding.right + 14,
          bottom: media.padding.bottom + 14,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.notice case final notice?) ...[
                notice,
                const SizedBox(height: 10),
              ],
              if (widget.warning case (:final text, :final onPressed)) ...[
                AppGlass(
                  isSolid: true,
                  radius: AppRadii.xl,
                  child: AppPressable(
                    onPressed: onPressed,
                    minSize: isTouch ? AppControlSizes.touch : 0,
                    builder: (context, state) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(
                            AppIcons.warning,
                            size: AppTextSizes.title,
                            color: colors.warning,
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              text,
                              style: theme
                                  .text(
                                    AppTextSizes.small,
                                    weight: FontWeight.w600,
                                    color: colors.warning,
                                  )
                                  .copyWith(
                                    decoration: TextDecoration.underline,
                                    decorationColor: colors.warning,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (widget.caption case final text? when text.isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 560,
                    // Long ones scroll and leave the picture free.
                    maxHeight: _screen.height * 0.28,
                  ),
                  child: AppGlass(
                    isSolid: true,
                    radius: AppRadii.xl,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Text(text, style: theme.text(AppTextSizes.body)),
                    ),
                  ),
                ),
              if (widget.track case final track?) ...[
                const SizedBox(height: 10),
                track,
              ],
              if (isTouch && widget.actions.isNotEmpty) ...[
                const SizedBox(height: 10),
                // Below the thumb.
                AppGlass(
                  isSolid: true,
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (i, a) in widget.actions.indexed) ...[
                        if (i > 0) const SizedBox(width: 10),
                        button(a),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
