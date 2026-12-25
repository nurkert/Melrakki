// SPDX-License-Identifier: AGPL-3.0-or-later
import 'trust_store.dart';

/// The time by which messages grow old on a workplace device.
///
/// The clock of the computer can be set back, and messages would stay longer.
/// So the latest time that was ever seen counts if it is later. A server that
/// was heard knows better than both: its time also takes back a clock that
/// once was wrong. The times of messages do not count, anybody can write them.
final class KeptClock {
  KeptClock(this._trust, this._device);

  /// While it runs, not every answer is written down.
  static const _pause = Duration(minutes: 1);

  final TrustStore _trust;
  final DateTime Function() _device;
  late DateTime? _newest = _trust.newestTime;
  ({DateTime time, Stopwatch since})? _heard;

  DateTime now() {
    if (_heard case (:final time, :final since)) return time.add(since.elapsed);
    final device = _device();
    if (_newest case final newest? when newest.isAfter(device)) return newest;
    return _newest = device;
  }

  /// The server has just named [time].
  Future<void> hear(DateTime time) async {
    _heard = (time: time, since: Stopwatch()..start());
    final known = _trust.newestTime;
    if (known == null || known.difference(time).abs() >= _pause) await note();
  }

  Future<void> note() => _trust.noteTime(now());
}
