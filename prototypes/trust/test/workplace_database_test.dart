// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/encryption/utils/ssss_cache.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';
import 'package:trust_prototype/guards.dart';
import 'package:trust_prototype/secret_search.dart';

/// The barrier in the database alone, without a client or a server.
void main() {
  const type = EventTypes.MegolmBackup;
  const secret = 'invented-secret';
  late Database database;

  setUp(() async {
    sqfliteFfiInit();
    database = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
  });
  tearDown(() => database.close());

  Future<SSSSCache?> storeAndRead(MatrixSdkDatabase store) async {
    await store.open();
    await store.storeSSSSCache(type, 'key', 'ciphertext', secret);
    return store.getSSSSCache(type);
  }

  test('control: the SDK database stores and returns a secret', () async {
    final store = await MatrixSdkDatabase.init('trust', database: database);
    expect((await storeAndRead(store))?.content, secret);
    expect(await dumpDatabase(database), contains(secret));
  });

  test('the workplace database does not store a secret', () async {
    final store = WorkplaceDatabase('trust', database: database);
    expect(await storeAndRead(store), isNull);
    expect(await dumpDatabase(database), isNot(contains(secret)));
  });

  test(
    'the workplace database does not return a secret already there',
    () async {
      await storeAndRead(
        await MatrixSdkDatabase.init('trust', database: database),
      );
      final store = WorkplaceDatabase('trust', database: database);
      await store.open();
      expect(await store.getSSSSCache(type), isNull);
    },
  );
}
