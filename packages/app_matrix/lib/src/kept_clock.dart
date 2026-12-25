// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'trust_store.dart';

/// The time by which messages grow old on a workplace device.
///
/// The clock of the computer can be set back, and messages would stay longer.
/// So the latest time that was ever seen counts if it is later, and it runs on
/// with [_uptime], which nobody can set, also while the app is locked or
/// closed. Only while the computer is off does the time stand still then.
///
/// A server that was heard knows better than both: its time also takes back a
/// clock that once was wrong. The times of messages do not count, anybody can
/// write them.
final class KeptClock {
  KeptClock(this._trust, this._device, this._uptime);

  /// While it runs, not every answer is written down.
  static const _pause = Duration(minutes: 1);

  /// A clock that is ahead by so much is taken for wrong.
  static const _beyondBelief = Duration(days: 180);

  final TrustStore _trust;
  final DateTime Function() _device;

  /// Since the computer was started, sleep included.
  final Duration Function() _uptime;

  /// What was the time, and how long the computer ran then.
  ({DateTime time, Duration uptime})? _mark;

  /// The time that has passed at least since the last note. After a new start
  /// of the computer that is as long as it runs.
  DateTime? get _known {
    final note = _trust.lastTime;
    if (note == null) return null;
    final uptime = _uptime();
    return note.time.add(uptime < note.uptime ? uptime : uptime - note.uptime);
  }

  /// How far the clock of the computer has gone ahead since it was seen last.
  /// That can be a long absence or a wrong clock, and only a server knows.
  Duration get jump => switch (_known) {
    final known? when _mark == null => _device().difference(known),
    _ => Duration.zero,
  };

  bool get isBeyondBelief => jump > _beyondBelief;

  DateTime now() {
    final (:time, :uptime) = _mark ??= (
      time: DateTime.fromMillisecondsSinceEpoch(
        max(
          _device().millisecondsSinceEpoch,
          _known?.millisecondsSinceEpoch ?? 0,
        ),
      ),
      uptime: _uptime(),
    );
    return time.add(_uptime() - uptime);
  }

  /// The server has just named [time].
  Future<void> hear(DateTime time) async {
    _mark = (time: time, uptime: _uptime());
    final known = _trust.lastTime?.time;
    if (known == null || known.difference(time).abs() >= _pause) await note();
  }

  Future<void> note() => _trust.noteTime(now(), _uptime());
}
