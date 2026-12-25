// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';

/// The place of a row between the others. Given once: rows that come later
/// change no other place. One that is removed can leave its place to a later
/// row, so nothing about a message is kept by its place.
final class RowPlace implements Comparable<RowPlace> {
  const RowPlace._(this._path);

  static const first = RowPlace._([0]);

  /// Room for later rows between two neighbours.
  static const _step = 1 << 20;

  final List<int> _path;

  /// [count] places in order, between [after] and [before]. Without one of them
  /// they lie at that end.
  static List<RowPlace> between(RowPlace? after, RowPlace? before, int count) {
    if (count == 0) return const [];
    if (after == null) {
      final start = before == null ? 0 : before._path[0] - count * _step;
      return [
        for (var i = 0; i < count; i++) RowPlace._([start + i * _step]),
      ];
    }
    if (before == null) {
      final start = after._path[0];
      return [
        for (var i = 1; i <= count; i++) RowPlace._([start + i * _step]),
      ];
    }
    final one = _between(after._path, before._path);
    if (count == 1) return [RowPlace._(one)];
    // Below one place there is room for any number of others.
    return [
      for (var i = 0; i < count; i++) RowPlace._([...one, i * _step]),
    ];
  }

  static List<int> _between(List<int> a, List<int> b) {
    var i = 0;
    while (i < a.length && a[i] == b[i]) {
      i++;
    }
    if (i == a.length) return [...a, b[i] - _step];
    if (b[i] - a[i] > 1) {
      return [...a.take(i), a[i] + (b[i] - a[i]) ~/ 2];
    }
    return [...a.take(i + 1), (i + 1 < a.length ? a[i + 1] : 0) + _step];
  }

  @override
  int compareTo(RowPlace other) {
    final a = _path, b = other._path;
    final shorter = min(a.length, b.length);
    for (var i = 0; i < shorter; i++) {
      if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    }
    return a.length.compareTo(b.length);
  }

  bool operator <(RowPlace other) => compareTo(other) < 0;
  bool operator <=(RowPlace other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is RowPlace && compareTo(other) == 0;

  @override
  int get hashCode => Object.hashAll(_path);

  @override
  String toString() => _path.join('.');
}

/// Where [message] goes in [rows], newest first, when the messages of several
/// chats stand in one list: by its time, then its ID, but never against the
/// order of its own chat. In that, [newer] is the next message after it that
/// is in the list, and [older] the one before.
int rowAmong(List<Message> rows, Message message, {int? newer, int? older}) {
  var row = newer == null ? 0 : newer + 1;
  final last = older ?? rows.length;
  while (row < last && _isLater(rows[row], message)) {
    row++;
  }
  return row;
}

bool _isLater(Message a, Message b) {
  final byTime = a.time.compareTo(b.time);
  return byTime != 0 ? byTime > 0 : a.id.compareTo(b.id) > 0;
}
