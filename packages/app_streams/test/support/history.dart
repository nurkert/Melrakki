// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';

import 'messages.dart';

/// An invented chat that grows, is paged through and gets odd messages, step by
/// step. The seed decides everything.
final class History {
  History(this.seed, {this.isOdd = true}) : random = Random(seed) {
    var hours = 0.0;
    for (var i = 0; i < 10 + random.nextInt(50); i++) {
      hours += _pause();
      _all.add(_message(i, hours, roots: _all.map((m) => m.id).toList()));
    }
    _hours = hours;
    _next = _all.length;
    // Sometimes opened days after the last message.
    openedAt = start.add(
      Duration(hours: hours.ceil() + const [0, 0, 1, 71, 73, 120][_pick(6)]),
    );
    _from = max(0, _all.length - 1 - _pick(25));
    if (!_in(4)) _count();
  }

  final int seed;
  final Random random;

  /// Whether wrong clocks, unknown first messages and the like occur.
  final bool isOdd;
  late final DateTime openedAt;

  /// Oldest first, with what is not loaded.
  final _all = <Message>[];

  /// The oldest loaded one.
  late int _from;
  late double _hours;
  late int _next;
  var _renamed = 0;
  final held = <LaneId>{};
  final _read = <String?>{};
  LaneFilter filter = const LaneFilter.all();

  /// What happened in the last step.
  final happened = <String>{};

  int _pick(int count) => random.nextInt(count);
  bool _in(int count) => random.nextInt(count) == 0;

  double _pause() => switch (_pick(12)) {
    0 => 72.0 + _pick(3) - 1,
    1 => 100,
    2 => 20,
    _ => _pick(60) / 60,
  };

  Message _message(int i, double hours, {required List<String> roots}) {
    final threads = {for (final m in _all) ?m.threadId}.toList();
    final thread = switch (_pick(10)) {
      0 || 1 when roots.isNotEmpty => roots[_pick(roots.length)],
      < 7 when threads.isNotEmpty =>
        threads[max(0, threads.length - 1 - _pick(5))],
      7 when isOdd && _in(3) => 'unknown${_pick(3)}',
      8 when isOdd && _in(3) => 'm${i + _pick(5)}',
      _ => null,
    };
    return at(
      isOdd && _in(15) ? hours + 200 - _pick(400) : hours,
      'm$i',
      thread: thread,
      isDeleted: _in(6),
      delivery: _in(4) ? Delivery.sent : null,
    );
  }

  bool get hasOlder => _from > 0 || seed.isEven;
  List<Message> get loaded => _all.sublist(_from);

  /// Also what is not loaded.
  List<Message> get everything => [..._all];

  TimelineState get state => chat(loaded, hasOlder: hasOlder, unread: unread);

  /// The last messages of others are unread, also those that are not loaded.
  Map<String?, int> unread = const {};

  void _count() {
    final count = <String?, int>{};
    for (final m in _all.skip(_all.length - min(_all.length, 12))) {
      if (m.isMine || _read.contains(m.threadId)) continue;
      if (m.content is RedactedContent) continue;
      count.update(m.threadId, (n) => n + 1, ifAbsent: () => 1);
    }
    unread = count;
  }

  /// Lets one to three things happen.
  void step({bool canPage = true}) {
    happened.clear();
    for (var n = 1 + _pick(3); n > 0; n--) {
      _happen(canPage);
    }
  }

  /// Only older messages.
  void page() {
    happened
      ..clear()
      ..add('page');
    _from = max(0, _from - 1 - _pick(20));
  }

  void add() {
    _hours += _pause();
    final i = _next++;
    var message = _message(i, _hours, roots: [for (final m in _all) m.id]);
    if (message.isMine && _in(2)) {
      message = _copy(message, delivery: Delivery.sending);
    }
    _all.add(message);
    _read.remove(message.threadId);
  }

  void insert() {
    final index = _from + 1 + _pick(max(1, _all.length - _from - 1));
    final hours =
        _all[index - 1].time.difference(start).inMinutes / 60 + _pick(2);
    _all.insert(
      min(index, _all.length),
      _message(_next++, hours, roots: [for (final m in _all.take(index)) m.id]),
    );
  }

  void _happen(bool canPage) {
    final loadedAt = _from + _pick(_all.length - _from);
    final threads = {for (final m in _all) ?m.threadId}.toList();
    final what = switch (_pick(18)) {
      0 || 1 || 2 || 3 => 'add',
      4 || 5 || 6 => canPage && _from > 0 ? 'page' : 'add',
      7 || 8 => 'insert',
      9 => 'delete',
      10 => _all.length - _from > 3 ? 'remove' : 'add',
      11 => 'thread',
      12 => 'sent',
      13 => 'hold',
      14 => 'read',
      15 => _all.any((m) => m.delivery == Delivery.sending) ? 'cancel' : 'add',
      16 when _in(2) => 'gap',
      _ => 'filter',
    };
    happened.add(what);
    final row = _all[loadedAt];
    switch (what) {
      case 'add':
        add();
      case 'page':
        _from = max(0, _from - 1 - _pick(20));
      case 'insert':
        insert();
      case 'delete':
        _all[loadedAt] = _copy(row, isDeleted: true);
      case 'remove':
        _all.removeAt(loadedAt);
      case 'cancel':
        _all.removeAt(_all.indexWhere((m) => m.delivery == Delivery.sending));
        _from = min(_from, _all.length - 1);
      case 'gap':
        // Only the newest messages are left, and at times none from before.
        final there = _all.length;
        for (var n = _pick(4); n >= 0; n--) {
          add();
        }
        _from = there - _pick(3);
      case 'thread':
        // It can come late, and a message can change in other ways.
        _all[loadedAt] = _copy(
          row,
          thread: _in(3) && threads.isNotEmpty
              ? threads[_pick(threads.length)]
              : row.threadId,
          hasReaction: true,
        );
      case 'sent':
        final i = _all.indexWhere((m) => m.delivery == Delivery.sending);
        if (i < _from) return;
        final before = _all[i].id, id = 'sent${_renamed++}';
        for (var j = 0; j < _all.length; j++) {
          if (_all[j].threadId == before) {
            _all[j] = _copy(_all[j], thread: id);
          }
        }
        _all[i] = _copy(_all[i], id: id, delivery: Delivery.sent);
        if (held.remove(threadOf(before))) held.add(threadOf(id));
        if (_read.remove(before)) _read.add(id);
      case 'hold':
        if (threads.isEmpty) return;
        final lane = threadOf(threads[_pick(threads.length)]);
        if (!held.remove(lane)) held.add(lane);
      case 'read':
        _read.add(_in(3) ? null : row.threadId);
      case 'filter':
        final lanes = [mainLane, for (final t in threads) threadOf(t)];
        filter = switch (_pick(4)) {
          0 => const LaneFilter.all(),
          1 => LaneFilter.only(lanes[_pick(lanes.length)]),
          _ => filter.toggle(lanes[_pick(lanes.length)], lanes),
        };
    }
    if (what != 'page') _count();
  }

  static Message _copy(
    Message m, {
    String? id,
    String? thread,
    Delivery? delivery,
    bool? isDeleted,
    bool hasReaction = false,
  }) => at(
    m.time.difference(start).inMinutes / 60,
    id ?? m.id,
    key: m.key,
    thread: thread ?? m.threadId,
    delivery: delivery ?? m.delivery,
    isDeleted: isDeleted ?? m.content is RedactedContent,
    hasReaction: hasReaction ? !m.mentionsMe : m.mentionsMe,
  );
}
