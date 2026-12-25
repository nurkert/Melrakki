// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/storage.dart';

void main() {
  test('keeps the first identity and the listed devices', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    Future<T> use<T>(Future<T> Function(TrustStore trust) work) => storage
        .inspect('matrix_trust', (db) async => work(await TrustStore.open(db)));

    await use((trust) async {
      await trust.remember('@bob:example.test', 'first');
      await trust.remember('@bob:example.test', 'second');
      await trust.addFullDevice('PHONE', 'key');
      await trust.addFullDevice('TABLET', 'key');
      await trust.removeFullDevice('TABLET');
    });
    await use((trust) async {
      expect(trust.identityOf('@bob:example.test'), 'first');
      expect(trust.isFullDevice('PHONE', 'key'), isTrue);
      // Another device that calls itself the same.
      expect(trust.isFullDevice('PHONE', 'other key'), isFalse);
      expect(trust.isFullDevice('TABLET', 'key'), isFalse);
      expect(trust.isFullDevice(null, null), isFalse);
      await trust.confirm('@bob:example.test', 'second');
      await trust.confirmSender('chat', 'session', '@bob:example.test');
      await trust.confirmSender('chat', 'session', '@mallory:example.test');
    });
    await use((trust) async {
      expect(trust.identityOf('@bob:example.test'), 'second');
      // Whoever passes a key on later is not its author.
      bool isFrom(String user) =>
          trust.isConfirmedSender('chat', 'session', user);
      expect(isFrom('@bob:example.test'), isTrue);
      expect(isFrom('@mallory:example.test'), isFalse);
      await trust.addFullDevice('LAPTOP', 'key');
      await trust.clearFullDevices();
      expect(trust.isFullDevice('LAPTOP', 'key'), isFalse);
    });
    await use((trust) async {
      expect(trust.isFullDevice('PHONE', 'key'), isFalse);
      expect(trust.isFullDevice('LAPTOP', 'key'), isFalse);
      await trust.clear();
    });
    await use((trust) async {
      expect(trust.identityOf('@bob:example.test'), isNull);
      expect(trust.isFullDevice('PHONE', 'key'), isFalse);
    });
  });

  test('a store from before own identities keeps what it knows', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      await trust.remember('@bob:example.test', 'first');
      // As the first version left it.
      await db.execute('DROP TABLE own_identity');
      await db.execute('DROP TABLE browser_sign_in');
      await db.execute('PRAGMA user_version = 1');
    });
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      expect(trust.identityOf('@bob:example.test'), 'first');
      expect(trust.own(OwnNote.proven), isNull);
      await trust.noteOwn(OwnNote.proven, 'key');
      await trust.noteOwn(OwnNote.pending, 'other');
      await trust.noteOwn(OwnNote.pending, null);
    });
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      expect(trust.own(OwnNote.proven), 'key');
      expect(trust.own(OwnNote.pending), isNull);
      await trust.clear();
      expect(trust.own(OwnNote.proven), isNull);
      // A newer app may have noted what this one does not understand.
      await db.execute('PRAGMA user_version = 4');
      await expectLater(TrustStore.open(db), throwsA(isA<AccountException>()));
    });
  });

  test('a store from before sign-ins in the browser goes on', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      await trust.noteOwn(OwnNote.proven, 'key');
      await db.execute('DROP TABLE browser_sign_in');
      await db.execute('PRAGMA user_version = 2');
    });
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      expect(trust.own(OwnNote.proven), 'key');
      expect(trust.attempt, isNull);
    });
  });
}
