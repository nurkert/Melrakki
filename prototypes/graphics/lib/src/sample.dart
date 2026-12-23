// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'lanes/model.dart';

/// An invented chat: one service as the trunk, with threads and mail topics
/// that open and finish, so that usually about four lanes run in parallel.
class SampleChat {
  SampleChat(int count, {int seed = 7, this.sideLanes = 3})
    : _random = Random(seed) {
    for (var i = 0; i < count; i++) {
      messages.add(_next());
    }
  }

  static const trunk = Lane(id: 'main', label: 'Signal', color: 0);
  static const _words =
      'the cabin is booked for friday and we bring soup bread cheese maps '
      'lamps skis tickets nine of us leave early so please check the train '
      'then call me when you have paid your share thanks see you there soon';

  final Random _random;
  final int sideLanes;
  final List<Message> messages = [];
  final List<({Lane lane, int left, bool fresh})> _open = [];
  int _time = DateTime.utc(2026).millisecondsSinceEpoch;
  int _lanes = 0;

  Message _next() {
    final gap = _random.nextInt(60) == 0;
    _time += gap
        ? Duration(hours: 7 + _random.nextInt(20)).inMilliseconds
        : 1000 + _random.nextInt(1200000);
    if (_open.length < sideLanes && _random.nextInt(4) == 0) _openLane();
    final pick = _random.nextInt(_open.length + 1);
    if (pick == _open.length) return _message(trunk, first: messages.isEmpty);
    final (:lane, :left, :fresh) = _open[pick];
    _open[pick] = (lane: lane, left: left - 1, fresh: false);
    if (left == 0) _open.removeAt(pick);
    return _message(lane, first: fresh, last: left == 0);
  }

  void _openLane() {
    final roots = messages.reversed.take(8).where((m) => m.lane == trunk);
    final thread = roots.isNotEmpty && _random.nextBool();
    final number = _lanes++;
    _open.add((
      lane: Lane(
        id: 'lane$number',
        label: String.fromCharCode(65 + number % 26),
        color: 1 + number % 6,
        parent: thread ? trunk.id : null,
        root: thread ? roots.first.id : null,
      ),
      left: 3 + _random.nextInt(30),
      fresh: true,
    ));
  }

  Message _message(Lane lane, {bool first = false, bool last = false}) {
    final id = 'm${messages.length.toString().padLeft(6, '0')}';
    return message(id, RowKey(_time, id), lane, first: first, last: last);
  }

  Message message(
    String id,
    RowKey key,
    Lane lane, {
    bool first = false,
    bool last = false,
  }) {
    final words = _words.split(' ');
    final length = _random.nextInt(5) == 0
        ? 20 + _random.nextInt(60)
        : 1 + _random.nextInt(14);
    final mine = _random.nextInt(4) == 0;
    return Message(
      id: id,
      key: key,
      lane: lane,
      text: [
        for (var i = 0; i < length; i++) words[_random.nextInt(words.length)],
      ].join(' '),
      caption: !mine && _random.nextInt(3) == 0
          ? 'Jonas in ${lane.label}'
          : null,
      mine: mine,
      card: !mine && _random.nextInt(10) == 0,
      opensLane: first,
      finishesLane: last,
    );
  }
}
