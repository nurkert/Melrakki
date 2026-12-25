// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2027, 3);
  final today = now.millisecondsSinceEpoch;
  final longAgo = today - deletionsKept.inMilliseconds - 10;

  SharedRecord record(
    int time,
    String device,
    String? text, [
    Map<String, int> seen = const {},
  ]) => SharedRecord(
    'chat',
    Stamp(time, device),
    text == null ? null : {'text': text},
    seen: seen,
  );

  SharedState state(Iterable<SharedRecord> records, {int horizon = 0}) =>
      SharedState(
        horizon: horizon,
        records: {for (final record in records) record.key: record},
      );

  /// Of the device A, with one row.
  ({LocalRecord row, SharedState? toWrite}) merge(
    LocalRecord row,
    SharedState remote, {
    bool keeps = true,
  }) {
    final merged = mergeShared(
      [row],
      remote,
      device: 'A',
      now: now,
      keeps: keeps ? (value) => value['text'] != '' : null,
    );
    return (row: merged.rows.single, toWrite: merged.toWrite);
  }

  String? text(SharedRecord? record) => record?.value?['text'] as String?;
  List<String?> others(LocalRecord row) => [...row.others.map(text)];

  group('A record that both have', () {
    test('is taken over if theirs is later', () {
      final mine = record(5, 'A', 'old');
      final merged = merge(
        LocalRecord(mine, shared: mine.stamp),
        state([
          record(6, 'B', 'new', {'A': 5}),
        ]),
      );
      expect(text(merged.row.record), 'new');
      expect(merged.row.shared, const Stamp(6, 'B'));
      expect(merged.row.others, isEmpty);
      expect(merged.toWrite, isNull);
    });

    test('is written if ours is later, and counts as shared once seen', () {
      final row = LocalRecord(
        record(6, 'A', 'new', {'B': 5}),
        shared: const Stamp(5, 'B'),
      );
      final merged = merge(row, state([record(5, 'B', 'old')]));
      expect(merged.row, same(row));
      expect(text(merged.toWrite!.records['chat']), 'new');

      final seen = merge(merged.row, merged.toWrite!);
      expect(seen.row.shared, const Stamp(6, 'A'));
      expect(seen.toWrite, isNull);
    });

    test('is not offered in a version that was edited since', () {
      final row = LocalRecord(
        record(6, 'A', 'edited'),
        shared: const Stamp(5, 'A'),
      );
      expect(merge(row, state([record(5, 'A', 'before')])).row, same(row));
    });

    test('moves above the horizon only if the server never had it', () {
      final older = state([record(3, 'B', 'old')], horizon: 8);
      final moved = merge(
        LocalRecord(
          record(5, 'A', 'new', {'B': 3}),
          shared: const Stamp(3, 'B'),
        ),
        older,
      );
      expect(moved.row.record.stamp, const Stamp(9, 'A'));
      expect(moved.toWrite!.records['chat'], same(moved.row.record));

      final row = LocalRecord(
        record(5, 'A', 'new', {'B': 3}),
        shared: const Stamp(5, 'A'),
      );
      final merged = merge(row, older);
      expect(merged.row, same(row));
      expect(merged.toWrite!.records['chat'], same(row.record));
    });

    test('is decided by the device at the same time', () {
      final merged = merge(
        LocalRecord(record(5, 'A', 'a')),
        state([record(5, 'B', 'b')]),
      );
      expect(text(merged.row.record), 'b');
    });

    test('changes nothing if it is the same', () {
      final row = LocalRecord(
        record(5, 'B', 'text'),
        shared: const Stamp(5, 'B'),
      );
      final merged = merge(row, state([record(5, 'B', 'text')]));
      expect(merged.row, same(row));
      expect(merged.toWrite, isNull);
    });
  });

  group('Two drafts of which neither knew the other', () {
    test('ours lost and is offered', () {
      final merged = merge(
        LocalRecord(record(5, 'A', 'ours'), shared: const Stamp(5, 'A')),
        state([
          record(6, 'B', 'theirs', {'C': 5}),
        ]),
      );
      expect(text(merged.row.record), 'theirs');
      expect(others(merged.row), ['ours']);
    });

    test('ours lost against a deletion and is offered', () {
      final merged = merge(
        LocalRecord(record(5, 'A', 'typed on')),
        state([record(6, 'B', null)]),
      );
      expect(merged.row.record.isDeleted, isTrue);
      expect(others(merged.row), ['typed on']);
    });

    test('ours won and theirs is offered, once', () {
      final remote = state([record(5, 'B', 'theirs')]);
      final merged = merge(LocalRecord(record(6, 'A', 'ours')), remote);
      expect(text(merged.row.record), 'ours');
      expect(others(merged.row), ['theirs']);
      expect(merge(merged.row, remote).row, same(merged.row));
    });

    test('a removed text does not come back while the server has it', () {
      final remote = state([record(5, 'B', 'theirs')]);
      var row = merge(LocalRecord(record(6, 'A', 'ours')), remote).row;
      row = row.without(row.others.single);
      expect(merge(row, remote).row, same(row));

      // Neither here nor on the device that wrote it, once we go on.
      row = row.changed({'text': 'more'}, device: 'A', now: now);
      expect(row.record.seen, {'B': 5});
      expect(merge(row, remote).row.others, isEmpty);
      // But what is written there later does.
      final later = state([record(7, 'B', 'later')]);
      expect(others(merge(row, later).row), ['later']);
    });

    test('what was let go of here stays away after news from others', () {
      final old = state([record(5, 'B', 'old')]);
      var row = LocalRecord(
        record(6, 'A', null, {'B': 5}),
        shared: const Stamp(6, 'A'),
      );
      row = merge(row, state([record(7, 'C', 'c')])).row;
      row = row.changed({'text': 'on'}, device: 'A', now: now);
      expect(merge(row, old).row.others, isEmpty);
    });

    test('one after the other are all kept', () {
      var row = merge(
        LocalRecord(record(5, 'A', 'first')),
        state([record(6, 'B', 'b')]),
      ).row;
      row = row.changed(
        {'text': 'second'},
        device: 'A',
        now: DateTime.fromMillisecondsSinceEpoch(0),
      );
      row = merge(
        row,
        state([
          record(9, 'B', 'c', {'A': 5}),
        ]),
      ).row;
      expect(text(row.record), 'c');
      expect(others(row), ['first', 'second']);
    });

    test('are left alone by a third device', () {
      final merged = merge(
        LocalRecord(record(5, 'C', 'c'), shared: const Stamp(5, 'C')),
        state([record(6, 'B', 'b')]),
      );
      expect(merged.row.others, isEmpty);
    });

    test('with the same text, or none, are not offered', () {
      for (final mine in ['same', '']) {
        final merged = merge(
          LocalRecord(record(5, 'A', mine)),
          state([record(6, 'B', 'same')]),
        );
        expect(merged.row.others, isEmpty);
      }
    });

    test('an offered text goes once it is the draft itself', () {
      final merged = merge(
        LocalRecord(
          record(6, 'B', 'b'),
          shared: const Stamp(6, 'B'),
          others: [record(5, 'A', 'a')],
        ),
        state([
          record(7, 'B', 'a', {'A': 5}),
        ]),
      );
      expect(merged.row.others, isEmpty);
    });

    test('pins and shortcuts are not kept', () {
      final merged = merge(
        LocalRecord(record(5, 'A', 'ours')),
        state([record(6, 'B', 'theirs')]),
        keeps: false,
      );
      expect(merged.row.others, isEmpty);
    });
  });

  group('A record that is missing in the shared state', () {
    test('is written if it was never there or was lost', () {
      for (final shared in [null, const Stamp(5, 'A'), const Stamp(4, 'B')]) {
        final row = LocalRecord(record(5, 'A', 'text'), shared: shared);
        final merged = merge(row, state([], horizon: 4));
        expect(merged.row, same(row));
        expect(text(merged.toWrite!.records['chat']), 'text');
      }
    });

    test('was deleted if it is not later than the horizon', () {
      for (final device in ['A', 'B']) {
        final row = LocalRecord(
          record(5, device, 'text'),
          shared: Stamp(5, device),
        );
        final merged = merge(row, state([], horizon: 5));
        expect(merged.row.record.isDeleted, isTrue);
        // Only its own device still offers it: the server may have lost it.
        expect(others(merged.row), [if (device == 'A') 'text']);
        expect(merged.toWrite, isNull);
        // And comes back with a server that knows it after all.
        final back = merge(merged.row, state([row.record]));
        expect(text(back.row.record), 'text');
        expect(back.row.others, isEmpty);
      }
    });

    test('moves above the horizon if it is new there', () {
      final merged = merge(
        LocalRecord(record(5, 'A', 'text')),
        state([], horizon: 8),
      );
      expect(merged.row.record.stamp, const Stamp(9, 'A'));
      expect(merged.toWrite!.records['chat'], same(merged.row.record));
      expect(merged.toWrite!.horizon, 8);
    });

    test('is offered, not new, if it arrived and was deleted long ago', () {
      final row = LocalRecord(record(5, 'A', 'text'));
      final written = merge(row, state([])).toWrite!.records['chat']!;
      final arrived = row.arrived(written);
      expect(arrived.arrived(written), same(arrived));
      final merged = merge(arrived, state([], horizon: 6));
      expect(merged.row.record.isDeleted, isTrue);
      expect(others(merged.row), ['text']);
      expect(merged.toWrite, isNull);

      // A change made while it was written is new.
      final typed = row.changed({'text': 'on'}, device: 'A', now: now);
      expect(typed.arrived(written).shared, const Stamp(5, 'A'));
      final next = merge(typed.arrived(written), state([], horizon: today + 9));
      expect(text(next.toWrite!.records['chat']), 'on');
    });

    test('a deletion is written only if others need it', () {
      for (final (shared, horizon, isWritten) in [
        (null, 0, false),
        (const Stamp(4, 'A'), 0, true),
        (const Stamp(5, 'A'), 0, true),
        (const Stamp(4, 'A'), 5, false),
      ]) {
        final row = LocalRecord(record(5, 'A', null), shared: shared);
        final merged = merge(row, state([], horizon: horizon));
        expect(merged.row, same(row));
        expect(merged.toWrite != null, isWritten);
      }
    });
  });

  test('A supposed deletion loses against the text with the same stamp', () {
    final mine = LocalRecord(
      record(5, 'B', 'text'),
      shared: const Stamp(5, 'B'),
    );
    final merged = merge(mine, state([record(5, 'B', null)]));
    expect(text(merged.toWrite!.records['chat']), 'text');
  });

  test('Old deletions go with the next write, and the horizon rises', () {
    SharedRecord other(String key, int time, {bool isDeleted = true}) =>
        SharedRecord(key, Stamp(time, 'B'), isDeleted ? null : const {});
    final remote = state([
      other('old', longAgo),
      other('older', longAgo - 1),
      other('young', longAgo + 20),
      other('there', longAgo - 2, isDeleted: false),
    ]);
    final read = mergeShared([], remote, device: 'A', now: now);
    expect(read.rows, hasLength(4));
    expect(read.toWrite, isNull);

    final written = mergeShared(
      [...read.rows, LocalRecord(record(today, 'A', 'text'))],
      remote,
      device: 'A',
      now: now,
    ).toWrite!;
    expect(written.records.keys, ['young', 'there', 'chat']);
    expect(written.horizon, longAgo);
  });

  test('A state of a newer version is left alone', () {
    final row = LocalRecord(record(5, 'A', 'text'), shared: null);
    final merged = merge(row, const SharedState(version: 2));
    expect(merged.row, same(row));
    expect(merged.toWrite, isNull);
  });

  group('A change by the user', () {
    LocalRecord row() => LocalRecord(
      SharedRecord(
        'chat',
        Stamp(today + 50, 'B'),
        const {'text': 'old', 'later': 1},
        seen: const {'A': 3, 'C': 4},
        unknown: const {'z': 2},
      ),
      shared: Stamp(today + 50, 'B'),
      others: [record(3, 'A', 'other')],
    );

    test('is later than what it changes, whatever the clock says', () {
      final changed = row().changed({'text': 'new'}, device: 'A', now: now);
      expect(changed.record.stamp, Stamp(today + 51, 'A'));
      expect(changed.record.seen, {'B': today + 50, 'C': 4});
      expect(changed.shared, Stamp(today + 50, 'B'));
      final later = now.add(const Duration(days: 1));
      expect(
        row().changed(null, device: 'A', now: later).record.stamp.time,
        later.millisecondsSinceEpoch,
      );
      final first = LocalRecord.first(
        'chat',
        const {},
        device: 'A',
        now: DateTime.utc(1950),
      );
      expect(first.record.stamp, const Stamp(1, 'A'));
      expect(first.shared, isNull);
    });

    test('keeps the fields it does not name, and what is offered', () {
      final changed = row().changed({'text': 'new'}, device: 'A', now: now);
      expect(changed.record.value, {'text': 'new', 'later': 1});
      expect(changed.record.unknown, {'z': 2});
      expect(others(changed), ['other']);
    });

    test('made without having seen the news keeps both', () {
      final changed = row().changed(
        {'text': 'new'},
        device: 'A',
        now: now,
        keepsOld: true,
      );
      expect(changed.record.value, {'text': 'new'});
      expect(others(changed), ['other', 'old']);
      expect(changed.others.last.value, {'text': 'old', 'later': 1});
      // So that its device offers it too.
      expect(changed.record.knew(row().record.stamp), isFalse);

      final same = row().changed(
        const {'text': 'old', 'later': 1},
        device: 'A',
        now: now,
        keepsOld: true,
      );
      expect(others(same), ['other']);
    });

    test('that takes an offered text and sends it ends it everywhere', () {
      final theirs = LocalRecord(record(5, 'B', 'theirs', {'C': 4}));
      final remote = state([theirs.record]);
      var row = merge(LocalRecord(record(6, 'A', 'ours')), remote).row;
      row = row.swapped(row.others.single, device: 'A', now: now);
      expect(row.record.seen, {'B': 5, 'C': 4});
      expect(others(merge(row, remote).row), ['ours']);

      row = row.changed(null, device: 'A', now: now);
      final sent = merge(row, remote).toWrite!;
      final there = mergeShared(
        [theirs],
        sent,
        device: 'B',
        now: now,
        keeps: (_) => true,
      );
      expect(there.rows.single.record.isDeleted, isTrue);
      expect(there.rows.single.others, isEmpty);
    });

    test('swapping twice gives back the first state', () {
      final first = row();
      final swapped = first.swapped(first.others.single, device: 'A', now: now);
      expect(text(swapped.record), 'other');
      expect(others(swapped), ['old']);
      final back = swapped.swapped(
        swapped.others.single,
        device: 'A',
        now: now,
      );
      expect(back.record.value, first.record.value);
      expect(back.record.unknown, first.record.unknown);
      expect(others(back), ['other']);
    });

    test('takes an offered text into an empty field, or deletes it', () {
      final first = row().changed(null, device: 'A', now: now);
      expect(
        first.swapped(row().others.single, device: 'A', now: now).others,
        isEmpty,
      );
      expect(first.without(first.others.single).others, isEmpty);
      expect(first.without(first.others.single).record, same(first.record));
    });
  });

  group('What is written', () {
    Map<String, Object?> good() => {
      'v': 1,
      'horizon': 7,
      'more': [1],
      'records': [
        {
          'k': 'chat',
          't': 9,
          'd': 'A',
          's': {'B': 8},
          'v': {'text': 'Grüße 🦊', 'new': null},
          'z': true,
        },
        {'k': 'gone', 't': 8, 'd': 'B', 'x': 1},
      ],
    };

    test('is read back whole, without the filling', () {
      expect(SharedState.fromJson({...good(), 'pad': '    '}).toJson(), good());
      expect(
        SharedState.fromJson(const SharedState().toJson()).records,
        isEmpty,
      );
    });

    test('can be read again after the largest time', () {
      final forged = SharedState.fromJson({
        'v': 1,
        'horizon': Stamp.latest,
        'records': [record(Stamp.latest, 'B', 'forged').toJson()],
      });
      final rows = [
        ...mergeShared([], forged, device: 'A', now: now).rows.map(
          (row) => row.changed({'text': 'typed'}, device: 'A', now: now),
        ),
        LocalRecord.first(
          'new',
          const {'text': 'new'},
          device: 'A',
          now: DateTime.utc(1950),
        ),
      ];
      final merged = mergeShared(
        rows,
        forged,
        device: 'A',
        now: now,
        keeps: (_) => true,
      );
      final read = SharedState.fromJson(merged.toWrite!.toJson());
      expect(read.records.keys, ['chat', 'new']);
      // Only the forged record cannot be changed any more.
      expect(text(read.records['chat']), 'forged');
      expect(others(merged.rows.first), ['typed']);
      expect(
        mergeShared(merged.rows, read, device: 'A', now: now).toWrite,
        isNull,
      );
    });

    test('of a newer version is not read', () {
      final newer = SharedState.fromJson(const {'v': 2, 'records': 5});
      expect(newer.version, 2);
      expect(newer.records, isEmpty);
    });

    test('and damaged is refused, never taken for empty', () {
      Map<String, Object?> broken(String name, Object? value) => {
        ...good(),
        'records': [
          {
            ...(good()['records']! as List<Object?>).first!
                as Map<String, Object?>,
            name: value,
          },
        ],
      };
      for (final json in <Object?>[
        null,
        const <Object?>[],
        const <String, Object?>{},
        {...good(), 'v': 0},
        {...good(), 'v': '1'},
        {...good(), 'horizon': -1},
        {...good(), 'horizon': null},
        {...good(), 'records': null},
        {
          ...good(),
          'records': const [5],
        },
        {
          ...good(),
          'records': const [
            {'k': 'chat', 't': 1, 'd': 'A', 'x': 1},
            {'k': 'chat', 't': 2, 'd': 'A', 'x': 1},
          ],
        },
        broken('k', 1),
        broken('t', 0),
        broken('t', 1.5),
        broken('t', 9007199254740992),
        broken('d', null),
        broken('s', const [1]),
        broken('s', const {'B': 'x'}),
        broken('v', 'text'),
        broken('v', null),
        broken('x', 1),
      ]) {
        expect(
          () => SharedState.fromJson(json),
          throwsFormatException,
          reason: '$json',
        );
      }
    });
  });
}
