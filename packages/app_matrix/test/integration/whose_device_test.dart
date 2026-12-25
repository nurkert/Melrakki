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

/// Makes a program name [device] at the end of a comparison, beside itself: the
/// SDK reads the name of this key first and then what it is.
final class _Naming extends CrossSigningKey {
  _Naming(this.device, Client client)
    : super.fromJson({
        'user_id': device.userId,
        'usage': ['master'],
        'keys': {'ed25519:${device.deviceId}': device.ed25519Key},
      }, client);

  final DeviceKeys device;
  var _reads = 0;

  @override
  String? get publicKey => _reads++ == 0 ? device.deviceId : device.ed25519Key;

  @override
  bool get verified => true;
}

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

  /// Leads a comparison until both sides see pictures.
  Future<(IdentityComparison, KeyVerification)> begin(
    Client other,
    Future<IdentityComparison> Function() start,
  ) async {
    final asked = other.onKeyVerificationRequest.stream.first;
    final started = await start();
    final request = await asked;
    await request.acceptVerification();
    await started.reaches(ComparisonState.comparing);
    await eventually(
      'the pictures',
      () async => request.state == KeyVerificationState.askSas ? true : null,
    );
    return (started, request);
  }

  /// Compares [mine] with [other], and both users say that it is the same.
  Future<IdentityComparison> compare(MatrixAccount mine, Client other) async {
    await eventually('the device in the list', () async {
      final devices = await mine.ownIdentity.devices();
      return devices.any((d) => d.id == other.deviceID && d.canCompare)
          ? true
          : null;
    });
    final (started, request) = await begin(
      other,
      () => mine.ownIdentity.compareDevice(other.deviceID),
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

  /// [mine] sees every device of [others] in its list.
  Future<void> knows(MatrixAccount mine, List<Client> others) =>
      eventually('the devices', () async {
        final known = {
          for (final device in await mine.ownIdentity.devices())
            if (device.canCompare) device.id,
        };
        return known.containsAll([for (final o in others) o.deviceID!])
            ? true
            : null;
      });

  Future<OwnDevice> listed(MatrixAccount mine, String id) async =>
      (await mine.ownIdentity.devices()).singleWhere((d) => d.id == id);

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

  /// The program of [other] names [third] at the end of the comparison.
  Future<void> name(Client other, Client third) async {
    await other.updateUserDeviceKeys(additionalUsers: {other.userID!});
    final keys = other.userDeviceKeys[other.userID]!;
    keys.crossSigningKeys = {
      'other': _Naming(keys.deviceKeys[third.deviceID]!, other),
    };
  }

  test('a comparison is about one device and vouches for no other', () async {
    for (final way in ['named', 'like the identity', 'and late']) {
      final user = await register('alice');
      final storage = await Storage.temporary();
      storages.add(storage);
      final alice = await signIn(user, storage);
      await alice.createIdentity();
      final (work, _) = await manipulated(user);
      final (third, _) = await manipulated(user);
      await knows(alice, [work, third]);
      final (started, request) = await begin(
        work,
        () => alice.ownIdentity.compareDevice(work.deviceID),
      );
      final sdk = alice.sdkClient!;
      final keys = sdk.userDeviceKeys[sdk.userID]!;
      // A server could list a device under the public key of the identity.
      void pose() => keys.deviceKeys[keys.masterKey!.publicKey!] =
          keys.deviceKeys[third.deviceID]!;
      if (way == 'named') await name(work, third);
      if (way == 'like the identity') pose();
      final named = sdk.onToDeviceEvent.stream.firstWhere(
        (event) => event.type == 'm.key.verification.mac',
      );
      await request.acceptSas();
      await named;
      if (way == 'and late') {
        expect(started.state, ComparisonState.comparing);
        pose();
      }
      await started.answer(isSame: true).onError((_, _) {});
      await started.reaches(ComparisonState.mismatch);
      expect(started.asksOwner, isFalse);

      for (final id in [work.deviceID!, third.deviceID!]) {
        final device = await listed(alice, id);
        expect(device.isConfirmed, isFalse, reason: way);
        expect(device.asksOwner, isFalse, reason: way);
        await expectLater(
          alice.ownIdentity.setOwner(id, isMine: true),
          failsWith(AccountFailure.wrongState),
        );
      }
      expect(await readFull(storage), isEmpty);
    }
  });

  test('a person cannot name further devices either', () async {
    final alice = await signIn(await register('alice'));
    await alice.createIdentity();
    final user = await register('bob');
    final (bob, _) = await manipulated(user);
    await bob.initCryptoIdentity();
    final (third, _) = await manipulated(user);
    final chat = RoomId(await alice.createChat([bob.userID!]));
    await eventually(
      'the invitation',
      () async => bob.getRoomById(chat) == null ? null : true,
    );
    await bob.joinRoom(chat);
    await eventually(
      'the other person',
      () async => alice.ownIdentity.personIn(chat)?.key == null ? null : true,
    );
    final (started, request) = await begin(
      bob,
      () => alice.ownIdentity.comparePerson(chat),
    );
    await name(bob, third);
    await request.acceptSas();
    await started.answer(isSame: true).onError((_, _) {});
    await started.reaches(ComparisonState.mismatch);
    final sdk = alice.sdkClient!;
    await sdk.updateUserDeviceKeys(additionalUsers: {bob.userID!});
    for (final device in sdk.userDeviceKeys[bob.userID]!.deviceKeys.values) {
      expect(device.directVerified, isFalse);
    }
    expect(alice.ownIdentity.personIn(chat)!.isCompared, isFalse);
  });

  test('only a device that was compared here can get a yes', () async {
    final name = await register('alice');
    final storage = await Storage.temporary();
    storages.add(storage);
    final alice = await signIn(name, storage);
    final key = await alice.createIdentity();
    Future<void> isRefused(MatrixAccount mine, String id) => expectLater(
      mine.ownIdentity.setOwner(id, isMine: true),
      failsWith(AccountFailure.wrongState),
    );

    // Confirmed with the recovery key, so nobody compared it.
    final tablet = await signIn(name);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    await isRefused(tablet, alice.sdkClient!.deviceID!);
    await tablet.ownIdentity.confirmWithKey(key);
    final id = tablet.sdkClient!.deviceID!;
    await eventually('its signature', () async {
      final device = await listed(alice, id);
      return device.isConfirmed ? true : null;
    });
    // Not even if the SDK calls it verified.
    final client = alice.sdkClient!;
    await client.userDeviceKeys[client.userID]!.deviceKeys[id]!.setVerified(
      true,
      false,
    );
    expect((await listed(alice, id)).asksOwner, isFalse);
    await isRefused(alice, id);

    // Compared, but there are no secrets here to give.
    final (work, _) = await manipulated(name);
    await compare(alice, work);
    expect((await listed(alice, work.deviceID!)).asksOwner, isTrue);
    await client.encryption!.ssss.clearCache();
    await alice.ownIdentity.refresh();
    await alice.ownIdentity.shows((s) => !s.hasSecrets);
    await isRefused(alice, work.deviceID!);
    await alice.ownIdentity.confirmWithKey(key);
    await alice.ownIdentity.shows((s) => s.isComplete);

    // Compared before the identity that counts now.
    final setup = await alice.ownIdentity.begin(replace: true);
    await setup.finish(setup.recoveryKey, approve: byPassword);
    await alice.ownIdentity.shows((s) => s.isComplete);
    expect((await listed(alice, work.deviceID!)).asksOwner, isFalse);
    await isRefused(alice, work.deviceID!);
    expect(await readFull(storage), isEmpty);
  });

  test('a sign-out that was called off changes nothing', () async {
    final name = await register('alice');
    final storage = await Storage.temporary();
    storages.add(storage);
    final alice = await signIn(name, storage);
    await alice.createIdentity();
    final (other, _) = await manipulated(name);
    final id = other.deviceID!;
    final comparison = await compare(alice, other);
    await comparison.setOwner(isMine: true);

    Future<void> callOff() => expectLater(
      alice.ownIdentity.signOutDevice(
        id,
        approve: (_) async {
          // Meanwhile it gets nothing.
          expect((await listed(alice, id)).isFull, isFalse);
          return null;
        },
      ),
      failsWith(AccountFailure.cancelled),
    );
    await callOff();
    expect((await listed(alice, id)).isFull, isTrue);
    expect(await readFull(storage), hasLength(1));

    // What was a no before is none the less one after it.
    await alice.ownIdentity.setOwner(id, isMine: false);
    await callOff();
    expect((await listed(alice, id)).isFull, isFalse);

    // Also after a password that the server did not take.
    await alice.ownIdentity.setOwner(id, isMine: true);
    await expectLater(
      alice.ownIdentity.signOutDevice(
        id,
        approve: (request) async => request.isRepeated ? null : 'wrong',
      ),
      failsWith(AccountFailure.cancelled),
    );
    expect((await listed(alice, id)).isFull, isTrue);
  });
}
