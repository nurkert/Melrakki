// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The correction in third_party/patches/matrix.patch. Without it a message can
// be missing from the timeline after a restart. Keep these tests when the SDK
// brings its own correction.

// The class is not exported, but every timeline depends on it.
// ignore_for_file: implementation_imports
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/src/database/sqflite_box.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late BoxCollection collection;
  late Box<List<dynamic>> box;

  setUp(() async {
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(database.close);
    collection = await BoxCollection.open('test', {
      'timeline',
    }, sqfliteDatabase: database);
    box = collection.openBox('timeline');
    await box.put('room', ['old']);
    box.clearQuickAccessCache(); // as after a restart
  });

  /// Runs [read] while a sync writes, then checks the cache and the database.
  Future<void> overlap<T>(
    Future<T> Function() read,
    Future<void> Function() write,
    T expected,
  ) async {
    final slow = read();
    await collection.transaction(write);
    await slow;
    expect(await read(), expected, reason: 'from the cache');
    box.clearQuickAccessCache();
    expect(await read(), expected, reason: 'from the database');
  }

  test('get keeps a newer value', () async {
    await overlap(
      () => box.get('room'),
      () => box.put('room', ['new', 'old']),
      ['new', 'old'],
    );
  });

  test('get does not bring back a deleted value', () async {
    await overlap(() => box.get('room'), () => box.delete('room'), null);
  });

  test('getAll keeps a newer value', () async {
    await overlap(
      () => box.getAll(['room']),
      () => box.put('room', ['new', 'old']),
      [
        ['new', 'old'],
      ],
    );
  });

  test('getAll keeps a value written in the same transaction', () async {
    await collection.transaction(() async {
      await box.put('room', ['new', 'old']);
      // One uncached key makes it read both from the database.
      await box.getAll(['room', 'uncached']);
    });
    expect(await box.get('room'), ['new', 'old']);
  });

  test('getAllKeys keeps an added key and drops a deleted one', () async {
    await overlap(box.getAllKeys, () => box.put('second', ['new']), [
      'room',
      'second',
    ]);
    box.clearQuickAccessCache();
    await overlap(box.getAllKeys, () => box.delete('room'), ['second']);
  });

  test('no message is lost when the next one is added', () async {
    final opening = box.get('room');
    await collection.transaction(() => box.put('room', ['new', 'old']));
    await opening;
    await box.put('room', ['newer', ...?await box.get('room')]);
    box.clearQuickAccessCache();
    expect(await box.get('room'), ['newer', 'new', 'old']);
  });
}
