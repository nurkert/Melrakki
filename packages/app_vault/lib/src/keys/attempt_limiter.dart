// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Makes guessing at the lock screen slow. It survives a restart.
///
/// It only protects against someone who types: whoever can change files can
/// delete the counter. Against that stands the cost of Argon2id. The vault is
/// never erased automatically.
final class AttemptLimiter {
  AttemptLimiter(Directory directory, {DateTime Function()? now})
    : _file = File(p.join(directory.path, 'attempts.json')),
      _now = now ?? DateTime.now;

  static const _free = 4;
  static const _delays = [
    Duration(seconds: 5),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];

  final File _file;
  final DateTime Function() _now;

  /// How long to wait before the next try. Zero means now.
  Future<Duration> get remaining async {
    final (count, last) = await _load();
    if (count <= _free) return Duration.zero;
    final delay = _delays[(count - _free - 1).clamp(0, _delays.length - 1)];
    final passed = _now().difference(last);
    // A clock set back must not shorten the wait, nor extend it for ever.
    if (passed.isNegative) return delay;
    return passed >= delay ? Duration.zero : delay - passed;
  }

  Future<void> recordFailure() async {
    final (count, _) = await _load();
    await _file.writeAsString(
      jsonEncode({
        'count': count + 1,
        'last': _now().toUtc().toIso8601String(),
      }),
      flush: true,
    );
  }

  Future<void> reset() async {
    try {
      await _file.delete();
    } on PathNotFoundException {
      return;
    }
  }

  Future<(int, DateTime)> _load() async {
    final never = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    try {
      return switch (jsonDecode(await _file.readAsString())) {
        {'count': final int count, 'last': final String last} when count >= 0 =>
          (count, DateTime.parse(last)),
        _ => (0, never),
      };
    } on FileSystemException {
      return (0, never);
    } on FormatException {
      return (0, never);
    }
  }
}
