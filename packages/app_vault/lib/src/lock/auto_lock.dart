// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'time_since_boot.dart';

/// What [AutoLock] acts on: the open vault.
abstract interface class LockTarget {
  /// Closes files but keeps the key, before the system suspends the app.
  Future<void> suspend();
  Future<void> resume();

  /// Closes everything and destroys the key.
  Future<void> lock();
}

/// After how long without use the vault locks.
final class LockPolicy {
  const LockPolicy(this.limit, {required this.countsSystemUse});

  /// Private devices. On a computer, working in other programs counts as use.
  static const personal = LockPolicy(
    Duration(minutes: 5),
    countsSystemUse: true,
  );

  /// The workplace profile counts only use of the app itself.
  static const workplace = LockPolicy(
    Duration(minutes: 1),
    countsSystemUse: false,
  );

  final Duration limit;
  final bool countsSystemUse;
}

/// Decides when an open vault locks. One object serves one opening of the
/// vault; after [lock] it does nothing more.
///
/// Time comes from two clocks. [uptime] cannot be set by anyone and runs on
/// while the computer sleeps; the clock of the system can be set. The longer
/// time counts, and a clock that was set back locks at once.
final class AutoLock {
  AutoLock(
    this._target, {
    required this.policy,
    this.systemIdle,
    DateTime Function()? now,
    this.uptime = timeSinceBoot,
  }) : _now = now ?? DateTime.now {
    _used = _checked = _mark();
    _wait(policy.limit);
  }

  /// Small corrections by the network time are not a clock set back.
  static const _tolerance = Duration(seconds: 10);

  final LockPolicy policy;

  /// How long mouse and keyboard were idle in the whole system, or null where
  /// the system does not say. Then only use of the app counts.
  final Duration? Function()? systemIdle;

  final Duration Function() uptime;

  final LockTarget _target;
  final DateTime Function() _now;

  late _Mark _used;
  late _Mark _checked;
  Timer? _timer;
  bool _foreground = true;
  bool _mayShow = true;
  Future<void>? _locking;
  Future<void> _steps = Future.value();

  bool get isLocked => _locking != null;

  /// Whether content may be on the screen. False from the moment the app goes
  /// to the background until [foreground] has checked the time.
  bool get mayShow => _mayShow;

  /// False from the moment the app is hidden. While the app comes back this is
  /// true before [mayShow].
  bool get isForeground => _foreground;

  /// The person used the app.
  void used() {
    if (!_mayShow) return;
    // The click that wakes a computer must not hide how long it slept.
    if (_remaining() == null) {
      unawaited(lock());
    } else {
      _used = _mark();
    }
  }

  /// Locks at once: on request, or because the computer locks or sleeps.
  Future<void> lock() {
    _timer?.cancel();
    _mayShow = false;
    return _locking ??= _target.lock();
  }

  /// A phone put the app into the background and may suspend it any moment.
  Future<void> background() {
    _foreground = _mayShow = false;
    return _next(() async {
      if (!isLocked) await _target.suspend();
    });
  }

  /// The app is back. True if the vault is still open and may be shown.
  Future<bool> foreground() async {
    _foreground = true;
    await _next(() async {
      if (isLocked || !_foreground) return;
      if (_remaining() == null) return lock();
      await _target.resume();
      if (isLocked || !_foreground) return;
      _mayShow = true;
      used();
    });
    return _mayShow;
  }

  /// Suspending and resuming never overlap.
  Future<void> _next(Future<void> Function() step) =>
      _steps = _steps.then((_) => step());

  void _wait(Duration remaining) {
    // Checked at least twice per limit, so that a longer gap between checks
    // means the app did not run.
    final half = policy.limit ~/ 2;
    _timer = Timer(remaining < half ? remaining : half, () {
      final remaining = _remaining();
      if (remaining == null) {
        unawaited(lock());
      } else {
        _wait(remaining);
      }
    });
  }

  /// The time left, or null if the vault has to lock.
  Duration? _remaining() {
    final gap = _since(_checked);
    var idle = _since(_used);
    _checked = _mark();
    if (gap == null || idle == null || gap >= policy.limit) return null;
    if (policy.countsSystemUse) {
      final system = systemIdle?.call();
      if (system != null && system < idle) idle = system;
    }
    return idle < policy.limit ? policy.limit - idle : null;
  }

  _Mark _mark() => (now: _now(), uptime: uptime());

  /// Null if the clock was set back since [mark].
  Duration? _since(_Mark mark) {
    final byClock = _now().difference(mark.now);
    final running = uptime() - mark.uptime;
    if (byClock < running - _tolerance) return null;
    return byClock > running ? byClock : running;
  }
}

typedef _Mark = ({DateTime now, Duration uptime});
