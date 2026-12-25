// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

class Message {
  Message(this.id, this.lane, this.text, this.minute, this.sender);

  final String id;
  final int lane;
  final String text;
  final int minute;

  /// 0 is the user.
  final int sender;
}

/// How the messages of up to four lanes lie between each other.
enum Shape { even, bursts, rareLane, tall, short }

/// An invented chat and which part of it is shown.
class Talk {
  Talk(this.random, this.shape) {
    final count = shape == Shape.short ? 5 + random.nextInt(25) : 600;
    for (var i = 0; i < count; i++) {
      _all.add(_message());
    }
    _show();
  }

  final Random random;
  final Shape shape;

  /// Oldest first.
  final _all = <Message>[];
  final _gone = <String>{};
  var lanes = {0, 1, 2, 3};
  int _next = 0, _minute = 0, _lane = 0;

  /// Newest first, as the view wants them.
  List<Message> shown = const [];
  List<String> ids = const [];

  Message _message([int? minute]) {
    _minute += random.nextInt(random.nextInt(12) == 0 ? 600 : 6);
    if (shape != Shape.bursts || random.nextInt(9) == 0) {
      _lane = random.nextInt(4);
    }
    var lane = _lane;
    if (shape == Shape.rareLane && lane == 3 && random.nextInt(50) > 0) {
      lane = 0;
    }
    final words =
        1 + random.nextInt(shape == Shape.tall ? 260 : [6, 20, 70][_next % 3]);
    return Message(
      'm${_next++}',
      lane,
      [for (var i = 0; i < words; i++) _words[random.nextInt(8)]].join(' '),
      minute ?? _minute,
      random.nextInt(3),
    );
  }

  void _show() {
    shown = [
      for (final m in _all.reversed)
        if (lanes.contains(m.lane) && !_gone.contains(m.id)) m,
    ];
    ids = [for (final m in shown) m.id];
  }

  /// One random change. Says what it was.
  String change() {
    final kind = random.nextInt(10);
    if (kind < 6) {
      final before = lanes;
      while (lanes.length == before.length && lanes.containsAll(before)) {
        final bits = 1 + random.nextInt(15);
        lanes = {
          for (var i = 0; i < 4; i++)
            if (bits & (1 << i) != 0) i,
        };
      }
    }
    switch (kind) {
      case 5 || 6: // Late ones, anywhere.
        for (var i = random.nextInt(8); i >= 0; i--) {
          final at = random.nextInt(_all.length);
          _all.insert(at, _message(_all[at].minute));
        }
      case 7: // Single ones go, others come back.
        _gone.clear();
        for (final m in _all) {
          if (random.nextInt(4) == 0) _gone.add(m.id);
        }
      case 8: // An older page.
        final first = _all.first.minute;
        _all.insertAll(0, [
          for (var i = 40; i > 0; i--) _message(first - i * 3),
        ]);
      case 9:
        _all.add(_message());
    }
    _show();
    return switch (kind) {
      < 5 => 'lanes',
      5 => 'lanes and late ones',
      6 => 'late ones',
      7 => 'single ones',
      8 => 'older page',
      _ => 'new one',
    };
  }

  /// Like a row of the app: a day, a name and a time depend on the neighbours,
  /// so a message that stays can still change the height of its row.
  Widget row(int index) {
    final m = shown[index];
    final older = index + 1 < shown.length ? shown[index + 1] : null;
    final newer = index > 0 ? shown[index - 1] : null;
    bool joins(Message? other) =>
        other != null &&
        other.sender == m.sender &&
        (other.minute - m.minute).abs() < 5;
    final startsDay = older == null || older.minute ~/ 1440 != m.minute ~/ 1440;
    return Padding(
      padding: EdgeInsets.fromLTRB(76, joins(older) ? 3 : 12, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (startsDay) AppDayLabel('Day ${m.minute ~/ 1440}'),
          AppBubble(
            text: m.text,
            isMine: m.sender == 0,
            sender: m.sender == 0 || joins(older) ? null : 'Person ${m.sender}',
            isLast: !joins(newer),
            footer: joins(newer)
                ? null
                : Text('${m.minute ~/ 60 % 24}:${m.minute % 60}'),
            semanticLabel: m.text,
          ),
        ],
      ),
    );
  }

  static const _words = [
    'tent',
    'lantern',
    'we',
    'meet',
    'by',
    'the old bridge',
    'at seven',
    'bread',
  ];
}

/// The bubble itself: what must not move.
RenderBox? bubbleIn(BuildContext item) {
  RenderBox? found;
  void visit(Element element) {
    if (found != null) return;
    if (element.widget is AppBubbleLook) {
      found = element.findRenderObject() as RenderBox?;
    } else {
      element.visitChildElements(visit);
    }
  }

  item.visitChildElements(visit);
  return found;
}
