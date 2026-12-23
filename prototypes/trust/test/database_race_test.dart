// SPDX-License-Identifier: AGPL-3.0-or-later

// The class is not exported, but the defect it has reaches every timeline.
// ignore_for_file: implementation_imports
import 'dart:io';

import 'package:matrix/src/database/sqflite_box.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

/// Set by tool/test_patched.sh, which runs these tests with the correction in
/// patches/.
final patched = Platform.environment['TRUST_PATCHED'] == '1';

/// Shows why a message is sometimes missing after a restart. If a test fails
/// without the patch, the SDK has been fixed and the patch can go.
void main() {
  late BoxCollection collection;
  late Box<List> box;

  setUp(() async {
    sqfliteFfiInit();
    final database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(database.close);
    collection = await BoxCollection.open('test', {
      'timeline',
    }, sqfliteDatabase: database);
    box = collection.openBox<List>('timeline');
    await box.put('room', ['old']);
    box.clearQuickAccessCache(); // as after a restart
  });

  /// Checks [read] in the cache, and that the database itself is [correct].
  Future<void> check<T>(
    Future<T> Function() read, {
    required T stale,
    required T correct,
  }) async {
    expect(await read(), patched ? correct : stale, reason: 'from the cache');
    box.clearQuickAccessCache();
    expect(await read(), correct, reason: 'from the database');
  }

  test('get: a slow first read hides a newer value', () async {
    // The interface opens the chat while a sync adds a message.
    final opening = box.get('room');
    await collection.transaction(() => box.put('room', ['new', 'old']));
    await opening;
    await check(() => box.get('room'), stale: ['old'], correct: ['new', 'old']);
  });

  test('get: the next write then loses the hidden value for good', () async {
    final opening = box.get('room');
    await collection.transaction(() => box.put('room', ['new', 'old']));
    await opening;
    // The next message is added to the list and stored.
    await box.put('room', ['newer', ...?await box.get('room')]);
    box.clearQuickAccessCache();
    expect(
      await box.get('room'),
      patched ? ['newer', 'new', 'old'] : ['newer', 'old'],
    );
  });

  test('get: a slow first read brings a deleted value back', () async {
    final opening = box.get('room');
    await collection.transaction(() => box.delete('room'));
    await opening;
    await check(() => box.get('room'), stale: ['old'], correct: null);
  });

  test('getAll: a slow first read hides a newer value', () async {
    final opening = box.getAll(['room']);
    await collection.transaction(() => box.put('room', ['new', 'old']));
    await opening;
    await check(
      () => box.getAll(['room']),
      stale: [
        ['old'],
      ],
      correct: [
        ['new', 'old'],
      ],
    );
  });

  test('getAll: inside a transaction it hides the value just written', () async {
    // No overlap needed: one uncached key makes it read both from the database.
    await collection.transaction(() async {
      await box.put('room', ['new', 'old']);
      await box.getAll(['room', 'uncached']);
    });
    await check(() => box.get('room'), stale: ['old'], correct: ['new', 'old']);
  });

  test('getAllKeys: a slow first read misses an added key', () async {
    final opening = box.getAllKeys();
    await collection.transaction(() => box.put('second', ['new']));
    await opening;
    await check(box.getAllKeys, stale: ['room'], correct: ['room', 'second']);
  });

  test('getAllKeys: a slow first read keeps a deleted key', () async {
    final opening = box.getAllKeys();
    await collection.transaction(() => box.delete('room'));
    await opening;
    await check(box.getAllKeys, stale: ['room'], correct: <String>[]);
  });
}
