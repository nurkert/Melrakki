// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';

import '../tokens.dart';
import 'lane_geometry.dart';

/// Selection, isolation and movement of the lanes. Listeners only repaint;
/// nothing here changes a layout.
class LaneMotion extends ChangeNotifier {
  LaneMotion(TickerProvider vsync, {this._selected}) {
    _width = _controller(vsync, Tokens.medium);
    _fade = _controller(vsync, const Duration(milliseconds: 160));
    _grow = _controller(vsync, Tokens.grow);
    _drop = _controller(vsync, Tokens.slow);
    _swing = _controller(vsync, Tokens.slow);
  }

  AnimationController _controller(TickerProvider vsync, Duration duration) =>
      AnimationController(vsync: vsync, duration: duration, value: 1)
        ..addListener(notifyListeners);

  late final AnimationController _width, _fade, _grow, _drop, _swing;

  /// Set from the system setting; every motion then jumps to its final state.
  bool reduced = false;

  String? _selected, _previous, _isolated, _fading, _lane, _message;

  String? get selected => _selected;

  /// Selects a reply tab. Choosing the selected one again isolates its lane.
  void select(String lane) {
    if (lane == _selected) {
      _fading = _isolated;
      _isolated = _isolated == null ? lane : null;
      _run(_fade);
    } else {
      _previous = _selected;
      _selected = lane;
      _run(_width);
    }
  }

  double width(String lane) {
    double of(String? selected) =>
        lane == selected ? LaneGeometry.selected : LaneGeometry.other;
    final t = Curves.easeOut.transform(_width.value);
    return of(_previous) + (of(_selected) - of(_previous)) * t;
  }

  double opacity(String lane) {
    double of(String? isolated) =>
        isolated == null || isolated == lane ? 1 : .2;
    return of(_fading) + (of(_isolated) - of(_fading)) * _fade.value;
  }

  /// Share of the visible height the lanes have grown over.
  double get grown => Curves.easeOutCubic.transform(_grow.value);
  void grow() => _run(_grow);

  /// A drop runs from the reply tab to [message], then its lane swings there.
  Future<void> send(String lane, String message) async {
    _lane = lane;
    _message = message;
    _swing.value = 1;
    await _run(_drop);
    await _run(_swing);
  }

  /// Lane and progress of the running drop.
  (String, double)? get drop => _drop.isAnimating && _lane != null
      ? (_lane!, Curves.easeOutCubic.transform(_drop.value))
      : null;

  /// While the drop is on its way the new message has no node yet.
  bool hidesNode(String message) => _drop.isAnimating && message == _message;

  /// Sideways offset of [lane] in the row of [message] at [y] of [height].
  /// Zero at both edges with a level tangent, so neighbours still fit.
  double swing(String lane, String message, double y, double height) {
    if (!_swing.isAnimating || message != _message || lane != _lane) return 0;
    final window = math.pow(math.sin(math.pi * y / height), 2);
    final t = _swing.value;
    return 5 * window * math.sin(t * 3 * math.pi) * (1 - t);
  }

  bool swings(String lane, String message) =>
      _swing.isAnimating && message == _message && lane == _lane;

  TickerFuture _run(AnimationController controller) {
    if (reduced) {
      controller.value = 1;
      return TickerFuture.complete();
    }
    return controller.forward(from: 0);
  }

  @override
  void dispose() {
    for (final c in [_width, _fade, _grow, _drop, _swing]) {
      c.dispose();
    }
    super.dispose();
  }
}
