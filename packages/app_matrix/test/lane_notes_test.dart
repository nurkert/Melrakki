// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What a device remembers of the lanes: columns and finished ones.
import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/storage.dart';

const anna = '@anna:example.test';
const ben = '@ben:example.test';
const chat = '!a:example.test';
const other = '!b:example.test';

LaneId lane(String root) => LaneId(LaneKind.thread, '$chat $root');

void main() {
  late Storage storage;
  late DateTime now;
  setUp(() async {
    storage = await Storage.temporary();
    now = DateTime.utc(2026, 5, 4, 12);
  });
  tearDown(() => storage.delete());

  Future<T> withStore<T>(
    Future<T> Function(WorkStore store, Database db) use,
  ) => storage.inspect('work', (db) async {
    final store = await WorkStore.open(db, now: () => now);
    store.shared.device = 'PHONE';
    return use(store, db);
  });

  test('come back after a restart, each part by itself', () async {
    await withStore((store, _) async {
      await store.saveLaneNote(anna, chat, LaneNote(lane('a'), column: 2));
      await store.saveLaneNote(
        anna,
        chat,
        LaneNote(lane('b'), finishedAfter: 'last'),
      );
      await store.saveLaneNote(
        anna,
        chat,
        LaneNote(lane('c'), column: 1, finishedAfter: 'end'),
      );
      // Moving a lane does not open it again.
      await store.saveLaneNote(anna, chat, LaneNote(lane('c'), column: 3));
    });
    await withStore((store, _) async {
      expect(await store.laneNotes(anna, chat), {
        LaneNote(lane('a'), column: 2),
        LaneNote(lane('b'), finishedAfter: 'last'),
        LaneNote(lane('c'), column: 3, finishedAfter: 'end'),
      });
      expect(await store.laneNotes(ben, chat), isEmpty);
      expect(await store.laneNotes(anna, other), isEmpty);
    });
  });

  test('count a new version only when something else was finished', () async {
    await withStore((store, db) async {
      Future<(Object?, Object?)> stamp() async {
        final row = (await db.query('lanes')).single;
        expect(row['device_id'], 'PHONE');
        return (row['version'], row['changed_at']);
      }

      final start = now.millisecondsSinceEpoch;
      Future<void> finish(String after) => store.saveLaneNote(
        anna,
        chat,
        LaneNote(lane('a'), column: 1, finishedAfter: after),
      );
      await finish('x');
      expect(await stamp(), (1, start));
      await finish('x');
      expect(await stamp(), (1, start));
      // Also with a clock that goes back.
      now = now.subtract(const Duration(days: 1));
      await finish('y');
      expect(await stamp(), (2, start + 1));
    });
  });

  test('forget the columns stored longest ago, and never a finish', () async {
    await withStore((store, _) async {
      await store.saveLaneNote(other, chat, LaneNote(lane('0'), column: 1));
      await store.saveLaneNote(anna, other, LaneNote(lane('0'), column: 1));
      for (var i = 0; i < WorkStore.mostColumns + 5; i++) {
        now = now.add(const Duration(seconds: 1));
        await store.saveLaneNote(
          anna,
          chat,
          LaneNote(lane('$i'), column: 1, finishedAfter: 'end'),
        );
        if (i != 100) continue;
        // It is used again.
        await store.saveLaneNote(anna, chat, LaneNote(lane('0'), column: 2));
      }
      final notes = {
        for (final note in await store.laneNotes(anna, chat)) note.lane: note,
      };
      expect(notes, hasLength(WorkStore.mostColumns + 5));
      expect([
        for (final note in notes.values)
          if (note.column == null) note.lane,
      ], unorderedEquals([for (var i = 1; i <= 5; i++) lane('$i')]));
      expect(notes[lane('0')]!.column, 2);
      expect(await store.laneNotes(other, chat), hasLength(1));
      expect(await store.laneNotes(anna, other), hasLength(1));
    });
  });

  test('leave out a kind of lane that only a newer version knows', () async {
    await withStore((store, db) async {
      await db.insert('lane_columns', {
        'account_id': anna,
        'chat_id': chat,
        'kind': 'later',
        'lane_key': 'x',
        'place': 1,
        'used_at': 1,
      });
      expect(await store.laneNotes(anna, chat), isEmpty);
    });
  });

  test('go with their chat, and all with the account', () async {
    await withStore((store, db) async {
      for (final room in [chat, other]) {
        await store.saveLaneNote(
          anna,
          room,
          LaneNote(lane('a'), column: 1, finishedAfter: 'x'),
        );
      }
      await store.removeChat(chat, keepsDraft: true);
      expect(await store.laneNotes(anna, chat), isEmpty);
      expect(await store.laneNotes(anna, other), hasLength(1));
      await store.clear();
      expect(await db.query('lanes'), isEmpty);
      expect(await db.query('lane_columns'), isEmpty);
    });
  });

  test('go from a workplace device with a chat and with the days', () async {
    await withStore((store, db) async {
      LaneNote note(String root) =>
          LaneNote(lane(root), column: 1, finishedAfter: 'x');
      await store.saveLaneNote(anna, chat, note('old'));
      now = now.add(const Duration(days: 8));
      await store.saveLaneNote(anna, chat, note('new'));
      await store.saveLaneNote(anna, other, note('new'));
      Future<void> dropOld() =>
          store.dropOld(now.subtract(const Duration(days: 7)), now: now);
      await dropOld();
      expect(await store.laneNotes(anna, chat), [note('new')]);
      // The clock was ahead until now. From here on they grow old.
      now = now.subtract(const Duration(days: 90));
      await dropOld();
      expect(await store.laneNotes(anna, chat), [note('new')]);
      now = now.add(const Duration(days: 6));
      await store.saveLaneNote(anna, chat, note('later'));
      now = now.add(const Duration(days: 2));
      await dropOld();
      expect(await store.laneNotes(anna, chat), [note('later')]);
      await store.saveLaneNote(anna, other, note('new'));
      await store.keepOnly({other});
      for (final table in ['lanes', 'lane_columns']) {
        expect(
          [for (final row in await db.query(table)) row['chat_id']],
          [other],
          reason: table,
        );
      }
    });
  });
}
