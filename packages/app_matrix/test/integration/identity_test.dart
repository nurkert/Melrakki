// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/meddler.dart';
import '../support/storage.dart';

/// Against a real server: sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];
  final others = <Client>[];

  setUpAll(loadLibrary);
  tearDown(() async {
    for (final account in accounts) {
      await account.close();
    }
    for (final other in others) {
      await other.dispose();
    }
    for (final storage in storages) {
      storage.delete();
    }
    accounts.clear();
    others.clear();
    storages.clear();
  });

  Future<MatrixAccount> signIn(
    String user, {
    Storage? storage,
    Meddler? line,
  }) async {
    if (storage == null) {
      storage = await Storage.temporary();
      storages.add(storage);
    }
    final account = await storage.openAccount(httpClient: line);
    accounts.add(account);
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    return account;
  }

  Future<Client> otherOf(String user) async {
    final client = await otherDevice(user);
    others.add(client);
    return client;
  }

  String idOf(MatrixAccount account) => account.identity!.userId;

  Future<(ChatTimeline, ChatTimeline)> newChat(
    MatrixAccount from,
    MatrixAccount to,
  ) async {
    final id = await from.createChat([idOf(to)]);
    await enter(to.sdkClient!, RoomId(id));
    return (await from.openTimeline(id), await to.openTimeline(id));
  }

  /// Everything the server has that makes up an identity.
  Future<String> identityOnServer(MatrixAccount account) async {
    final client = account.sdkClient!;
    final keys = await client.queryKeys({client.userID!: []});
    final data = <String, Object?>{};
    for (final type in [
      EventTypes.CrossSigningMasterKey,
      EventTypes.CrossSigningSelfSigning,
      EventTypes.CrossSigningUserSigning,
      EventTypes.MegolmBackup,
      EventTypes.SecretStorageDefaultKey,
    ]) {
      try {
        data[type] = await client.getAccountData(client.userID!, type);
      } on MatrixException catch (e) {
        data[type] = e.errcode;
      }
    }
    String? version;
    try {
      version = (await client.getRoomKeysVersionCurrent()).version;
    } on MatrixException catch (e) {
      version = e.errcode;
    }
    return '${keys.masterKeys?.values.map((k) => k.publicKey)} $data $version';
  }

  /// Both users look at their screens and see the same. Where a device asks
  /// whose the other one is, it is the user's.
  Future<void> compare(IdentityComparison a, IdentityComparison b) async {
    await a.reaches(ComparisonState.comparing);
    await b.reaches(ComparisonState.comparing);
    expect(a.pictures, hasLength(7));
    expect(a.pictures, b.pictures);
    await a.answer(isSame: true);
    await b.answer(isSame: true);
    await a.reaches(ComparisonState.confirmed);
    await b.reaches(ComparisonState.confirmed);
    for (final side in [a, b]) {
      if (side.asksOwner) await side.setOwner(isMine: true);
    }
  }

  Future<Message> readsOld(
    MatrixAccount account,
    String chat,
    String text, [
    Delivery? delivery,
  ]) async {
    final timeline = await account.openTimeline(chat);
    await timeline.loadOlder();
    return timeline.message(text, delivery);
  }

  test('the first sign-in creates an identity, others are safe', () async {
    final alice = await signIn(await register('alice'));
    await alice.ownIdentity.reaches(IdentityState.missing);
    expect(alice.identityKey, isNull);
    final before = await identityOnServer(alice);

    // Nothing happens until the key was written down.
    final setup = await alice.ownIdentity.begin();
    final key = setup.recoveryKey;
    expect(key.replaceAll(' ', ''), hasLength(48));
    expect(await identityOnServer(alice), before);
    await expectLater(
      setup.finish('Es wrong', approve: byPassword),
      failsWith(AccountFailure.wrongRecoveryKey),
    );
    expect(await identityOnServer(alice), before);
    expect(setup.isOver, isFalse);

    // As the user types it, or in the groups of our sheet.
    await setup.finish(key.replaceAll(' ', '-'), approve: byPassword);
    expect(alice.ownIdentity.status.isComplete, isTrue);
    expect(alice.ownIdentity.status.shownKey, ShownKey.none);
    // Whoever reads the memory later must not find it.
    expect(setup.isOver, isTrue);
    expect(() => setup.recoveryKey, failsWith(AccountFailure.wrongState));
    expect(alice.identityKey, isNotNull);
    await alice.ownIdentity.shows((s) => s.backup == BackupState.active);
    await expectLater(
      alice.ownIdentity.begin(),
      failsWith(AccountFailure.identityExists),
    );
    await expectLater(
      setup.finish(key, approve: byPassword),
      failsWith(AccountFailure.wrongState),
    );
  });

  test('a second device confirms by key and reads old messages', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    final key = await alice.createIdentity();
    final bob = await signIn(await register('bob'));
    await bob.createIdentity();
    final (atAlice, atBob) = await newChat(alice, bob);
    await atAlice.send('before the second device');
    await atBob.message('before the second device');
    await atBob.send('answer from Bob');
    await atAlice.message('answer from Bob');
    await eventually(
      'the backup',
      () async =>
          (await alice.sdkClient!.getRoomKeysVersionCurrent()).count >= 2
          ? true
          : null,
    );
    final before = await identityOnServer(alice);

    final storage = await Storage.temporary();
    storages.add(storage);
    final tablet = await signIn(name, storage: storage);
    final status = await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    expect(status.takesKey, isTrue);
    expect(tablet.identityKey, isNull);
    await expectLater(
      tablet.ownIdentity.begin(),
      failsWith(AccountFailure.identityExists),
    );
    for (final wrong in ['', 'not a passphrase', bobKeyLike(key)]) {
      await expectLater(
        tablet.ownIdentity.confirmWithKey(wrong),
        failsWith(AccountFailure.wrongRecoveryKey),
      );
    }
    await tablet.ownIdentity.confirmWithKey(key);
    await tablet.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
    expect(await identityOnServer(tablet), before);
    expect(tablet.identityKey, alice.identityKey);

    final chat = alice.chats.single.id;
    final old = await readsOld(tablet, chat, 'answer from Bob');
    // The server could have put this key there.
    expect(old.protection, Protection.restored);
    await readsOld(tablet, chat, 'before the second device', Delivery.sent);
    await eventually(
      'the search for a message with a key of the backup',
      () async {
        final page = await tablet.search.find(SearchQuery('second dev'));
        return page.hits.map((hit) => hit.text).join() ==
                'before the second device'
            ? true
            : null;
      },
    );

    // Bob gives the new device keys, because Alice's identity signed it.
    await atBob.shows((s) => s.issues.isEmpty);
    await eventually('the signed device at Bob', () async {
      final devices =
          bob.sdkClient!.userDeviceKeys[idOf(alice)]?.deviceKeys.values;
      return devices?.length == 2 &&
              devices!.every(
                (d) => d.hasValidSignatureChain(verifiedByTheirMasterKey: true),
              )
          ? true
          : null;
    });
    await atBob.send('for both devices');
    final timeline = await tablet.openTimeline(chat);
    final fresh = await timeline.message('for both devices');
    expect(fresh.protection, Protection.confirmed);

    // Neither the recovery key nor the master key stays here.
    final master = await _masterSecret(alice, key);
    await tablet.close();
    accounts.remove(tablet);
    final dump = await storage.dump();
    expect(dump, isNot(contains(master)));
    expect(dump, isNot(contains(key)));
    expect(dump, isNot(contains(key.replaceAll(' ', ''))));
  });

  for (final startsOnNew in [true, false]) {
    final where = startsOnNew ? 'there' : 'here';
    test('a second device confirms by pictures, started $where', () async {
      final name = await register('alice');
      final alice = await signIn(name);
      await alice.createIdentity();
      final bob = await signIn(await register('bob'));
      await bob.createIdentity();
      final (atAlice, atBob) = await newChat(alice, bob);
      await atBob.send('before the tablet');
      await atAlice.message('before the tablet');
      await eventually(
        'the backup',
        () async =>
            (await alice.sdkClient!.getRoomKeysVersionCurrent()).count >= 1
            ? true
            : null,
      );

      final tablet = await signIn(name);
      await tablet.ownIdentity.shows(
        (s) => s.state == IdentityState.unconfirmed && s.hasOtherDevices,
      );
      await eventually(
        'the tablet in the list',
        () async =>
            (await alice.ownIdentity.devices()).length == 2 ? true : null,
      );
      final (asks, answers) = startsOnNew ? (tablet, alice) : (alice, tablet);
      final asked = answers.ownIdentity.requests.first;
      final started = await asks.ownIdentity.compareDevice(
        startsOnNew ? null : tablet.sdkClient!.deviceID,
      );
      final request = await asked;
      expect(request.isOwnDevice, isTrue);
      expect(request.state, ComparisonState.asked);
      await request.accept();
      await compare(started, request);

      await tablet.ownIdentity.shows(
        (s) => s.isComplete && s.backup == BackupState.active,
      );
      final old = await readsOld(
        tablet,
        alice.chats.single.id,
        'before the tablet',
      );
      expect(old.protection, Protection.restored);
      expect(tablet.identityKey, alice.identityKey);
      final devices = await alice.ownIdentity.devices();
      expect(devices.map((d) => d.isConfirmed), [true, true]);
      expect(devices.map((d) => d.isThis), [true, false]);
      expect(devices.last.name, 'Test');
      expect(devices.last.lastUse, isNotNull);
    });
  }

  test('pictures that differ confirm nothing', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    await alice.createIdentity();
    final tablet = await signIn(name);
    await tablet.ownIdentity.shows((s) => s.hasOtherDevices);
    final asked = alice.ownIdentity.requests.first;
    final started = await tablet.ownIdentity.compareDevice();
    final request = await asked;
    await request.accept();
    await started.reaches(ComparisonState.comparing);
    await request.reaches(ComparisonState.comparing);
    await request.answer(isSame: false);
    await request.reaches(ComparisonState.mismatch);
    await started.reaches(ComparisonState.mismatch);
    await tablet.ownIdentity.refresh();
    expect(tablet.ownIdentity.status.state, IdentityState.unconfirmed);

    // Taken back before the other side answers.
    final next = alice.ownIdentity.requests.first;
    final again = await tablet.ownIdentity.compareDevice();
    final other = await next;
    await again.cancel();
    await other.reaches(ComparisonState.cancelled);
  });

  test('two people compare in their chat', () async {
    final alice = await signIn(await register('alice'));
    await alice.createIdentity();
    final bob = await signIn(await register('bob'));
    await bob.createIdentity();
    final (atAlice, atBob) = await newChat(alice, bob);
    await atAlice.send('hello');
    await atBob.message('hello');
    expect(
      alice.ownIdentity.personIn(alice.chats.single.id)!.isCompared,
      isFalse,
    );

    final asked = bob.ownIdentity.requests.first;
    final started = await alice.ownIdentity.comparePerson(
      alice.chats.single.id,
    );
    final request = await asked;
    expect(request.userId, idOf(alice));
    expect(request.isOwnDevice, isFalse);
    await request.accept();
    await compare(started, request);
    expect(
      alice.ownIdentity.personIn(alice.chats.single.id)!.isCompared,
      isTrue,
    );
    expect(bob.ownIdentity.personIn(bob.chats.single.id)!.isCompared, isTrue);
    // The steps of a comparison are no messages.
    expect(atBob.state.messages, hasLength(1));

    // A new identity is not the one that was compared.
    final intruder = await otherOf(idOf(bob));
    await intruder.initCryptoIdentity();
    await atAlice.shows((s) => s.issues.isNotEmpty);
    expect(
      alice.ownIdentity.personIn(alice.chats.single.id)!.isCompared,
      isFalse,
    );
    await expectLater(
      alice.ownIdentity.comparePerson(alice.chats.single.id),
      failsWith(AccountFailure.identityChanged),
    );

    // Bob is told that it is not his identity any more, and one click does not
    // make the new one his.
    await bob.ownIdentity.reaches(IdentityState.changed);
    expect(bob.identityKey, isNull);
    final foreign = bob.sdkClient!.userDeviceKeys[idOf(bob)]!.masterKey!;
    await expectLater(
      bob.confirmIdentity(idOf(bob), foreign.publicKey!),
      failsWith(AccountFailure.wrongState),
    );
  });

  test('an identity of another app is taken over as it is', () async {
    final name = await register('alice');
    final other = await otherOf(name);
    final key = await other.initCryptoIdentity(passphrase: 'an invented one');
    final bob = await signIn(await register('bob'));
    await bob.createIdentity();
    final chat = RoomId(await bob.createChat([other.userID!]));
    await enter(other, chat);
    final atBob = await bob.openTimeline(chat);
    await other.getRoomById(chat)!.sendTextEvent('from the other app');
    await atBob.message('from the other app');
    await other.encryption!.keyManager.uploadInboundGroupSessions();

    final alice = await signIn(name);
    await alice.ownIdentity.reaches(IdentityState.unconfirmed);
    final before = await identityOnServer(alice);
    await alice.ownIdentity.confirmWithKey('an invented one');
    await alice.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
    expect(await identityOnServer(alice), before);
    await readsOld(alice, chat, 'from the other app', Delivery.sent);

    // The key that the other app showed works as well.
    final tablet = await signIn(name);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.ownIdentity.confirmWithKey(key);
    await tablet.ownIdentity.shows((s) => s.isComplete);
    expect(await identityOnServer(tablet), before);
  });

  test('the other app confirms ours by pictures', () async {
    final name = await register('alice');
    final other = await otherOf(name);
    other.verificationMethods = {KeyVerificationMethod.emoji};
    await other.initCryptoIdentity();
    final alice = await signIn(name);
    await alice.ownIdentity.shows((s) => s.hasOtherDevices);

    final asked = other.onKeyVerificationRequest.stream.first;
    final started = await alice.ownIdentity.compareDevice();
    final request = await asked;
    await request.acceptVerification();
    await started.reaches(ComparisonState.comparing);
    await eventually(
      'the pictures',
      () async => request.state == KeyVerificationState.askSas ? true : null,
    );
    expect(
      started.pictures.map((p) => p.symbol),
      request.sasEmojis.map((e) => e.emoji),
    );
    await request.acceptSas();
    await started.answer(isSame: true);
    await started.reaches(ComparisonState.confirmed);
    await alice.ownIdentity.shows((s) => s.isComplete);
  });

  test('two devices start at once: one identity, nobody loses', () async {
    final name = await register('alice');
    final [first, second] = await Future.wait([signIn(name), signIn(name)]);
    final setups = [
      for (final device in [first, second])
        await device.ownIdentity
            .reaches(IdentityState.missing)
            .then((_) => device.ownIdentity.begin()),
    ];
    final keys = [for (final setup in setups) setup.recoveryKey];
    final results = await Future.wait([
      for (final setup in setups)
        setup
            .finish(setup.recoveryKey, approve: byPassword)
            .then<Object?>((_) => null, onError: (Object e) => e),
    ]);
    expect(results.where((r) => r == null), hasLength(1));
    expect(
      (results.nonNulls.single as AccountException).failure,
      AccountFailure.identityExists,
    );
    final winner = results.first == null ? 0 : 1;
    final loser = [first, second][1 - winner];
    await loser.ownIdentity.refresh();
    expect(loser.ownIdentity.status.state, IdentityState.unconfirmed);
    expect(loser.ownIdentity.status.shownKey, ShownKey.worthless);
    await loser.ownIdentity.confirmWithKey(keys[winner]);
    await loser.ownIdentity.shows((s) => s.isComplete);
    expect(first.identityKey, second.identityKey);
  });

  test('a reset needs consent and the password', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    final oldKey = await alice.createIdentity();
    final tablet = await signIn(name);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    final before = await identityOnServer(tablet);

    // The user thinks again when the server asks.
    final refused = await tablet.ownIdentity.begin(replace: true);
    await expectLater(
      refused.finish(refused.recoveryKey, approve: (_) async => null),
      failsWith(AccountFailure.cancelled),
    );
    expect(await identityOnServer(tablet), before);
    expect(tablet.ownIdentity.status.state, IdentityState.unconfirmed);
    expect(tablet.ownIdentity.status.shownKey, ShownKey.worthless);
    await tablet.ownIdentity.forgetShownKey();
    expect(tablet.ownIdentity.status.shownKey, ShownKey.none);

    final asked = <ApprovalRequest>[];
    final setup = await tablet.ownIdentity.begin(replace: true);
    final newKey = setup.recoveryKey;
    await setup.finish(
      newKey,
      approve: (request) async {
        asked.add(request);
        return asked.length == 1 ? 'a typing error' : testPassword;
      },
    );
    expect(asked.map((r) => r.isRepeated), [false, true]);
    expect(asked.map((r) => r.page), [null, null]);
    await tablet.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
    // The first device sees it and is led to the new key.
    await alice.ownIdentity.reaches(IdentityState.changed);
    await expectLater(
      alice.ownIdentity.confirmWithKey(oldKey),
      failsWith(AccountFailure.wrongRecoveryKey),
    );
    await alice.ownIdentity.confirmWithKey(newKey);
    await alice.ownIdentity.shows((s) => s.isComplete);
    expect(alice.identityKey, tablet.identityKey);
  });

  test('a reset takes everything from a device compared before', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    await alice.createIdentity();
    final stolen = await signIn(name);
    await stolen.ownIdentity.shows((s) => s.hasOtherDevices);
    Future<void> compareBoth() async {
      final asked = alice.ownIdentity.requests.first;
      final started = await stolen.ownIdentity.compareDevice();
      final request = await asked;
      await request.accept();
      await compare(started, request);
    }

    const secrets = [
      EventTypes.CrossSigningSelfSigning,
      EventTypes.CrossSigningUserSigning,
      EventTypes.MegolmBackup,
    ];

    /// What any client may ask for, and what comes of it.
    Future<List<bool>> sharedSecrets() async {
      final asked = alice.sdkClient!.onToDeviceEvent.stream
          .where((e) => e.type == EventTypes.SecretRequest)
          .take(secrets.length)
          .toList();
      final ssss = stolen.sdkClient!.encryption!.ssss;
      await ssss.clearCache();
      for (final type in secrets) {
        await ssss.request(type);
      }
      await asked.timeout(const Duration(seconds: 30));
      // It has answered by now. The answers take a moment.
      await alice.ownIdentity.refresh();
      await Future<void>.delayed(const Duration(seconds: 3));
      return [for (final type in secrets) await ssss.getCached(type) != null];
    }

    await compareBoth();
    await stolen.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
    // Control: until then it gets them whenever it asks.
    expect(await sharedSecrets(), [true, true, true]);

    await alice.createIdentity(replace: true);
    await alice.ownIdentity.shows((s) => s.backup == BackupState.active);
    await stolen.ownIdentity.reaches(IdentityState.changed);
    expect(await sharedSecrets(), [false, false, false]);
    expect((await alice.ownIdentity.devices()).map((d) => d.isConfirmed), [
      true,
      false,
    ]);

    // The way back is a new comparison.
    await compareBoth();
    await stolen.ownIdentity.shows((s) => s.isComplete);
    expect(stolen.identityKey, alice.identityKey);
  });

  test('after a reset in another app, a comparison with it helps', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    await alice.createIdentity();
    final tablet = await signIn(name);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.createIdentity(replace: true);
    await alice.ownIdentity.shows(
      (s) => s.state == IdentityState.changed && s.hasOtherDevices,
    );
    final asked = tablet.ownIdentity.requests.first;
    final started = await alice.ownIdentity.compareDevice();
    final request = await asked;
    await request.accept();
    await compare(started, request);
    await alice.ownIdentity.shows((s) => s.isComplete);
    expect(alice.identityKey, tablet.identityKey);
  });

  test('an account can close while a comparison asks for secrets', () async {
    final name = await register('alice');
    final other = await otherOf(name);
    final key = await other.initCryptoIdentity();
    final line = Meddler();
    final alice = await signIn(name, line: line);
    await alice.ownIdentity.reaches(IdentityState.unconfirmed);
    await alice.ownIdentity.confirmWithKey(key);
    await alice.ownIdentity.shows((s) => s.isComplete);
    final client = alice.sdkClient!;
    final encryption = client.encryption!;
    await encryption.ssss.periodicallyRequestMissingCache();
    await encryption.ssss.clearCache();

    final isAsking = Completer<void>();
    final isClosed = Completer<void>();
    line.holds = (request) {
      if (!request.path.startsWith('/sendToDevice/')) return null;
      if (!isAsking.isCompleted) isAsking.complete();
      return isClosed.future;
    };
    // What the SDK does after a comparison. An error that nobody catches fails
    // this test.
    unawaited(
      KeyVerification(
        encryption: encryption,
        userId: client.userID!,
      ).maybeRequestSSSSSecrets(),
    );
    await isAsking.future;
    await alice.close();
    isClosed.complete();
    await Future<void>.delayed(const Duration(seconds: 1));
  });

  test('missing secrets come with another comparison', () async {
    final name = await register('alice');
    final other = await otherOf(name);
    other.verificationMethods = {KeyVerificationMethod.emoji};
    final key = await other.initCryptoIdentity();
    final alice = await signIn(name);
    await alice.ownIdentity.reaches(IdentityState.unconfirmed);
    await alice.ownIdentity.confirmWithKey(key);
    await alice.ownIdentity.shows((s) => s.isComplete);

    // This device also asks for missing secrets by itself, but only once in 15
    // minutes. Now nothing is missing, so then only a comparison brings them.
    await alice.sdkClient!.encryption!.ssss.periodicallyRequestMissingCache();

    // The other app chooses a new recovery key for the same identity.
    final ssss = other.encryption!.ssss;
    final old = ssss.open();
    await old.unlock(recoveryKey: key, postUnlock: false);
    final fresh = await ssss.createKey();
    for (final type in [
      EventTypes.CrossSigningMasterKey,
      EventTypes.CrossSigningSelfSigning,
      EventTypes.CrossSigningUserSigning,
      EventTypes.MegolmBackup,
    ]) {
      await fresh.store(type, await old.getStored(type));
    }
    await ssss.setDefaultKeyId(fresh.keyId);
    // The secrets change one after the other. A sync in between finds none that
    // one key opens.
    await alice.ownIdentity.shows((s) => !s.hasSecrets && s.takesKey);
    // Nothing brings them meanwhile.
    await Future<void>.delayed(const Duration(seconds: 2));
    final status = alice.ownIdentity.status;
    expect(status.hasSecrets, isFalse);
    expect(status.state, IdentityState.confirmed);
    expect(status.lacksRecovery, isFalse);

    final asked = other.onKeyVerificationRequest.stream.first;
    final started = await alice.ownIdentity.compareDevice();
    final request = await asked;
    await request.acceptVerification();
    await started.reaches(ComparisonState.comparing);
    await eventually(
      'the pictures',
      () async => request.state == KeyVerificationState.askSas ? true : null,
    );
    expect(alice.ownIdentity.status.hasSecrets, isFalse);
    await request.acceptSas();
    await started.answer(isSame: true);
    await started.reaches(ComparisonState.confirmed);
    await alice.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
  });

  test('a device is signed out from another one', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    final key = await alice.createIdentity();
    final tablet = await signIn(name);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.ownIdentity.confirmWithKey(key);
    final id = tablet.sdkClient!.deviceID!;
    await expectLater(
      alice.ownIdentity.signOutDevice(
        alice.sdkClient!.deviceID!,
        approve: byPassword,
      ),
      failsWith(AccountFailure.wrongState),
    );
    await alice.ownIdentity.signOutDevice(id, approve: byPassword);
    await tablet.reaches(AccountState.ended);
    expect(await alice.ownIdentity.devices(), hasLength(1));
  });

  test('after a restart everything is as before', () async {
    final storage = await Storage.temporary();
    storages.add(storage);
    final name = await register('alice');
    final alice = await signIn(name, storage: storage);
    final key = await alice.createIdentity();
    final identity = alice.identityKey;
    await alice.close();
    accounts.remove(alice);
    final again = await storage.openAccount();
    accounts.add(again);
    await again.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
    expect(again.identityKey, identity);
    // The secrets are here, but not what opens them.
    final dump = await storage.snapshot().dump();
    expect(dump, isNot(contains(key)));
    expect(dump, isNot(contains(await _masterSecret(again, key))));
  });

  test('nothing of it is printed', () async {
    final printed = <String>[];
    await runZoned(
      () async {
        final name = await register('alice');
        final alice = await signIn(name);
        final key = await alice.createIdentity();
        final tablet = await signIn(name);
        await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
        await expectLater(
          tablet.ownIdentity.confirmWithKey('invented phrase'),
          failsWith(AccountFailure.wrongRecoveryKey),
        );
        await tablet.ownIdentity.confirmWithKey(key);
        await tablet.ownIdentity.shows((s) => s.isComplete);
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(printed, isEmpty);
    expect(Logs().outputEvents, isEmpty);
  });

  test('a backup of somebody else gets nothing', () async {
    final alice = await signIn(await register('alice'));
    final key = await alice.createIdentity();
    final client = alice.sdkClient!;
    final foreign = await otherOf(idOf(alice));
    // With the rights of the server: past the guard, by the other device.
    await foreign.postRoomKeysVersion(
      BackupAlgorithm.mMegolmBackupV1Curve25519AesSha2,
      {'public_key': 'hSDwCYkwp1R0i33ctD73Wg2/Og0mOBr066SpjqqbTmo'},
    );
    await alice.ownIdentity.refresh();
    expect(alice.ownIdentity.status.backup, BackupState.foreign);
    final chat = await alice.createChat(['@nobody:localhost']);
    await (await alice.openTimeline(chat)).send('not for the stranger');
    await eventually(
      'the message',
      () async =>
          client.getRoomById(RoomId(chat))!.lastEvent?.status.isSynced ?? false
          ? true
          : null,
    );
    await client.oneShotSync();
    expect((await client.getRoomKeysVersionCurrent()).count, 0);
    await expectLater(
      alice.signOut(),
      failsWith(AccountFailure.keysNotBackedUp),
    );

    await alice.ownIdentity.renewBackup(key);
    expect(alice.ownIdentity.status.backup, isNot(BackupState.foreign));
    await eventually(
      'the own backup',
      () async =>
          (await client.getRoomKeysVersionCurrent()).count > 0 ? true : null,
    );
  });
}

/// Of the same form, but not [key].
String bobKeyLike(String key) => key.replaceRange(
  key.length - 1,
  null,
  // One key in 58 ends with a 1 itself.
  key.endsWith('1') ? '2' : '1',
);

Future<String> _masterSecret(MatrixAccount account, String key) async {
  final handle = account.sdkClient!.encryption!.ssss.open(
    EventTypes.CrossSigningMasterKey,
  );
  await handle.unlock(recoveryKey: key, postUnlock: false);
  return handle.getStored(EventTypes.CrossSigningMasterKey);
}
