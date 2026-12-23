// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

/// Measures how long the current isolate is unable to serve its event loop.
///
/// A timer fires every millisecond. If it is late, something else held the
/// isolate for that long, and a frame due in that time would have been late too.
class StallMeter {
  static const budget = Duration(milliseconds: 16);

  final _clock = Stopwatch()..start();
  final List<({Duration at, Duration length})> stalls = [];
  Duration longest = Duration.zero;
  Duration _last = Duration.zero;
  Timer? _timer;

  void start() {
    _last = _clock.elapsed;
    _timer = Timer.periodic(const Duration(milliseconds: 1), (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _tick();
  }

  void _tick() {
    final now = _clock.elapsed;
    final gap = now - _last;
    _last = now;
    if (gap > longest) longest = gap;
    if (gap > budget) stalls.add((at: now - gap, length: gap));
  }

  Map<String, Object> toJson() => {
    'longestMs': longest.inMicroseconds / 1000,
    'over16ms': stalls.length,
    'blockedMs': stalls.fold<int>(0, (sum, s) => sum + s.length.inMilliseconds),
  };
}
