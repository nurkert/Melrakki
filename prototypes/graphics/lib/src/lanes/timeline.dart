// SPDX-License-Identifier: AGPL-3.0-or-later
import 'lane_map.dart';
import 'model.dart';
import 'row_graph.dart';

/// A row of the list: a message, or the separator before it.
class TimelineItem implements Comparable<TimelineItem> {
  const TimelineItem.message(this.message) : isGap = false;
  const TimelineItem.gap(this.message) : isGap = true;

  final Message message;
  final bool isGap;

  /// Stays the same for as long as the row exists.
  String get id => isGap ? 'gap:${message.id}' : message.id;

  @override
  int compareTo(TimelineItem other) {
    final byKey = message.key.compareTo(other.message.key);
    return byKey != 0 ? byKey : (isGap ? 0 : 1) - (other.isGap ? 0 : 1);
  }
}

/// Sorted rows of one chat together with their lanes. Pure Dart.
class Timeline {
  Timeline({required int maxColumns, String? trunk})
    : lanes = LaneMap(maxColumns: maxColumns, trunk: trunk);

  static const gapLimit = Duration(hours: 6);

  final LaneMap lanes;
  final List<TimelineItem> items = [];
  final Map<String, TimelineItem> _byId = {};

  RowGraph graphOf(TimelineItem item) => item.isGap
      ? lanes.gapBefore(item.message.key)
      : lanes.rowOf(item.message.key, item.message.lane.id);

  /// Index of [item], or of the place where it belongs.
  int indexOf(TimelineItem item) {
    var low = 0, high = items.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (items[middle].compareTo(item) < 0) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// Index of the row with [id], or -1.
  int indexOfId(String id) {
    final item = _byId[id];
    return item == null ? -1 : indexOf(item);
  }

  void _add(int index, List<TimelineItem> added) {
    items.insertAll(index, added);
    for (final item in added) {
      _byId[item.id] = item;
    }
  }

  /// Adds a live or late message.
  TimelineItem insert(Message incoming) {
    final message = lanes.insert(incoming);
    final item = TimelineItem.message(message);
    final index = indexOf(item);
    if (index < items.length && items[index].isGap) {
      _byId.remove(items.removeAt(index).id);
    }
    final next = index < items.length ? items[index].message : null;
    final previous = index > 0 ? items[index - 1].message : null;
    _add(index, [
      if (_isGap(previous, message)) TimelineItem.gap(message),
      item,
      if (_isGap(message, next)) TimelineItem.gap(next!),
    ]);
    return item;
  }

  /// Adds a page of older history, sorted oldest first.
  void prepend(List<Message> page) {
    if (page.isEmpty) return;
    lanes.prepend(page);
    final next = items.firstOrNull?.message;
    _add(0, [
      for (var i = 0; i < page.length; i++) ...[
        if (i > 0 && _isGap(page[i - 1], page[i])) TimelineItem.gap(page[i]),
        TimelineItem.message(page[i]),
      ],
      if (_isGap(page.last, next)) TimelineItem.gap(next!),
    ]);
  }

  static bool _isGap(Message? a, Message? b) =>
      a != null &&
      b != null &&
      b.key.time - a.key.time > gapLimit.inMilliseconds;
}
