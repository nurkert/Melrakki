// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'file_key_store.dart';
import 'vault_child.dart';

/// Refuses every deletion, like a Keychain without permission.
class StubbornKeyStore extends FileKeyStore {
  StubbornKeyStore(super.directory);

  @override
  Future<void> delete(String name) async =>
      throw const FileSystemException('refused');
}

/// Its entries cannot be decrypted any more, as if Android had lost the key.
class UnreadableKeyStore extends FileKeyStore {
  UnreadableKeyStore(super.directory);

  bool _lost = true;

  @override
  Future<Set<String>> names() async =>
      _lost ? throw const FormatException('invented') : await super.names();

  @override
  Future<void> deleteAll() async {
    _lost = false;
    await super.deleteAll();
  }
}

/// A prompt for biometrics that stays open until [answer] completes.
class WaitingKeyStore extends FileKeyStore {
  WaitingKeyStore(super.directory);

  final asked = Completer<void>();
  final answer = Completer<void>();

  @override
  Future<String?> readGuarded(String name) async {
    final value = await super.readGuarded(name);
    asked.complete();
    await answer.future;
    return value;
  }
}

/// Counts the copies of the vault key that are not destroyed yet.
class CountedKey implements SecureKey {
  CountedKey(this._key, this._alive) {
    _alive.add(this);
  }

  final SecureKey _key;
  final Set<CountedKey> _alive;

  @override
  int get length => _key.length;

  @override
  CountedKey copy() => CountedKey(_key.copy(), _alive);

  @override
  T runUnlockedSync<T>(SecureCallbackFn<T> callback, {bool writable = false}) {
    // The library would touch freed memory.
    if (!_alive.contains(this)) throw StateError('used after its end');
    return _key.runUnlockedSync(callback, writable: writable);
  }

  @override
  void dispose() {
    _alive.remove(this);
    _key.dispose();
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late final SodiumSumo sodium;
  late Directory root;
  late FileKeyStore keyStore;
  late DateTime now;

  setUpAll(() async => sodium = await SodiumSumoInit.init());
  setUp(() {
    root = Directory.systemTemp.createTempSync('vault-');
    keyStore = keyStoreIn(root);
    now = DateTime.utc(2030);
  });
  tearDown(() => root.deleteSync(recursive: true));

  Vault open({FileKeyStore? store, bool withSystem = true}) {
    final system = store ?? keyStore;
    final directory = Directory('${root.path}/vault');
    final files = FileSlotStore(directory);
    return Vault(
      sodium: sodium,
      directory: directory,
      slots: withSystem
          ? SplitSlotStore(files: files, system: SystemSlotStore(system))
          : files,
      deviceKeys: withSystem ? SystemDeviceKeys(sodium, system) : null,
      cost: PassphraseCost.minimum,
      now: () => now,
    );
  }

  List<String> vaultFiles() => [
    for (final f in Directory('${root.path}/vault').listSync())
      f.uri.pathSegments.last,
  ];
  Matcher notOpened(Slot slot, SlotFailure failure) => throwsA(
    isA<SlotNotOpened>()
        .having((e) => e.slot, 'slot', slot)
        .having((e) => e.failure, 'failure', failure),
  );
  Future<String> noteOf(VaultSession session) async {
    final db = await session.openDatabase(VaultSession.mainDatabase);
    return (await db.query('notes')).single['text']! as String;
  }

  group('creating', () {
    test('nothing is stored before the recovery key is confirmed', () async {
      final vault = open();
      final key = vault.newRecoveryKey();
      expect(key.confirm('not it'), isNull);
      expect(key.confirm(vault.newRecoveryKey().text), isNull);
      expect(key.confirm(' ${key.text.toLowerCase()}\n'), isNotNull);
      expect(await vault.isCreated(), isFalse);
      expect(remains(root), isEmpty);
    });

    test('every slot opens the same content', () async {
      final session = await createIn(open());
      final db = await session.openDatabase(VaultSession.mainDatabase);
      await db.execute('CREATE TABLE notes (text TEXT)');
      await db.insert('notes', {'text': marker});
      await session.lock();
      for (final unlock in <Future<VaultSession> Function(Vault)>[
        (v) => v.unlockWithDevice(),
        (v) => v.unlockWithPassphrase(oldPassphrase),
        (v) => v.unlockWithRecoveryKey(oldRecoveryKey),
      ]) {
        final again = await unlock(open());
        expect(await noteOf(again), marker);
        await again.lock();
      }
    });

    test('the passphrase slot is not among the files', () async {
      await (await createIn(open())).lock();
      expect(vaultFiles(), containsAll(['device.slot', 'recovery.slot']));
      expect(vaultFiles().where((f) => f.contains('passphrase')), isEmpty);
      expect(keyStore.files, contains('passphrase.1'));
    });

    test('a passphrase is mandatory without a device slot', () async {
      final key = confirmed(oldRecoveryKey);
      await expectLater(open().create(recoveryKey: key), throwsArgumentError);
      final linux = open(withSystem: false);
      await expectLater(
        linux.create(recoveryKey: key, deviceSlot: true),
        throwsArgumentError,
      );
      await expectLater(
        linux.create(recoveryKey: key, passphrase: ''),
        throwsArgumentError,
      );
      expect(remains(root), isEmpty);
      final session = await linux.create(
        recoveryKey: key,
        passphrase: oldPassphrase,
      );
      expect(session.renewDeviceSlot, throwsStateError);
      await session.lock();
      expect(vaultFiles(), contains('passphrase.slot'));
      await expectLater(
        linux.unlockWithDevice(),
        notOpened(Slot.device, SlotFailure.missing),
      );
    });

    test('fails and leaves nothing if biometrics release no key', () async {
      keyStore.releases = false;
      final vault = open();
      await expectLater(
        vault.create(recoveryKey: confirmed(oldRecoveryKey), deviceSlot: true),
        notOpened(Slot.device, SlotFailure.unavailable),
      );
      expect(await vault.isCreated(), isFalse);
      expect(keyStore.files, isEmpty);
      expect(Directory('${root.path}/vault').existsSync(), isFalse);
    });

    test('says why it failed even if the cleanup fails as well', () async {
      final vault = open(
        store: StubbornKeyStore(Directory('${root.path}/keychain'))
          ..releases = false,
      );
      await expectLater(
        vault.create(recoveryKey: confirmed(oldRecoveryKey), deviceSlot: true),
        notOpened(Slot.device, SlotFailure.unavailable),
      );
      expect(await vault.isCreated(), isFalse);
      expect(keyStore.files, isNotEmpty);
      expect(await open().isCreated(), isFalse);
      expect(keyStore.files, isEmpty);
    });

    test('is filled before any key is stored', () async {
      final session = await open().create(
        recoveryKey: confirmed(oldRecoveryKey),
        passphrase: oldPassphrase,
        fill: (main) async {
          expect(keyStore.files, isEmpty);
          expect(File('${root.path}/vault.unfinished').existsSync(), isTrue);
          await main.execute('CREATE TABLE notes (text TEXT)');
          await main.insert('notes', {'text': 'from the start'});
        },
      );
      await session.lock();
      final again = await open().unlockWithPassphrase(oldPassphrase);
      expect(await noteOf(again), 'from the start');
      await again.lock();
    });

    test('has what it is filled with in the file itself', () async {
      final session = await open().create(
        recoveryKey: confirmed(oldRecoveryKey),
        passphrase: oldPassphrase,
        fill: (main) async {
          await main.execute('CREATE TABLE notes (text TEXT)');
          await main.insert('notes', {'text': 'from the start'});
        },
      );
      // As if the program were killed now and the log beside it lost.
      final file = File('${root.path}/vault/${VaultSession.mainDatabase}');
      final left = file.readAsBytesSync();
      await session.lock();
      file.writeAsBytesSync(left);
      expect(File('${file.path}-wal').existsSync(), isFalse);
      final again = await open().unlockWithPassphrase(oldPassphrase);
      expect(await noteOf(again), 'from the start');
      await again.lock();
    });

    test('does not exist if it cannot be filled', () async {
      final vault = open();
      await expectLater(
        vault.create(
          recoveryKey: confirmed(oldRecoveryKey),
          passphrase: oldPassphrase,
          fill: (_) async => throw const FormatException('invented'),
        ),
        throwsFormatException,
      );
      expect(await vault.isCreated(), isFalse);
      expect(remains(root), everyElement(endsWith('keychain')));
      expect(keyStore.files, isEmpty);
      await (await createIn(vault)).lock();
    });

    test('does not replace a vault', () async {
      await (await createIn(open())).lock();
      await expectLater(createIn(open()), throwsStateError);
      await (await open().unlockWithDevice()).lock();
    });

    test('clears key store entries that outlived the files', () async {
      await (await createIn(open())).lock();
      Directory('${root.path}/vault').deleteSync(recursive: true);
      final before = keyStore.files;
      await (await createIn(open())).lock();
      expect(keyStore.files, hasLength(before.length));
      expect(keyStore.files.toSet(), isNot(before.toSet()));
    });
  });

  test('says which ways in are set up, also after a restart', () async {
    expect(await open().waysIn(), isEmpty);
    await (await createIn(open())).lock();
    expect(await open().waysIn(), {
      Slot.device,
      Slot.passphrase,
      Slot.recovery,
    });
  });

  test('looking for a vault while one is created disturbs nothing', () async {
    final vault = open();
    final creating = createIn(vault);
    // Again and again until it is done: at every one of its steps.
    var done = false;
    unawaited(creating.whenComplete(() => done = true));
    final answers = <Future<bool>>[];
    while (!done) {
      answers.add(vault.isCreated());
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await expectLater(createIn(vault), throwsStateError);
    final session = await creating;
    expect(answers, isNotEmpty);
    expect(await Future.wait(answers), everyElement(isTrue));
    expect(session.isOpen, isTrue);
    await session.lock();
    await (await vault.unlockWithDevice()).lock();
  });

  group('opening', () {
    test('without a vault says that the slot is missing', () async {
      await expectLater(
        open().unlockWithPassphrase(oldPassphrase),
        notOpened(Slot.passphrase, SlotFailure.missing),
      );
      expect(remains(root), isEmpty);
    });

    test('wrong passphrases are delayed, also after a restart', () async {
      await (await createIn(open())).lock();
      for (var i = 0; i < 5; i++) {
        await expectLater(
          open().unlockWithPassphrase('wrong'),
          notOpened(Slot.passphrase, SlotFailure.rejected),
        );
      }
      await expectLater(
        open().unlockWithPassphrase(oldPassphrase),
        throwsA(
          isA<TooManyAttempts>()
              .having((e) => e.wait, 'wait', const Duration(seconds: 5))
              .having((e) => '$e', 'text', 'TooManyAttempts(5 s)'),
        ),
      );
      now = now.add(const Duration(seconds: 5));
      await (await open().unlockWithPassphrase(oldPassphrase)).lock();
      await expectLater(
        open().unlockWithPassphrase('wrong'),
        notOpened(Slot.passphrase, SlotFailure.rejected),
      );
      await (await open().unlockWithPassphrase(oldPassphrase)).lock();
    });

    test('says how long to wait before a passphrase is typed', () async {
      final vault = open();
      await (await createIn(vault)).lock();
      expect(await vault.passphraseWait(), Duration.zero);
      for (var i = 0; i < 5; i++) {
        await expectLater(
          vault.unlockWithPassphrase('wrong'),
          throwsA(isA<SlotNotOpened>()),
        );
      }
      expect(await open().passphraseWait(), greaterThan(Duration.zero));
    });

    test('the other ways in are never delayed and end the delay', () async {
      await (await createIn(open())).lock();
      for (var i = 0; i < 5; i++) {
        await expectLater(
          open().unlockWithPassphrase('wrong'),
          throwsA(isA<SlotNotOpened>()),
        );
      }
      await (await open().unlockWithRecoveryKey(oldRecoveryKey)).lock();
      await (await open().unlockWithPassphrase(oldPassphrase)).lock();
    });

    test('a wrong passphrase counts before it is tried', () async {
      await (await createIn(open())).lock();
      final counter = File('${root.path}/vault/attempts.json');
      final counted = <bool>[];
      final vault = Vault(
        sodium: sodium,
        directory: counter.parent,
        slots: SplitSlotStore(
          files: FileSlotStore(counter.parent),
          system: ObservedSlotStore(
            SystemSlotStore(keyStore),
            onRead: (_) => counted.add(counter.existsSync()),
          ),
        ),
        cost: PassphraseCost.minimum,
      );
      await expectLater(
        vault.unlockWithPassphrase('wrong'),
        throwsA(isA<SlotNotOpened>()),
      );
      expect(counted, [true]);
    });

    test('works even if the counter cannot be reset', () async {
      await (await createIn(open())).lock();
      // A directory with content cannot be deleted like a file.
      Directory('${root.path}/vault/attempts.json/x')
          .createSync(recursive: true);
      final vault = open();
      final session = await vault.unlockWithRecoveryKey(oldRecoveryKey);
      expect(session.isOpen, isTrue);
      await session.lock();
      await (await vault.unlockWithRecoveryKey(oldRecoveryKey)).lock();
    });

    test('a second time while open is refused', () async {
      final vault = open();
      final session = await createIn(vault);
      await expectLater(vault.unlockWithDevice(), throwsStateError);
      expect(session.isOpen, isTrue);
      await session.lock();
      await (await vault.unlockWithDevice()).lock();
    });
  });

  group('changing', () {
    test('after changed biometrics the device slot is renewed', () async {
      await (await createIn(open())).lock();
      keyStore.releases = false;
      await expectLater(
        open().unlockWithDevice(),
        notOpened(Slot.device, SlotFailure.unavailable),
      );
      final vault = open();
      final session = await vault.unlockWithPassphrase(oldPassphrase);
      keyStore.releases = true;
      await session.renewDeviceSlot();
      await session.lock();
      await (await vault.unlockWithDevice()).lock();
      expect(keyStore.files.where((f) => f.startsWith('device')), hasLength(2));
    });

    test('a renewal the person cancels leaves the old slot', () async {
      final session = await createIn(open());
      keyStore.releases = false;
      await expectLater(
        session.renewDeviceSlot(),
        notOpened(Slot.device, SlotFailure.unavailable),
      );
      await session.lock();
      keyStore.releases = true;
      await (await open().unlockWithDevice()).lock();
    });

    test('changes at the same time do not get in each other\'s way', () async {
      for (final withSystem in [true, false]) {
        final vault = open(withSystem: withSystem);
        final session = await vault.create(
          recoveryKey: confirmed(oldRecoveryKey),
          passphrase: oldPassphrase,
        );
        await Future.wait([
          for (var i = 0; i < 8; i++) session.changePassphrase(newPassphrase),
        ]);
        await session.lock();
        await (await vault.unlockWithPassphrase(newPassphrase)).lock();
        await vault.erase();
      }
    });

    test('new passphrase and recovery key replace the old ones', () async {
      final session = await createIn(open());
      expect(() => session.changePassphrase(''), throwsArgumentError);
      await session.changePassphrase(newPassphrase);
      await session.replaceRecoveryKey(confirmed(newRecoveryKey));
      await session.lock();
      await expectLater(
        open().unlockWithPassphrase(oldPassphrase),
        notOpened(Slot.passphrase, SlotFailure.rejected),
      );
      await expectLater(
        open().unlockWithRecoveryKey(oldRecoveryKey),
        notOpened(Slot.recovery, SlotFailure.rejected),
      );
      await (await open().unlockWithPassphrase(newPassphrase)).lock();
      await (await open().unlockWithRecoveryKey(newRecoveryKey)).lock();
    });
  });

  group('locking', () {
    test('finishes work, closes, drops the key, then calls back', () async {
      final session = await createIn(open());
      final db = await session.openDatabase(VaultSession.mainDatabase);
      final second = await session.openDatabase('other.db');
      final order = <String>[];
      session
        ..addUnfinishedWork(() async {
          order.add('work, open: ${db.isOpen}, locked: ${session.isLocked}');
          await db.execute('CREATE TABLE sent (id INTEGER)');
        })
        ..addAfterLock(() async {
          order.add('after, open: ${db.isOpen || second.isOpen}');
          expect(() => session.changePassphrase('x'), throwsStateError);
          expect(session.renewDeviceSlot, throwsStateError);
          await expectLater(
            session.openDatabase(VaultSession.mainDatabase),
            throwsStateError,
          );
        });
      await Future.wait([session.lock(), session.lock()]);
      expect(order, ['work, open: true, locked: true', 'after, open: false']);
      final again = await open().unlockWithDevice();
      final kept = await again.openDatabase(VaultSession.mainDatabase);
      expect(await kept.query('sent'), isEmpty);
      await again.lock();
    });

    test('work that hangs or fails delays it by two seconds at most', () async {
      final session = await createIn(open());
      final db = await session.openDatabase(VaultSession.mainDatabase);
      await db.execute('CREATE TABLE notes (text TEXT)');
      var called = 0;
      session
        ..addUnfinishedWork(() => throw StateError('invented'))
        ..addUnfinishedWork(
          () => db.transaction((change) async {
            await change.insert('notes', {'text': marker});
            await Completer<void>().future;
          }),
        )
        ..addAfterLock(() async => called++)
        ..addAfterLock(() => throw StateError('invented'));
      final watch = Stopwatch()..start();
      await session.lock();
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
      expect(called, 1);
      // SQLite deletes these when the last connection really closes.
      expect(vaultFiles().where((f) => f.contains('.db-')), isEmpty);
      final again = await open().unlockWithDevice();
      final kept = await again.openDatabase(VaultSession.mainDatabase);
      expect(await kept.query('notes'), isEmpty, reason: 'rolled back');
      await again.lock();
    });

    test('a callback after the lock that hangs cannot stop it', () async {
      final session = await createIn(open());
      session.addAfterLock(() => Completer<void>().future);
      await session.lock().timeout(const Duration(seconds: 3));
      await (await open().unlockWithDevice()).lock();
    });

    test('waits for a passphrase that is being changed', () async {
      final session = await createIn(open());
      final change = session.changePassphrase(newPassphrase);
      await session.lock();
      await change;
      await (await open().unlockWithPassphrase(newPassphrase)).lock();
    });

    test('destroys the key and every copy before it calls back', () async {
      final directory = Directory('${root.path}/vault')..createSync();
      final alive = <CountedKey>{};
      final session = VaultSession(
        directory: directory,
        key: CountedKey(sodium.secureRandom(32), alive),
        slots: KeySlots(sodium, RevocableSlotStore(FileSlotStore(directory))),
        deviceKeys: null,
        cost: PassphraseCost.minimum,
      );
      await session.openDatabase(VaultSession.mainDatabase);
      expect(alive, hasLength(1));
      final changes = [
        session.changePassphrase(oldPassphrase),
        session.changePassphrase(newPassphrase),
      ];
      expect(alive, hasLength(3));
      int? left;
      session.addAfterLock(() async => left = alive.length);
      await session.lock();
      expect(left, 0);
      await session.released;
      await Future.wait(changes);
    });

    test('says when a statement that outlasts the lock has ended', () async {
      final directory = Directory('${root.path}/vault')..createSync();
      final alive = <CountedKey>{};
      final session = VaultSession(
        directory: directory,
        key: CountedKey(sodium.secureRandom(32), alive),
        slots: KeySlots(sodium, RevocableSlotStore(FileSlotStore(directory))),
        deviceKeys: null,
        cost: PassphraseCost.minimum,
      );
      final db = await session.openDatabase(VaultSession.mainDatabase);
      // The statement waits inside SQLite until this test releases the file.
      final other = sqlite3.open('${root.path}/other')
        ..execute('CREATE TABLE t (id INTEGER)');
      addTearDown(other.close); // Lets the statement go if this fails.
      await db.execute("ATTACH '${root.path}/other' AS other KEY ''");
      // The longest there is: SQLCipher's build for Linux gives up about 75
      // times earlier than asked.
      await db.rawQuery('PRAGMA busy_timeout = 2147483647');
      other.execute('BEGIN EXCLUSIVE');
      final statement = db
          .execute('INSERT INTO other.t VALUES (1)')
          .then((_) {}, onError: (_) {});
      await pumpEventQueue(); // Now the statement is on its way.
      // Waits behind the statement and still needs the key afterwards.
      final late = session.openDatabase('late.db');
      var released = false;
      unawaited(session.released.whenComplete(() => released = true));
      await session.lock();
      expect(released, isFalse);
      expect(alive, isNotEmpty);
      other.execute('COMMIT');
      await session.released;
      expect(alive, isEmpty);
      expect(vaultFiles().where((f) => f.contains('.db-')), isEmpty);
      expect((await late).isOpen, isFalse);
      await statement;
    });

    test('a database that is just opening is closed too', () async {
      final session = await createIn(open());
      final opening = session.openDatabase('late.db');
      await session.lock();
      expect((await opening).isOpen, isFalse);
    });

    test('suspending closes the files, resuming needs no secret', () async {
      final session = await createIn(open());
      final db = await session.openDatabase(VaultSession.mainDatabase);
      await db.execute('CREATE TABLE notes (text TEXT)');
      await db.insert('notes', {'text': marker});
      await session.suspend();
      expect(db.isOpen, isFalse);
      expect(session.isOpen, isFalse);
      expect(vaultFiles().where((f) => f.endsWith('-wal')), isEmpty);
      await expectLater(session.openDatabase('app.db'), throwsStateError);
      await session.resume();
      expect(await noteOf(session), marker);
      await session.suspend();
      await session.lock();
      await session.resume();
      expect(session.isOpen, isFalse);
    });

    test('afterwards no file contains text, passphrase or key', () async {
      final session = await createIn(open());
      final db = await session.openDatabase(VaultSession.mainDatabase);
      await db.execute('CREATE TABLE notes (text TEXT)');
      await db.insert('notes', {'text': marker});
      await session.changePassphrase(newPassphrase);
      await session.lock();
      final files = root.listSync(recursive: true).whereType<File>();
      expect(files, isNotEmpty);
      for (final file in files) {
        final content = latin1.decode(file.readAsBytesSync());
        for (final secret in [
          marker,
          oldPassphrase,
          newPassphrase,
          oldRecoveryKey,
          'SQLite format 3',
        ]) {
          expect(content, isNot(contains(secret)), reason: file.path);
        }
      }
    });

    test('a database that does not open can be tried again', () async {
      final session = await createIn(open());
      final file = File('${root.path}/vault/bad.db')
        ..writeAsBytesSync(List.filled(8192, 7));
      await expectLater(
        session.openDatabase('bad.db'),
        throwsA(isA<DatabaseNotOpened>()),
      );
      file.deleteSync();
      expect(await session.openDatabase('bad.db'), isA<Database>());
      await session.lock();
    });
  });

  group('a file that can be made again', () {
    test('is replaced by an empty one with the same key', () async {
      final session = await createIn(open());
      final old = await session.openDatabase('index');
      await old.execute('CREATE TABLE notes (text TEXT)');
      final next = await session.replaceDatabase('index');
      expect(old.isOpen, isFalse);
      expect(await next.query('sqlite_master'), isEmpty);
      expect(await session.openDatabase('index'), same(next));
      // Two at once, and one that was never opened or is damaged.
      await Future.wait([
        session.replaceDatabase('index'),
        session.replaceDatabase('index'),
      ]);
      expect((await session.openDatabase('index')).isOpen, isTrue);
      File('${root.path}/vault/bad').writeAsBytesSync(List.filled(8192, 7));
      await expectLater(
        session.openDatabase('bad'),
        throwsA(isA<DatabaseNotOpened>()),
      );
      expect((await session.replaceDatabase('bad')).isOpen, isTrue);
      expect(
        () => session.replaceDatabase(VaultSession.mainDatabase),
        throwsArgumentError,
      );
      await session.lock();
      expect(() => session.replaceDatabase('index'), throwsStateError);
    });

    test('is closed by a lock that comes meanwhile', () async {
      final session = await createIn(open());
      await session.openDatabase('index');
      final replacing = session.replaceDatabase('index');
      await session.lock();
      await session.released;
      expect((await replacing).isOpen, isFalse);
    });

    test('one that cannot be replaced can be tried again', () async {
      final session = await createIn(open());
      // A folder in its place.
      final folder = Directory('${root.path}/vault/index')..createSync();
      await expectLater(session.replaceDatabase('index'), throwsA(anything));
      folder.deleteSync();
      expect((await session.replaceDatabase('index')).isOpen, isTrue);
      await session.lock();
    });

    test(
      'a search index keeps no plain text and closes with the vault',
      () async {
        final session = await createIn(open());
        final index = await session.openSearchIndex('search');
        await index.apply([
          SearchDocument(
            place: 'chat',
            item: 'one',
            senderId: 'somebody',
            time: now,
            text: marker,
          ),
        ], []);
        expect(await index.find(SearchQuery(marker), limit: 1), hasLength(1));
        void expectNoPlainText() {
          for (final file in root.listSync(recursive: true).whereType<File>()) {
            final content = latin1.decode(file.readAsBytesSync()).toLowerCase();
            for (final word in SearchText.index(
              marker,
            ).words.trim().split(' ')) {
              expect(content, isNot(contains(word)), reason: file.path);
            }
          }
        }

        expectNoPlainText();
        await session.lock();
        expectNoPlainText();
        await expectLater(
          index.find(SearchQuery(marker), limit: 1),
          throwsA(isA<SearchIndexException>()),
        );
      },
    );
  });

  group('erasing', () {
    test('destroys the key slots before anything else', () async {
      await (await createIn(open())).lock();
      final directory = Directory('${root.path}/vault');
      final order = <(Slot, bool)>[];
      final files = FileSlotStore(directory);
      await Vault(
        sodium: sodium,
        directory: directory,
        slots: ObservedSlotStore(
          SplitSlotStore(files: files, system: SystemSlotStore(keyStore)),
          onDelete: (slot) => order.add((
            slot,
            File('${directory.path}/${VaultSession.mainDatabase}').existsSync(),
          )),
        ),
      ).erase();
      expect(order, [for (final slot in Slot.values) (slot, true)]);
    });

    test('takes the search index along, also while it is written', () async {
      final vault = open();
      final session = await createIn(vault);
      final index = await session.openSearchIndex('search');
      final writing = index.apply([
        for (var i = 0; i < 200; i++)
          SearchDocument(
            place: 'chat',
            item: '$i',
            senderId: 'somebody',
            time: now,
            text: marker,
          ),
      ], []);
      writing.ignore();
      await vault.erase();
      await writing.onError((_, _) {});
      expect(
        root.listSync(recursive: true).where((f) => f.path.contains('search')),
        isEmpty,
      );
    });

    test('a passphrase that is being changed leaves no slot', () async {
      final vault = open();
      final session = await createIn(vault);
      final change = expectLater(
        session.changePassphrase(newPassphrase),
        throwsStateError,
      );
      await vault.erase();
      await change;
      await session.released;
      expect(keyStore.files, isEmpty);
    });

    test('a write that has begun is waited for', () async {
      final writing = Completer<void>();
      final finish = Completer<void>();
      final directory = Directory('${root.path}/vault');
      var hold = false;
      final vault = Vault(
        sodium: sodium,
        directory: directory,
        slots: ObservedSlotStore(
          SplitSlotStore(
            files: FileSlotStore(directory),
            system: SystemSlotStore(keyStore),
          ),
          onWrite: (_) async {
            if (!hold) return;
            writing.complete();
            await finish.future;
          },
        ),
        cost: PassphraseCost.minimum,
      );
      final session = await vault.create(
        recoveryKey: confirmed(oldRecoveryKey),
        passphrase: oldPassphrase,
      );
      hold = true;
      final change = session.changePassphrase(newPassphrase);
      await writing.future;
      final erasing = vault.erase();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      finish.complete();
      await erasing;
      await change;
      expect(keyStore.files, isEmpty);
    });

    test('a prompt still open cannot bring anything back', () async {
      final waiting = WaitingKeyStore(Directory('${root.path}/keychain'));
      final vault = open(store: waiting);
      final session = await vault.create(
        recoveryKey: confirmed(oldRecoveryKey),
        passphrase: oldPassphrase,
      );
      final renewal = expectLater(session.renewDeviceSlot(), throwsStateError);
      await waiting.asked.future;
      await vault.erase();
      waiting.answer.complete();
      await renewal;
      expect(keyStore.files, isEmpty);
      expect(await vault.isCreated(), isFalse);
    });

    test('while a passphrase is tried, the vault does not open', () async {
      final vault = open();
      await (await createIn(vault)).lock();
      final unlocking = expectLater(
        vault.unlockWithPassphrase(oldPassphrase),
        throwsA(isA<Exception>()),
      );
      // The key is being derived now.
      final counter = File('${root.path}/vault/attempts.json');
      while (!counter.existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await vault.erase();
      await unlocking;
      expect(await vault.isCreated(), isFalse);
      await (await createIn(vault)).lock();
    });

    test('works if the key store cannot read its entries', () async {
      await (await createIn(open())).lock();
      final vault = open(
        store: UnreadableKeyStore(Directory('${root.path}/keychain')),
      );
      await vault.erase();
      expect(keyStore.files.where((f) => !f.endsWith('.guarded')), isEmpty);
      await (await createIn(vault)).lock();
      await (await vault.unlockWithPassphrase(oldPassphrase)).lock();
    });

    test('locks and removes everything; a new vault can follow', () async {
      final vault = open();
      final session = await createIn(vault);
      await vault.erase();
      expect(session.isLocked, isTrue);
      expect(keyStore.files, isEmpty);
      expect(await vault.isCreated(), isFalse);
      expect(remains(root), everyElement(endsWith('keychain')));
      await (await createIn(vault)).lock();
    });

    test('a step that fails stops no other and is tried again', () async {
      await (await createIn(open())).lock();
      final stubborn = open(
        store: StubbornKeyStore(Directory('${root.path}/keychain')),
      );
      await expectLater(stubborn.erase(), throwsA(isA<FileSystemException>()));
      expect(Directory('${root.path}/vault').existsSync(), isFalse);
      expect(await stubborn.isCreated(), isFalse);
      expect(keyStore.files, isNotEmpty);
      expect(await open().isCreated(), isFalse);
      expect(keyStore.files, isEmpty);
    });
  });

  test('the vault directory is excluded from backups', () async {
    await (await createIn(open())).lock();
    final directory = Directory('${root.path}/vault');
    if (Platform.isMacOS) {
      final result = Process.runSync('xattr', ['-l', directory.path]);
      expect(result.stdout, contains('com_apple_backup_excludeItem'));
      expect(
        () => excludeFromBackup(Directory('${root.path}/missing')),
        throwsA(isA<FileSystemException>()),
      );
    } else {
      excludeFromBackup(directory); // Nothing to set, and no failure.
    }
  });
}
