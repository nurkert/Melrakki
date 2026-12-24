// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import '../touch/app_swipe.dart';

/// Pages that lie on each other, and the way back from the upper to the lower
/// one: the one place where the app knows how to go back.
///
/// The way back is a swipe from the leading edge, two fingers on a trackpad,
/// the preview of Android, Esc, a screen reader's gesture, `Navigator.maybePop`
/// and every button that calls [backOf]. All of them end in [onBack].
///
/// Lower pages stay as they are, with everything typed in them.
class AppPageStack extends StatefulWidget {
  const AppPageStack({
    super.key,
    required this.pages,
    required this.onBack,
    this.onBackInside,
    this.ground,
    this.wraps = false,
  }) : assert(pages.length > 0);

  /// The lowest first, each with a key of its own.
  final List<Widget> pages;

  /// Takes the uppermost page away. Null while that is not possible, such as
  /// during work that cannot be stopped.
  final VoidCallback? onBack;

  /// Puts away what lies on the uppermost page, such as a search in it. While
  /// it is there, one step back does only that. A swipe still takes the whole
  /// page, because it is the page that follows the finger.
  final VoidCallback? onBackInside;

  /// Behind every page. The colour of the window if null.
  final Color? ground;

  /// As high as the page that is shown instead of filling the space.
  final bool wraps;

  /// Goes back from the page around [context]. Null if there is no way back
  /// now.
  static VoidCallback? backOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PageScope>()?.back;

  @override
  State<AppPageStack> createState() => _AppPageStackState();
}

/// One page with its place: 0 is on the screen, 1 is beyond the edge.
class _Layer {
  _Layer(this.page, TickerProvider vsync, void Function(_Layer) onMove)
    : place = AnimationController.unbounded(vsync: vsync),
      fade = AnimationController(
        vsync: vsync,
        value: 1,
        duration: AppDurations.fast,
        // This is what remains with reduced motion.
        animationBehavior: AnimationBehavior.preserve,
      ) {
    place.addListener(() => onMove(this));
  }

  Widget page;
  final AnimationController place;

  /// Only with reduced motion.
  final AnimationController fade;
  final scope = FocusScopeNode();

  /// What had the keyboard when another page came above.
  FocusNode? lastFocus;

  /// No longer one of the pages, but still to be seen.
  bool isGoing = false;

  /// Moves beyond the edge.
  bool isLeaving = false;

  /// Moves because of a finger, which can take hold of it again.
  bool isLoose = false;

  double get shift => place.value.clamp(0, 1);

  /// How much it hides of what is below.
  double get cover => (1 - shift) * fade.value;

  bool get isMoving => place.isAnimating || fade.isAnimating;

  /// A finger let it go towards the edge. The step back is still to come.
  bool get isOnWayOut => isLoose && isLeaving && !isGoing;

  void stop() {
    place.stop();
    fade.stop();
  }

  void dispose() {
    place.dispose();
    fade.dispose();
    scope.dispose();
  }
}

class _AppPageStackState extends State<AppPageStack>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// A finger begins to go back this close to the edge.
  static const _edge = swipeEdge;

  /// How far the lower page stands aside, as a share of the width.
  static const _aside = 0.3;

  final _swipe = AppSwipeRecognizer();

  /// Also those that are on their way out, in the order in which they lie.
  final _layers = <_Layer>[];

  /// The page on top at the last change, which had the keyboard.
  late _Layer _last;

  /// The page that a finger holds.
  _Layer? _held;
  bool _isMarked = false;
  bool _isTouch = false;

  _Layer get _top => _layers.lastWhere((layer) => !layer.isGoing);
  bool get _canGoBack => _canStep(1);

  /// Whether [steps] steps back are possible one after the other.
  bool _canStep(int steps) =>
      widget.onBack != null &&
      _layers.where((layer) => !layer.isGoing).length > steps;
  bool get _isReduced => AppTheme.of(context).reduceMotion;
  double get _width => (context.findRenderObject()! as RenderBox).size.width;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _swipe
      ..onStart = _onStart
      ..onUpdate = _onUpdate
      ..onEnd = _onEnd
      ..onCancel = _onCancel;
    _layers.addAll(widget.pages.map(_layer));
    _last = _top;
    _moveFocus(restores: false);
  }

  @override
  void didUpdateWidget(AppPageStack old) {
    super.didUpdateWidget(old);
    _update();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _swipe.dispose();
    for (final layer in _layers) {
      layer.dispose();
    }
    super.dispose();
  }

  _Layer _layer(Widget page) {
    assert(page.key != null, 'every page needs a key');
    return _Layer(page, this, _onMove);
  }

  // Pages come and go.

  void _update() {
    final before = _last;
    final known = {for (final layer in _layers) layer.page.key: layer};
    final next = [
      for (final page in widget.pages)
        (known[page.key] ?? _layer(page))..page = page,
    ];
    final top = _last = next.last;
    final isNew = !_layers.contains(top);
    final hidden = _layers.where(_isHidden).toSet();
    final leaving = <_Layer>[];
    for (final (i, layer) in _layers.indexed) {
      if (next.contains(layer)) continue;
      if (hidden.contains(layer) || layer.shift == 1) {
        _disposeLater(layer);
        continue;
      }
      // Stays above what it lay on.
      final below = _layers.take(i).where(next.contains).lastOrNull;
      next.insert(below == null ? 0 : next.indexOf(below) + 1, layer);
      if (layer.isGoing) continue;
      layer.isGoing = true;
      // Below a new page it waits until that covers it.
      if (!isNew || layer.shift > 0) leaving.add(layer);
    }
    _layers
      ..clear()
      ..addAll(next);
    if (_held != top) _held = null;
    leaving.forEach(_leave);
    for (final layer in _layers) {
      if (!layer.isGoing || !widget.pages.contains(layer.page)) continue;
      // Opened again before it was gone.
      layer.isGoing = false;
      _settle(layer, 0, layer.place.velocity);
    }
    if (isNew) _enter(top);
    if (top == before) return;
    // Otherwise its scope would remember, and open the keyboard of a phone.
    before.lastFocus = before.scope.focusedChild?..unfocus();
    _moveFocus(restores: !isNew);
  }

  void _enter(_Layer layer) {
    if (_isReduced) {
      layer.fade.value = 0;
    } else {
      layer.place.value = 1;
    }
    _settle(layer, 0, 0);
  }

  void _leave(_Layer layer) => _settle(layer, 1, layer.place.velocity);

  void _disposeLater(_Layer layer) {
    layer.stop();
    WidgetsBinding.instance.addPostFrameCallback((_) => layer.dispose());
  }

  /// Nothing can be seen of it.
  bool _isHidden(_Layer layer) => _layers
      .skip(_layers.indexOf(layer) + 1)
      .any(
        (above) =>
            !above.isGoing &&
            above != _held &&
            !above.isMoving &&
            above.cover == 1,
      );

  /// The keyboard goes to the page on top, unless somebody asked for it.
  void _moveFocus({required bool restores}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return;
      final top = _top;
      if (top.scope.focusedChild != null) return;
      final last = top.lastFocus;
      // On a phone its keyboard would jump up.
      if (restores && !isTouchPlatform && last?.context != null) {
        last!.requestFocus();
      } else {
        top.scope.requestFocus();
      }
    });
  }

  // Movement.

  /// Moves to [to] and says so when it is there. [velocity] is in widths per
  /// second.
  void _settle(_Layer layer, double to, double velocity) {
    layer
      ..stop()
      ..isLeaving = to == 1;
    if (_isReduced) {
      if (to == 0 && layer.shift > 0) {
        unawaited(
          layer.fade.animateTo(0, duration: AppDurations.fast ~/ 2).then((_) {
            layer.place.value = 0;
            return layer.fade.forward().then((_) => _onArrived(layer));
          }),
        );
      } else {
        unawaited(layer.fade.animateTo(1 - to).then((_) => _onArrived(layer)));
      }
      return;
    }
    // While widgets are built for the first time there is no width yet.
    final box = context.findRenderObject() as RenderBox?;
    unawaited(
      layer.place
          .animateWith(
            swipeSpring(
              from: layer.place.value,
              to: to,
              velocity: velocity,
              extent: box != null && box.hasSize ? box.size.width : 1000,
            ),
          )
          .then((_) => _onArrived(layer)),
    );
  }

  void _onMove(_Layer layer) {
    if (layer.isLoose &&
        !layer.isLeaving &&
        layer.place.isAnimating &&
        looksStill(layer.place.value * _width, layer.place.velocity * _width)) {
      setState(() => layer.isLoose = false);
    }
    // Beyond the edge nobody sees the spring come to rest.
    if (layer.isLeaving &&
        layer.place.isAnimating &&
        layer.place.value > 1 - 1 / _width) {
      layer.stop();
      _onArrived(layer);
    }
  }

  void _onArrived(_Layer layer) {
    if (!mounted || !_layers.contains(layer)) return;
    final hasLeft = layer.isLeaving;
    layer
      ..isLeaving = false
      ..isLoose = false
      ..place.value = hasLeft ? 1 : 0;
    if (hasLeft && !layer.isGoing) return _goBackFrom(layer);
    setState(() {
      _layers.removeWhere((l) {
        final isGone =
            l.isGoing &&
            !widget.pages.contains(l.page) &&
            (l == layer && hasLeft || _isHidden(l));
        if (isGone) _disposeLater(l);
        return isGone;
      });
    });
  }

  /// The step back from a swiped page: once it is out of sight, or earlier if
  /// somebody goes on before that. If it has to stay after all, it returns.
  void _goBackFrom(_Layer layer) {
    if (_canGoBack && layer == _top) {
      setState(() => layer.isGoing = true);
      widget.onBack!();
    }
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !_layers.contains(layer)) return;
        if (!widget.pages.contains(layer.page)) return;
        setState(() {
          layer.isGoing = false;
          if (layer.shift == 1) layer.fade.value = 1;
          _settle(layer, 0, 0);
        });
      })
      ..scheduleFrame();
  }

  /// Whatever comes next, a step or a touch below, finds the swiped page gone,
  /// as people see it. It goes on leaving.
  void _finishStep() {
    if (_canGoBack && _top.isOnWayOut) _goBackFrom(_top);
  }

  /// One step back at once. The page leaves from where it is.
  void _back() {
    final isOnWayOut = _canGoBack && _top.isOnWayOut;
    _finishStep();
    if (!_canGoBack) return;
    // What lay on a page that has gone went with it.
    if (!isOnWayOut) {
      if (widget.onBackInside case final inside?) return inside();
    }
    _held = null;
    widget.onBack!();
  }

  // The finger.

  /// A phone on its side has nothing to touch at its very edge.
  double get _edgeWidth {
    final safe = MediaQuery.paddingOf(context);
    return _edge +
        (Directionality.of(context) == TextDirection.ltr
            ? safe.left
            : safe.right);
  }

  /// How far [event] is from the leading edge.
  double _distance(PointerEvent event) {
    final box = context.findRenderObject()! as RenderBox;
    final x = box.globalToLocal(event.position).dx;
    return Directionality.of(context) == TextDirection.ltr ? x : _width - x;
  }

  /// What a page on its way out uncovers can be used already.
  void _touchBelow(PointerEvent event) {
    if (_top.isOnWayOut && _distance(event) < _top.shift * _width) {
      _finishStep();
    }
  }

  void _onDown(PointerDownEvent event) {
    _touchBelow(event);
    final isFinger = switch (event.kind) {
      PointerDeviceKind.touch ||
      PointerDeviceKind.stylus ||
      PointerDeviceKind.invertedStylus => true,
      _ => false,
    };
    if (!isFinger || !_canGoBack || _held != null) return;
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    final at = _distance(event);
    final top = _top;
    // Only what a finger set in motion can be caught anywhere.
    final catches = top.isMoving && top.isLoose;
    if (catches) {
      if (at < top.shift * _width) return;
    } else {
      final system = MediaQuery.systemGestureInsetsOf(context);
      // Where the edge belongs to the system, that sends the step back.
      if ((isLtr ? system.left : system.right) > 0) return;
      if (at > _edgeWidth) return;
    }
    _isTouch = true;
    _swipe
      ..towards = isLtr ? AxisDirection.right : AxisDirection.left
      ..catches = catches
      ..addPointer(event);
  }

  void _onTrackpad(PointerPanZoomStartEvent event) {
    _touchBelow(event);
    if (!_canGoBack || _held != null) return;
    _isTouch = false;
    _swipe
      ..towards = Directionality.of(context) == TextDirection.ltr
          ? AxisDirection.right
          : AxisDirection.left
      ..catches = false
      ..addPointerPanZoom(event);
  }

  void _onStart() {
    if (!_canGoBack) return;
    setState(() {
      // What still waited below the new page is not where this leads.
      _layers.removeWhere((l) {
        final waits = l.isGoing && !l.isLeaving;
        if (waits) _disposeLater(l);
        return waits;
      });
      _isMarked = false;
      _held = _top
        ..stop()
        ..isLeaving = false
        ..isLoose = true
        ..fade.value = 1;
      _held!.place.value = _held!.shift;
    });
  }

  void _onUpdate(double pixels) =>
      _moveTo((_held?.place.value ?? 0) + pixels / _width);

  void _moveTo(double place) {
    final held = _held;
    if (held == null) return;
    held.place.value = place.clamp(0, 1);
    if (_isTouch && !_isMarked && held.shift > swipeThreshold) {
      _isMarked = true;
      AppHaptics.of(context).mark();
    }
  }

  void _onEnd(double velocity) {
    final held = _held;
    if (held == null) return;
    final speed = velocity / _width;
    _release(isBack: swipeCounts(held.shift, speed), velocity: speed);
  }

  void _onCancel() => _release(isBack: false);

  void _release({required bool isBack, double velocity = 0}) {
    final held = _held;
    if (held == null) return;
    setState(() {
      _held = null;
      _settle(held, isBack && _canGoBack ? 1 : 0, velocity);
    });
  }

  // The preview of Android.

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent || !(ModalRoute.isCurrentOf(context) ?? true)) {
      return false;
    }
    _finishStep();
    // Without a preview the step comes at its end, by [PopScope].
    if (!_canGoBack || widget.onBackInside != null) return false;
    _isTouch = false;
    _onStart();
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      _moveTo(backEvent.progress);

  @override
  void handleCommitBackGesture() => _release(isBack: true);

  @override
  void handleCancelBackGesture() => _onCancel();

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final ground = widget.ground ?? theme.colors.window;
    final top = _top;
    final hasLower = widget.pages.length > 1;
    final moves = Listenable.merge([
      for (final layer in _layers) ...[layer.place, layer.fade],
    ]);
    return PopScope(
      canPop: !hasLower,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Actions(
        actions: {if (hasLower) DismissIntent: _BackAction(_back)},
        child: Listener(
          onPointerDown: _onDown,
          onPointerPanZoomStart: _onTrackpad,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              _Layers(
                fit: widget.wraps ? StackFit.loose : StackFit.expand,
                covers: [for (final layer in _layers) () => layer.cover],
                moves: moves,
                children: [
                  for (final (i, layer) in _layers.indexed)
                    _buildLayer(theme, ground, moves, i, layer, top),
                ],
              ),
              // Above the pages, so that it hears of a finger before what
              // scrolls sideways there. The page still gets every touch.
              if (hasLower)
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: _edgeWidth,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: _onDown,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLayer(
    AppThemeData theme,
    Color ground,
    Listenable moves,
    int i,
    _Layer layer,
    _Layer top,
  ) {
    final isTop = layer == top;
    final isHidden = _isHidden(layer);
    // Below a page that is on its way out, this one is next.
    final isNext =
        top.isLeaving &&
        _canGoBack &&
        layer == _layers.where((l) => l != top && !l.isGoing).lastOrNull;
    final back = isTop && _canGoBack || isNext && _canStep(2) ? _back : null;
    final dismiss = isTop ? back : null;
    final isHandled = isTop && top.isLoose && (top == _held || top.isMoving);
    final content = _PageScope(
      back: back,
      child: Semantics(
        container: dismiss != null,
        explicitChildNodes: dismiss != null,
        onDismiss: dismiss,
        child: ExcludeSemantics(
          excluding: !isTop,
          child: ExcludeFocus(
            excluding: !isTop,
            child: FocusScope(
              node: layer.scope,
              child: IgnorePointer(
                ignoring: isTop ? isHandled : !isNext,
                child: RepaintBoundary(child: layer.page),
              ),
            ),
          ),
        ),
      ),
    );
    final direction = Directionality.of(context);
    // The ground of a low page reaches down as far as the higher one beside
    // it. Whoever wraps the stack cuts it off.
    final deeper = widget.wraps ? -MediaQuery.sizeOf(context).height : 0.0;
    return Offstage(
      key: ValueKey(layer),
      offstage: isHidden,
      child: TickerMode(
        enabled: !isHidden,
        child: AnimatedBuilder(
          animation: moves,
          builder: (context, child) {
            final covered = _layers
                .skip(i + 1)
                .fold(0.0, (most, l) => l.cover > most ? l.cover : most);
            final aside = theme.reduceMotion ? 0 : covered * _aside;
            return FractionalTranslation(
              translation: Offset(
                (layer.shift - aside) *
                    (direction == TextDirection.ltr ? 1 : -1),
                0,
              ),
              child: Opacity(
                opacity: layer.fade.value,
                child: Stack(
                  fit: StackFit.passthrough,
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      bottom: deeper,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: ground,
                          boxShadow: layer.shift > 0
                              ? theme.shadow(theme.colors.dialogShadow)
                              : null,
                        ),
                      ),
                    ),
                    child!,
                    // Steps back while something lies on it.
                    if (covered > 0)
                      Positioned.fill(
                        bottom: deeper,
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: Color.lerp(
                              theme.colors.dialogBackdrop.withValues(alpha: 0),
                              theme.colors.dialogBackdrop,
                              covered,
                            )!,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
          child: content,
        ),
      ),
    );
  }
}

class _PageScope extends InheritedWidget {
  const _PageScope({required this.back, required super.child});

  final VoidCallback? back;

  @override
  bool updateShouldNotify(_PageScope old) =>
      (back == null) != (old.back == null);
}

/// Esc, unless it ends the writing of a character.
class _BackAction extends DismissAction {
  _BackAction(this.back);

  final VoidCallback back;

  @override
  bool isEnabled(DismissIntent intent) {
    final field = primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    final composing = field?.textEditingValue.composing;
    return composing == null || !composing.isValid || composing.isCollapsed;
  }

  @override
  void invoke(DismissIntent intent) => back();
}

/// A stack as high as what can be seen of its children, so that its height
/// follows the finger from one page to the other.
class _Layers extends Stack {
  const _Layers({
    required super.fit,
    required this.covers,
    required this.moves,
    required super.children,
  }) : super(clipBehavior: Clip.none);

  /// How much each child hides of what is below, from 0 to 1.
  final List<ValueGetter<double>> covers;
  final Listenable moves;

  @override
  RenderStack createRenderObject(BuildContext context) => _RenderLayers(
    fit: fit,
    textDirection: Directionality.of(context),
    covers: covers,
    moves: moves,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderLayers renderObject) {
    super.updateRenderObject(context, renderObject);
    renderObject
      ..covers = covers
      ..moves = moves
      ..markNeedsLayout();
  }
}

class _RenderLayers extends RenderStack {
  _RenderLayers({
    required super.fit,
    required super.textDirection,
    required this.covers,
    required this._moves,
  }) : super(clipBehavior: Clip.none);

  List<ValueGetter<double>> covers;

  Listenable _moves;
  set moves(Listenable value) {
    if (value == _moves) return;
    if (attached) _moves.removeListener(_onMove);
    _moves = value;
    if (attached) _moves.addListener(_onMove);
  }

  void _onMove() {
    if (fit == StackFit.loose) markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _moves.addListener(_onMove);
  }

  @override
  void detach() {
    _moves.removeListener(_onMove);
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    if (fit != StackFit.loose) return;
    var height = 0.0;
    for (final (i, child) in getChildrenAsList().indexed) {
      height = i == 0
          ? child.size.height
          : lerpDouble(height, child.size.height, covers[i]())!;
    }
    size = constraints.constrain(Size(size.width, height));
  }
}
