// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/storage.dart';

const _secrets = [
  EventTypes.CrossSigningMasterKey,
  EventTypes.CrossSigningSelfSigning,
  EventTypes.CrossSigningUserSigning,
  EventTypes.MegolmBackup,
];

/// Whose a compared device is, against a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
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

  Future<MatrixAccount> open(Storage storage) async {
    final account = await storage.openAccount();
    accounts.add(account);
    return account;
  }

  Future<MatrixAccount> signIn(String user, [Storage? storage]) async {
    if (storage == null) storages.add(storage = await Storage.temporary());
    final account = await open(storage);
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    return account;
  }

  /// A device whose program does what it wants, and all that reaches it.
  Future<(Client, List<String>)> manipulated(String user) async {
    final client = await otherDevice(user);
    others.add(client);
    client.verificationMethods = {KeyVerificationMethod.emoji};
    final received = <String>[];
    client.onToDeviceEvent.stream.listen((e) => received.add(e.type));
    return (client, received);
  }

  /// Compares [mine] with [other], and both users say that it is the same.
  Future<IdentityComparison> compare(MatrixAccount mine, Client other) async {
    await eventually('the device in the list', () async {
      final devices = await mine.ownIdentity.devices();
      return devices.any((d) => d.id == other.deviceID && d.canCompare)
          ? true
          : null;
    });
    final asked = other.onKeyVerificationRequest.stream.first;
    final started = await mine.ownIdentity.compareDevice(other.deviceID);
    final request = await asked;
    await request.acceptVerification();
    await started.reaches(ComparisonState.comparing);
    await eventually(
      'the pictures',
      () async => request.state == KeyVerificationState.askSas ? true : null,
    );
    await request.acceptSas();
    await started.answer(isSame: true);
    await started.reaches(ComparisonState.confirmed);
    await eventually(
      'the end there',
      () async => request.state == KeyVerificationState.done ? true : null,
    );
    return started;
  }

  Future<List<String>> readable(Client client, RoomId chat) async {
    final timeline = await client.getRoomById(chat)!.getTimeline();
    return [
      for (final event in timeline.events)
        if (event.type == EventTypes.Message) event.body,
    ];
  }

  /// Every request that a program can send for what only full devices get.
  Future<void> askForAll(
    MatrixAccount alice,
    Client work,
    RoomId chat,
    Event locked,
  ) async {
    final asked = <Object?>[];
    final requests = alice.sdkClient!.onToDeviceEvent.stream.listen((e) {
      if (e.type == EventTypes.SecretRequest) asked.add(e.content['name']);
      if (e.type == EventTypes.RoomKeyRequest) asked.add(e.type);
    });
    final mine = work
        .userDeviceKeys[work.userID]!
        .deviceKeys[alice.sdkClient!.deviceID]!;
    for (final type in _secrets) {
      await work.encryption!.ssss.request(type, [mine]);
    }
    await work.sendToDevicesOfUserIds(
      {work.userID!},
      EventTypes.RoomKeyRequest,
      {
        'action': 'request',
        'requesting_device_id': work.deviceID,
        'request_id': work.generateUniqueTransactionId(),
        'body': {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
          'room_id': chat,
          'session_id': locked.content['session_id'],
          'sender_key': locked.content['sender_key'],
        },
      },
    );
    await eventually(
      'every request',
      () async =>
          asked.toSet().containsAll([..._secrets, EventTypes.RoomKeyRequest])
          ? true
          : null,
    );
    await requests.cancel();
  }

  Future<Object?> readFull(Storage storage) =>
      storage.inspect('matrix_trust', (db) => db.query('full_devices'));

  test('a device gets secrets and old keys only after a yes', () async {
    final name = await register('alice');
    final storage = await Storage.temporary();
    storages.add(storage);
    final alice = await signIn(name, storage);
    await alice.createIdentity();
    final bob = await signIn(await register('bob'));
    final chat = RoomId(await alice.createChat([bob.identity!.userId]));
    final atAlice = await alice.openTimeline(chat);
    await atAlice.send('old');
    await atAlice.message('old', Delivery.sent);

    final (work, received) = await manipulated(name);
    final comparison = await compare(alice, work);
    expect(comparison.asksOwner, isTrue);
    final locked = await eventually(
      'the old message',
      () async => work.getRoomById(chat)?.lastEvent,
    );

    Future<void> getsNothing(String next) async {
      received.clear();
      await askForAll(alice, work, chat, locked);
      // Answers would leave before this message does.
      await atAlice.send(next);
      await eventually(
        'the message "$next"',
        () async => (await readable(work, chat)).contains(next) ? true : null,
      );
      expect(received, isNot(contains(EventTypes.SecretSend)));
      expect(received, isNot(contains(EventTypes.ForwardedRoomKey)));
      expect(await readable(work, chat), isNot(contains('old')));
      expect(await readFull(storage), isEmpty);
      final device = (await alice.ownIdentity.devices()).last;
      expect(device.isConfirmed, isTrue);
      expect(device.isFull, isFalse);
      expect(device.asksOwner, isTrue);
    }

    await getsNothing('no answer');
    await comparison.setOwner(isMine: false);
    expect(comparison.asksOwner, isFalse);
    await expectLater(
      comparison.setOwner(isMine: true),
      failsWith(AccountFailure.wrongState),
    );
    await getsNothing('somebody else');

    // Control: the same requests work after a yes. What was asked before it is
    // answered, too, but the master key is on no device.
    received.clear();
    await alice.ownIdentity.setOwner(work.deviceID!, isMine: true);
    await eventually(
      'the secrets',
      () async => received.where((t) => t == EventTypes.SecretSend).length == 3
          ? true
          : null,
    );
    expect((await alice.ownIdentity.devices()).last.isFull, isTrue);
    await askForAll(alice, work, chat, locked);
    await eventually(
      'the old key',
      () async => received.contains(EventTypes.ForwardedRoomKey) ? true : null,
    );

    // Taken back.
    received.clear();
    await alice.ownIdentity.setOwner(work.deviceID!, isMine: false);
    await askForAll(alice, work, chat, locked);
    await atAlice.send('last');
    await eventually(
      'the last message',
      () async => (await readable(work, chat)).contains('last') ? true : null,
    );
    expect(received, isNot(contains(EventTypes.SecretSend)));
    expect(await readFull(storage), isEmpty);
  });

  /// Alice with two devices of hers in one hand.
  Future<(MatrixAccount, MatrixAccount, IdentityComparison, IdentityComparison)>
  compareOwn(String name, Storage storage, [Storage? tablets]) async {
    final alice = await signIn(name, storage);
    await alice.createIdentity();
    final tablet = await signIn(name, tablets);
    await tablet.ownIdentity.shows(
      (s) => s.state == IdentityState.unconfirmed && s.hasOtherDevices,
    );
    final asked = alice.ownIdentity.requests.first;
    final started = await tablet.ownIdentity.compareDevice();
    final request = await asked;
    await request.accept();
    await started.reaches(ComparisonState.comparing);
    await request.reaches(ComparisonState.comparing);
    await started.answer(isSame: true);
    await request.answer(isSame: true);
    await started.reaches(ComparisonState.confirmed);
    await request.reaches(ComparisonState.confirmed);
    return (alice, tablet, request, started);
  }

  test('two own devices share their secrets soon after a yes', () async {
    final storage = await Storage.temporary();
    storages.add(storage);
    final name = await register('alice');
    final (alice, tablet, atAlice, atTablet) = await compareOwn(name, storage);
    // Only the side with the secrets asks.
    expect(atAlice.asksOwner, isTrue);
    expect(atTablet.asksOwner, isFalse);
    await expectLater(
      atTablet.setOwner(isMine: true),
      failsWith(AccountFailure.wrongState),
    );
    // The person reads the question. By then the tablet has asked in vain.
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(tablet.ownIdentity.status.hasSecrets, isFalse);

    final watch = Stopwatch()..start();
    await atAlice.setOwner(isMine: true);
    await tablet.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
    printOnFailure('${watch.elapsed}');
    expect(watch.elapsed, lessThan(const Duration(seconds: 15)));

    // Whoever gave it the right secrets is full there without a question.
    final listed = await eventually('the list of the tablet', () async {
      final device = (await tablet.ownIdentity.devices()).last;
      return device.isFull ? device : null;
    });
    expect(listed.id, alice.sdkClient!.deviceID);
    expect(listed.asksOwner, isFalse);
  });

  test('a lock or an end while the question is open means no', () async {
    final storage = await Storage.temporary();
    final tablets = await Storage.temporary();
    storages.addAll([storage, tablets]);
    final name = await register('alice');
    final (alice, tablet, question, _) = await compareOwn(
      name,
      storage,
      tablets,
    );
    final id = tablet.sdkClient!.deviceID!;

    // Killed: what is on the disk at this moment.
    final killed = storage.snapshot();
    storages.add(killed);
    expect(await readFull(killed), isEmpty);

    await alice.close();
    accounts.remove(alice);
    expect(await readFull(storage), isEmpty);
    await expectLater(
      question.setOwner(isMine: true),
      failsWith(AccountFailure.wrongState),
    );
    expect(await readFull(storage), isEmpty);

    // Nothing asks by itself afterwards, but the list still can.
    final again = await open(storage);
    await again.reaches(AccountState.online);
    await again.ownIdentity.shows((s) => s.isComplete);
    final device = (await again.ownIdentity.devices()).last;
    expect(device.id, id);
    expect(device.isFull, isFalse);
    expect(device.asksOwner, isTrue);
    await again.ownIdentity.setOwner(id, isMine: true);

    // The tablet asks again when it is opened, whenever that is.
    await tablet.close();
    accounts.remove(tablet);
    final opened = await open(tablets);
    await opened.ownIdentity.shows(
      (s) => s.isComplete && s.backup == BackupState.active,
    );
  });

  test('a device that was refused does not list itself', () async {
    for (final isRefused in [true, false]) {
      final name = await register('alice');
      final (other, _) = await manipulated(name);
      final key = await other.initCryptoIdentity();
      final alice = await signIn(name);
      await alice.ownIdentity.reaches(IdentityState.unconfirmed);
      await alice.ownIdentity.confirmWithKey(key);
      await alice.ownIdentity.shows((s) => s.isComplete);
      final comparison = await compare(alice, other);
      expect(comparison.asksOwner, isTrue);
      if (isRefused) await comparison.setOwner(isMine: false);

      // Now this device lacks the secrets, and that one still has them.
      final ssss = alice.sdkClient!.encryption!.ssss;
      await ssss.clearCache();
      await alice.ownIdentity.refresh();
      await alice.ownIdentity.shows((s) => !s.hasSecrets);
      await ssss.maybeRequestAll();
      await alice.ownIdentity.shows((s) => s.isComplete);
      // Its whole look at the changes, not only the news.
      await alice.ownIdentity.refresh();
      final device = (await alice.ownIdentity.devices()).last;
      expect(device.isFull, !isRefused);
    }
  });
}
