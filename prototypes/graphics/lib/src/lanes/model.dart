// SPDX-License-Identifier: AGPL-3.0-or-later

/// Sort position of a message: timestamp, then event ID. Frozen on arrival.
class RowKey implements Comparable<RowKey> {
  const RowKey(this.time, this.order);

  /// Milliseconds since the epoch.
  final int time;
  final String order;

  /// The first free position right after this one, for a message that claims
  /// to be older than the start of its own lane.
  RowKey justAfter(String id) => RowKey(time, '$order~$id');

  @override
  int compareTo(RowKey other) {
    final byTime = time.compareTo(other.time);
    return byTime != 0 ? byTime : order.compareTo(other.order);
  }

  bool operator <(RowKey other) => compareTo(other) < 0;
  bool operator >(RowKey other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is RowKey && other.time == time && other.order == order;

  @override
  int get hashCode => Object.hash(time, order);

  @override
  String toString() => '$time/$order';
}

/// One thing that runs through time: a service, a mail topic, an order, or a
/// thread. Only a thread forks from another lane.
class Lane {
  const Lane({
    required this.id,
    required this.label,
    required this.color,
    this.parent,
    this.root,
  });

  final String id;
  final String label;

  /// Index into the lane palette of the theme.
  final int color;

  /// For a thread: the lane it forks from and the message it answers.
  final String? parent;
  final String? root;

  bool get isThread => root != null;
}

class Message {
  const Message({
    required this.id,
    required this.key,
    required this.lane,
    required this.text,
    this.caption,
    this.mine = false,
    this.card = false,
    this.opensLane = false,
    this.finishesLane = false,
  });

  final String id;
  final RowKey key;
  final Lane lane;
  final String text;
  final String? caption;
  final bool mine;

  /// Mail cards are wider, neutral, and have their node lower.
  final bool card;

  /// The message is known to be the first of its lane. Without this knowledge
  /// the lane is drawn up to the oldest loaded row.
  final bool opensLane;

  /// The lane ends here: a thread merges back, anything else gets a check.
  final bool finishesLane;

  Message at(RowKey key) => Message(
    id: id,
    key: key,
    lane: lane,
    text: text,
    caption: caption,
    mine: mine,
    card: card,
    opensLane: opensLane,
    finishesLane: finishesLane,
  );
}
