// SPDX-License-Identifier: AGPL-3.0-or-later
import 'message.dart';

/// One step from an older list of messages to a newer one. Every index is the
/// one after the steps before it.
sealed class MessageChange {
  const MessageChange(this.index);

  final int index;
}

final class MessagesInserted extends MessageChange {
  const MessagesInserted(super.index, this.count);

  final int count;

  @override
  bool operator ==(Object other) =>
      other is MessagesInserted && other.index == index && other.count == count;

  @override
  int get hashCode => Object.hash(MessagesInserted, index, count);

  @override
  String toString() => 'inserted $count at $index';
}

final class MessagesRemoved extends MessageChange {
  const MessagesRemoved(super.index, this.count);

  final int count;

  @override
  bool operator ==(Object other) =>
      other is MessagesRemoved && other.index == index && other.count == count;

  @override
  int get hashCode => Object.hash(MessagesRemoved, index, count);

  @override
  String toString() => 'removed $count at $index';
}

final class MessageUpdated extends MessageChange {
  const MessageUpdated(super.index);

  @override
  bool operator ==(Object other) =>
      other is MessageUpdated && other.index == index;

  @override
  int get hashCode => Object.hash(MessageUpdated, index);

  @override
  String toString() => 'updated $index';
}

/// The steps from [before] to [after], told apart by [Message.key]. A message
/// that moved is removed and inserted again.
List<MessageChange> changesBetween(List<Message> before, List<Message> after) {
  final changes = <MessageChange>[];
  void update(Message old, int index) {
    if (old != after[index]) changes.add(MessageUpdated(index));
  }

  var start = 0;
  final shorter = before.length < after.length ? before.length : after.length;
  while (start < shorter && before[start].key == after[start].key) {
    update(before[start], start);
    start++;
  }
  var tail = 0;
  while (tail < shorter - start &&
      before[before.length - 1 - tail].key ==
          after[after.length - 1 - tail].key) {
    tail++;
  }

  final endBefore = before.length - tail;
  final endAfter = after.length - tail;
  final rest = {for (var i = start; i < endBefore; i++) before[i].key};
  final wanted = {for (var i = start; i < endAfter; i++) after[i].key};
  void add(MessageChange change) {
    final last = changes.lastOrNull;
    if (last is MessagesInserted &&
        change is MessagesInserted &&
        last.index + last.count == change.index) {
      changes.last = MessagesInserted(last.index, last.count + 1);
    } else if (last is MessagesRemoved &&
        change is MessagesRemoved &&
        last.index == change.index) {
      changes.last = MessagesRemoved(last.index, last.count + 1);
    } else {
      changes.add(change);
    }
  }

  var old = start;
  var index = start;
  while (old < endBefore || index < endAfter) {
    if (old < endBefore &&
        index < endAfter &&
        before[old].key == after[index].key) {
      update(before[old++], index++);
    } else if (old < endBefore &&
        (index >= endAfter ||
            !wanted.contains(before[old].key) ||
            rest.contains(after[index].key))) {
      // Gone, or it stands somewhere else now.
      rest.remove(before[old++].key);
      add(MessagesRemoved(index, 1));
    } else {
      add(MessagesInserted(index++, 1));
    }
  }
  for (; index < after.length; old++, index++) {
    update(before[old], index);
  }
  return changes;
}
