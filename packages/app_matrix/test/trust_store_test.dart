// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/storage.dart';

/// The tables of the last step, which the former versions do not have.
Future<void> dropKept(Database db) async {
  for (final table in [
    'kept_chats',
    'kept_keys',
    'kept_events',
    'kept_clock',
  ]) {
    await db.execute('DROP TABLE $table');
  }
}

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
      await trust.forgetDevice('TABLET');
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
      await db.execute('DROP TABLE refused_devices');
      await db.execute('DROP TABLE compared_devices');
      await dropKept(db);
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
      await db.execute('PRAGMA user_version = 6');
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
      await db.execute('DROP TABLE refused_devices');
      await db.execute('DROP TABLE compared_devices');
      await dropKept(db);
      await db.execute('PRAGMA user_version = 2');
    });
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      expect(trust.own(OwnNote.proven), 'key');
      expect(trust.attempt, isNull);
    });
  });

  test('devices listed before anybody was asked are asked for again', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      await trust.remember('@bob:example.test', 'first');
      await trust.addFullDevice('LAPTOP', 'key');
      // As a comparison alone left it.
      await db.execute('DROP TABLE refused_devices');
      await db.execute('DROP TABLE compared_devices');
      await dropKept(db);
      await db.execute('PRAGMA user_version = 3');
    });
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      expect(trust.identityOf('@bob:example.test'), 'first');
      expect(trust.isFullDevice('LAPTOP', 'key'), isFalse);
      expect(trust.isRefusedDevice('LAPTOP', 'key'), isFalse);
      expect(await db.query('full_devices'), isEmpty);
      // Now somebody was asked, and it stays.
      await trust.addFullDevice('LAPTOP', 'key');
    });
    await storage.inspect('matrix_trust', (db) async {
      final trust = await TrustStore.open(db);
      expect(trust.isFullDevice('LAPTOP', 'key'), isTrue);
    });
  });

  test('a device is on one list at most, by its ID and key', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    Future<void> use(Future<void> Function(TrustStore trust) work) => storage
        .inspect('matrix_trust', (db) async => work(await TrustStore.open(db)));
    void shows(TrustStore trust, {required bool isFull, required bool isNo}) {
      expect(trust.isFullDevice('LAPTOP', 'key'), isFull);
      expect(trust.isRefusedDevice('LAPTOP', 'key'), isNo);
      expect(trust.isRefusedDevice('LAPTOP', 'other key'), isFalse);
    }

    await use((trust) async {
      await trust.addFullDevice('LAPTOP', 'key');
      await trust.refuseDevice('LAPTOP', 'key');
      await trust.refuseDevice('LAPTOP', 'key');
      shows(trust, isFull: false, isNo: true);
    });
    await use((trust) async {
      shows(trust, isFull: false, isNo: true);
      // A new identity makes nobody forget it.
      await trust.clearFullDevices();
      shows(trust, isFull: false, isNo: true);
      await trust.addFullDevice('LAPTOP', 'key');
      shows(trust, isFull: true, isNo: false);
    });
    await use((trust) async {
      shows(trust, isFull: true, isNo: false);
      await trust.refuseDevice('LAPTOP', 'key');
      await trust.forgetDevice('LAPTOP');
    });
    await use((trust) async => shows(trust, isFull: false, isNo: false));
  });

  test('a no counts over a yes that is still being stored', () async {
    for (final (takesOff, isNo) in <(Future<void> Function(TrustStore), bool)>[
      ((trust) => trust.refuseDevice('LAPTOP', 'key'), true),
      ((trust) => trust.removeFullDevice('LAPTOP'), false),
      ((trust) => trust.forgetDevice('LAPTOP'), false),
      ((trust) => trust.clearFullDevices(), false),
    ]) {
      final storage = await Storage.temporary();
      addTearDown(storage.delete);
      await storage.inspect('matrix_trust', (db) async {
        final trust = await TrustStore.open(db);
        await Future.wait([
          trust.addFullDevice('LAPTOP', 'key'),
          takesOff(trust),
        ]);
        expect(trust.isFullDevice('LAPTOP', 'key'), isFalse);
        expect(trust.isRefusedDevice('LAPTOP', 'key'), isNo);
        expect(await db.query('full_devices'), isEmpty);
        // The last word counts, also if it is a yes again.
        await Future.wait([
          trust.addFullDevice('LAPTOP', 'key'),
          takesOff(trust),
          trust.addFullDevice('LAPTOP', 'key'),
        ]);
        expect(trust.isFullDevice('LAPTOP', 'key'), isTrue);
        expect(trust.isRefusedDevice('LAPTOP', 'key'), isFalse);
        expect(await db.query('full_devices'), hasLength(1));
      });
    }
  });

  test('a comparison is kept until a new identity or a sign-out', () async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    Future<void> use(Future<void> Function(TrustStore trust) work) => storage
        .inspect('matrix_trust', (db) async => work(await TrustStore.open(db)));
    await use((trust) async {
      await trust.noteCompared('LAPTOP', 'key');
      await trust.noteCompared('LAPTOP', 'key');
      await trust.noteCompared('PHONE', 'key');
      await trust.forgetDevice('PHONE');
      expect(trust.isComparedDevice('PHONE', 'key'), isFalse);
      // It says nothing about whose it is.
      expect(trust.isFullDevice('LAPTOP', 'key'), isFalse);
    });
    await use((trust) async {
      expect(trust.isComparedDevice('LAPTOP', 'key'), isTrue);
      expect(trust.isComparedDevice('LAPTOP', 'other key'), isFalse);
      expect(trust.isComparedDevice('PHONE', 'key'), isFalse);
      await trust.clearFullDevices();
      expect(trust.isComparedDevice('LAPTOP', 'key'), isFalse);
    });
    await use((trust) async {
      expect(trust.isComparedDevice('LAPTOP', 'key'), isFalse);
      await trust.noteCompared('LAPTOP', 'key');
      await trust.clear();
    });
    await use(
      (trust) async => expect(trust.isComparedDevice('LAPTOP', 'key'), isFalse),
    );
  });
}
