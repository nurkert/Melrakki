// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

import '../tokens.g.dart';

/// Whether something that was let go belongs on the far side: where it would
/// come to rest if it rolled on decides, not where it is.
///
/// [position] is the share of the way, [velocity] its change per second.
bool swipeCounts(double position, double velocity) =>
    position + velocity * _roll > swipeThreshold;

/// Without speed, half of the way decides.
const swipeThreshold = 0.5;

/// A finger that begins this close to the leading edge goes back. Everything
/// else that moves sideways starts beside it.
const swipeEdge = 24.0;

/// Seconds of its speed that a movement still goes, as in the scrolling of
/// iOS.
const _roll = 0.499;

/// Whether something that moves back to its place looks still already, although
/// its spring has not come to rest. Then it no longer holds back touches.
///
/// [distance] is in pixels, [velocity] in pixels per second.
bool looksStill(double distance, double velocity) =>
    distance.abs() < 4 && velocity.abs() < 120;

/// The spring for everything that follows a finger, with the speed of it.
/// [extent] is the whole way in pixels.
Simulation swipeSpring({
  required double from,
  required double to,
  required double velocity,
  required double extent,
}) {
  const spring = AppSprings.soft;
  final pace = 2 * math.pi / spring.response;
  return SpringSimulation(
    SpringDescription(
      mass: 1,
      stiffness: pace * pace,
      damping: 2 * spring.damping * pace,
    ),
    from,
    to,
    velocity,
    snapToEnd: true,
    tolerance: Tolerance(distance: 0.5 / extent, velocity: 20 / extent),
  );
}

/// Recognises one finger, or two on a trackpad, that moves clearly
/// [towards] one side.
///
/// Anything doubtful is left to others, such as scrolling. More fingers change
/// nothing.
class AppSwipeRecognizer extends OneSequenceGestureRecognizer {
  AppSwipeRecognizer({super.debugOwner, super.supportedDevices});

  /// Less than what scrolling waits for, so that the edge belongs to this.
  static const _settled = 10.0;

  /// More than that, so that what scrolls sideways below a pointer goes first.
  static const _settledOnTrackpad = 24.0;

  AxisDirection towards = AxisDirection.right;

  /// Whether the next finger holds what it touches at once, because that is
  /// moving.
  bool catches = false;

  VoidCallback? onStart;

  /// Pixels in the direction [towards] since the last call.
  ValueChanged<double>? onUpdate;

  /// Pixels per second in that direction.
  ValueChanged<double>? onEnd;

  /// The system took the finger away.
  VoidCallback? onCancel;

  int? _pointer;
  var _kind = PointerDeviceKind.touch;
  VelocityTracker? _speed;
  Offset _moved = Offset.zero;

  /// Nobody else wants the finger.
  bool _hasWon = false;

  /// The direction is settled.
  bool _isClear = false;
  bool _isRunning = false;

  double _along(Offset offset) => switch (towards) {
    AxisDirection.right => offset.dx,
    AxisDirection.left => -offset.dx,
    AxisDirection.down => offset.dy,
    AxisDirection.up => -offset.dy,
  };

  double _across(Offset offset) =>
      (axisDirectionToAxis(towards) == Axis.horizontal ? offset.dy : offset.dx)
          .abs();

  @override
  void addAllowedPointer(PointerDownEvent event) => _begin(event);

  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) =>
      _begin(event);

  void _begin(PointerEvent event) {
    if (_pointer != null) return;
    _pointer = event.pointer;
    _kind = event.kind;
    _speed = VelocityTracker.withKind(event.kind);
    _moved = Offset.zero;
    startTrackingPointer(event.pointer, event.transform);
    if (catches) {
      _start();
      resolve(GestureDisposition.accepted);
    }
  }

  void _start() {
    if (_isRunning) return;
    _isRunning = true;
    onStart?.call();
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _pointer) return;
    switch (event) {
      case PointerMoveEvent():
        _move(event.timeStamp, event.delta);
      case PointerPanZoomUpdateEvent():
        _move(event.timeStamp, event.panDelta);
      case PointerUpEvent() || PointerPanZoomEndEvent():
        _finish(event.pointer, isCancelled: false);
      case PointerCancelEvent():
        _finish(event.pointer, isCancelled: true);
    }
  }

  void _move(Duration time, Offset delta) {
    _moved += delta;
    _speed!.addPosition(time, _moved);
    if (_isRunning) return onUpdate?.call(_along(delta));
    final settled = _kind == PointerDeviceKind.trackpad
        ? _settledOnTrackpad
        : _settled;
    if (_moved.distance < settled) return;
    final along = _along(_moved);
    if (along < _across(_moved) * 1.5) {
      return _drop();
    }
    if (along < settled) return;
    _isClear = true;
    if (_hasWon) {
      _start();
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  void _drop() {
    resolve(GestureDisposition.rejected);
    if (_pointer case final pointer?) stopTrackingPointer(pointer);
  }

  void _finish(int pointer, {required bool isCancelled}) {
    if (!_isRunning) return _drop();
    _isRunning = false;
    if (isCancelled) {
      onCancel?.call();
    } else {
      onEnd?.call(_along(_speed!.getVelocity().pixelsPerSecond));
    }
    stopTrackingPointer(pointer);
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer) return;
    // Alone at its place it wins without any movement. That is no swipe yet.
    _hasWon = true;
    if (_isClear) _start();
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _pointer = null;
    _hasWon = false;
    _isClear = false;
    _isRunning = false;
  }

  @override
  String get debugDescription => 'swipe';
}
