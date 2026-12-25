// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:test/test.dart';

import 'support/messages.dart';

void main() {
  const seeds = 5000;

  test('places given in any order stand as the rows do and never change', () {
    for (var seed = 0; seed < seeds; seed++) {
      final random = Random(seed);
      final places = <RowPlace>[];
      for (var i = 0; i < 30; i++) {
        // Often in the same spot, where the room gets narrow.
        final index = random.nextBool() && places.length > 3
            ? 2
            : random.nextInt(places.length + 1);
        final fresh = RowPlace.between(
          index > 0 ? places[index - 1] : null,
          index < places.length ? places[index] : null,
          random.nextInt(4),
        );
        places.insertAll(index, fresh);
      }
      for (var i = 1; i < places.length; i++) {
        expect(places[i - 1] < places[i], isTrue, reason: 'seed $seed');
        expect(places[i] <= places[i - 1], isFalse, reason: 'seed $seed');
      }
      expect(places.toSet(), hasLength(places.length));
    }
  });

  test('a thousand rows fit between two neighbours, one after another', () {
    final [first, last] = RowPlace.between(null, null, 2);
    var after = first;
    for (var i = 0; i < 1000; i++) {
      final [place] = RowPlace.between(after, last, 1);
      expect(after < place && place < last, isTrue);
      after = place;
    }
    expect(RowPlace.between(first, last, 0), isEmpty);
    expect('${RowPlace.between(null, null, 1).single}', '0');
  });

  test('messages of two chats meet by time and keep the order of each', () {
    for (var seed = 0; seed < seeds; seed++) {
      final random = Random(seed);
      final isRight = seed.isEven;
      // By the order of the server. Every second time some clocks are wrong.
      final chats = [
        for (final name in ['a', 'b'])
          [
            for (var i = 0; i < 1 + random.nextInt(12); i++)
              at(
                isRight ? i + random.nextInt(2) / 2 : random.nextInt(12),
                '$name$i',
              ),
          ],
      ];
      final arriving = [
        for (final chat in chats)
          for (final m in chat) (chat, m),
      ]..shuffle(random);
      final rows = <Message>[];
      for (final (chat, message) in arriving) {
        final own = chat.indexOf(message);
        int? row(Iterable<Message> near) {
          final there = near.where(rows.contains).firstOrNull;
          return there == null ? null : rows.indexOf(there);
        }

        final before = [...rows];
        rows.insert(
          rowAmong(
            rows,
            message,
            newer: row(chat.skip(own + 1)),
            older: row(chat.take(own).toList().reversed),
          ),
          message,
        );
        expect([...rows]..remove(message), before);
      }
      for (final chat in chats) {
        expect(rows.where(chat.contains), chat.reversed, reason: 'seed $seed');
      }
      if (!isRight) continue;
      final byTime = [for (final chat in chats) ...chat]
        ..sort((a, b) {
          final order = b.time.compareTo(a.time);
          return order != 0 ? order : b.id.compareTo(a.id);
        });
      expect(rows, byTime, reason: 'seed $seed');
    }
  });
}
