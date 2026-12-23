// SPDX-License-Identifier: AGPL-3.0-or-later

/// Time spent on the graph on the interface thread, for the measurements only.
abstract final class GraphCost {
  static bool enabled = false;
  static final Stopwatch _watch = Stopwatch();

  static T measure<T>(T Function() body) {
    if (!enabled) return body();
    _watch.start();
    final result = body();
    _watch.stop();
    return result;
  }

  /// Microseconds since the last call.
  static int take() {
    final elapsed = _watch.elapsedMicroseconds;
    _watch.reset();
    return elapsed;
  }
}
