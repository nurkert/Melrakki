// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';
import 'package:trust_prototype/guards.dart';
import 'package:trust_prototype/secret_search.dart';

import 'support.dart';

const cachedSecrets = [
  EventTypes.MegolmBackup,
  EventTypes.CrossSigningSelfSigning,
  EventTypes.CrossSigningUserSigning,
];

/// The SDK repeats its requests 10 s and 70 s after a verification.
const requestWindow = Duration(seconds: 75);

/// Long enough for another device to receive a request and answer it.
const answerWindow = Duration(seconds: 5);

void main() {
  late String alice;
  late TestDevice phone;
  late TestDevice bob;
  late TestDevice laptop;
  late TestDevice rogue;
  late RoomId room;
  late List<Needle> needles;
  final allowed = <FullDevice>{};
  final devices = <TestDevice>[];

  Future<TestDevice> login(String user, Kind kind) async {
    final device = await TestDevice.login(user, kind, allowed: allowed);
    devices.add(device);
    return device;
  }

  Future<void> say(TestDevice from, String text) async {
    final id = await from.client.getRoomById(room)!.sendTextEvent(text);
    expect(id, isNotNull, reason: 'sending "$text"');
  }

  Future<Set<String>> searchDatabase(TestDevice device) async =>
      findNeedles(needles, await dumpDatabase(device.database));

  Future<bool> isUnreadable(TestDevice device, String eventId) async {
    final event = (await device.events(
      room,
    )).firstWhere((e) => e.eventId == eventId);
    return event.type == EventTypes.Encrypted;
  }

  setUpAll(() async {
    await initCrypto();
    alice = await register('alice');
    phone = await login(alice, Kind.full);
    bob = await login(await register('bob'), Kind.full);
    final recoveryKey = await phone.client.initCryptoIdentity();
    await bob.client.initCryptoIdentity();

    final ssss = phone.client.encryption!.ssss;
    final storage = ssss.open(EventTypes.CrossSigningMasterKey);
    await storage.unlock(recoveryKey: recoveryKey);
    Uint8List decode(String secret) => base64.decode(base64.normalize(secret));
    needles = [
      Needle(
        'recovery key',
        SSSS.decodeRecoveryKey(recoveryKey),
        spellings: [recoveryKey, recoveryKey.replaceAll(' ', '')],
      ),
      Needle(
        EventTypes.CrossSigningMasterKey,
        decode(await storage.getStored(EventTypes.CrossSigningMasterKey)),
      ),
      for (final type in cachedSecrets)
        Needle(type, decode((await ssss.getCached(type))!)),
    ];

    room = await createSharedRoom(phone.client, bob.client);
    await say(bob, 'before');
    await phone.read(room, 'before');
  });

  tearDownAll(() async {
    for (final device in devices) {
      await device.close();
    }
  });

  Future<void> waitForSecrets(TestDevice device) =>
      waitFor('secrets', () async {
        final found = await searchDatabase(device);
        return found.containsAll(cachedSecrets) ? found : null;
      });

  /// A second own device with the unmodified SDK that has all secrets.
  Future<TestDevice> addLaptop() async {
    final laptop = await login(alice, Kind.stock);
    allowed.add(laptop.identity);
    await verify(phone, laptop);
    await waitForSecrets(laptop);
    return laptop;
  }

  test('control: the search finds the secrets of a normal device', () async {
    laptop = await addLaptop();
    expect(phone.received, contains(EventTypes.SecretRequest));
    expect(
      findNeedles(needles, dumpFiles(laptop.directory)),
      containsAll(cachedSecrets),
    );
    // With the backup key an old message opens.
    await laptop.client.encryption!.keyManager.loadAllKeysFromRoom(room);
    await laptop.read(room, 'before');
  });

  test(
    'control: the search finds all five secrets in every spelling',
    () async {
      // The SDK never writes the recovery key or the master key, so they are
      // planted, each in a fresh database of the SDK.
      expect(needles, hasLength(5));
      for (final needle in needles) {
        for (final value in [needle.bytes, ...needle.spellings]) {
          final directory = Directory.systemTemp.createTempSync('trust-');
          final database = await databaseFactoryFfi.openDatabase(
            '${directory.path}/matrix.sqlite',
            options: OpenDatabaseOptions(singleInstance: false),
          );
          final store = await MatrixSdkDatabase.init(
            'trust',
            database: database,
          );
          if (value is String) {
            await store.storeSSSSCache('planted', 'key', 'ciphertext', value);
          } else {
            await database.insert('box_ssss_cache', {
              'k': 'planted',
              'v': value,
            });
          }
          final inDatabase = findNeedles(needles, await dumpDatabase(database));
          await store.close();
          final inFiles = findNeedles(needles, dumpFiles(directory));
          directory.deleteSync(recursive: true);
          expect(inDatabase, {needle.name});
          expect(inFiles, {needle.name});
        }
      }
    },
  );

  for (final kind in [Kind.workplace, Kind.workplaceFiltered]) {
    test('$kind works without ever holding or requesting a secret', () async {
      phone.received.clear();
      laptop.received.clear();
      final work = await login(alice, kind);
      final client = work.client as WorkplaceClient;
      await verify(phone, work);
      await waitUntil(
        'trust at the contact',
        () => bob.keysOf(work)?.encryptToDevice ?? false,
      );

      await say(bob, 'new for $kind');
      await work.read(room, 'new for $kind');
      await say(work, 'answer from $kind');
      await bob.read(room, 'answer from $kind');
      final old = await phone.read(room, 'before');
      expect(await isUnreadable(work, old.eventId), isTrue);

      // A "request key" button in the app must not open it either. The
      // laptop runs the unmodified SDK, has the key and would answer.
      final locked = (await work.events(
        room,
      )).firstWhere((e) => e.eventId == old.eventId);
      await waitUntil('device list', () => laptop.keysOf(work) != null);
      await locked.requestKey();
      await Future<void>.delayed(answerWindow);
      expect(await isUnreadable(work, old.eventId), isTrue);
      final sessionId = locked.content['session_id'] as String;
      expect(client.suppressedKeyRequests, [sessionId]);
      expect(phone.received, isNot(contains(EventTypes.RoomKeyRequest)));
      expect(laptop.received, isNot(contains(EventTypes.RoomKeyRequest)));

      // Even if a request gets out some other way, the answer is ignored.
      const requestId = 'around-the-barrier';
      client.encryption!.keyManager.outgoingShareRequests[requestId] =
          KeyManagerKeyShareRequest(
            requestId: requestId,
            devices: [work.keysOf(laptop)!],
            room: locked.room,
            sessionId: sessionId,
          );
      await client.sendToDevice(EventTypes.RoomKeyRequest, requestId, {
        client.userID!: {
          laptop.id: {
            'action': 'request',
            'body': {
              'algorithm': AlgorithmTypes.megolmV1AesSha2,
              'room_id': room,
              'session_id': sessionId,
            },
            'request_id': requestId,
            'requesting_device_id': work.id,
          },
        },
      });
      await waitUntil(
        'forwarded key',
        () => work.received.contains(EventTypes.ForwardedRoomKey),
      );
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await isUnreadable(work, old.eventId), isTrue);

      // An answer nobody asked for is ignored too.
      final secret = (await laptop.client.encryption!.ssss.getCached(
        EventTypes.MegolmBackup,
      ))!;
      await waitUntil('device list', () => laptop.keysOf(work) != null);
      await laptop.client.sendToDeviceEncrypted(
        [laptop.keysOf(work)!],
        EventTypes.SecretSend,
        {'request_id': 'unsolicited', 'secret': secret},
      );
      await waitUntil(
        'unsolicited secret',
        () => work.received.contains(EventTypes.SecretSend),
      );

      await Future<void>.delayed(requestWindow);
      expect(await searchDatabase(work), isEmpty);
      // Includes what the SDK tried on its own; the next line forces more.
      final attempts = [...client.suppressedRequests];
      await client.encryption!.ssss.maybeRequestAll();

      await work.restart(room);
      final restarted = work.client as WorkplaceClient;
      await say(bob, 'after restart of $kind');
      await work.read(room, 'after restart of $kind');

      expect(await searchDatabase(work), isEmpty);
      expect(findNeedles(needles, dumpFiles(work.directory)), isEmpty);
      expect(phone.received, isNot(contains(EventTypes.SecretRequest)));
      expect(laptop.received, isNot(contains(EventTypes.SecretRequest)));

      final accountData = await work.client.database.getAccountData();
      final stored = accountData.keys.where(
        (type) =>
            secretAccountData.contains(type) ||
            type.startsWith('m.secret_storage.'),
      );
      printOnFailure('encrypted copies: $stored');
      printOnFailure('attempts: $attempts');
      printOnFailure('after restart: ${restarted.suppressedRequests}');
      if (kind == Kind.workplace) {
        // Without the barrier the SDK would have asked.
        expect(attempts.toSet(), cachedSecrets.toSet());
        expect(stored, isNotEmpty);
      } else {
        expect(attempts, isEmpty);
        expect(restarted.suppressedRequests, isEmpty);
        expect(stored, isEmpty);
      }
    }, timeout: const Timeout(Duration(minutes: 4)));
  }

  test('a normal device refuses a manipulated workplace client', () async {
    // The laptop has no guard and would answer, see the next test.
    final otherKey = laptop.identity.ed25519Key;
    await laptop.client.logout();
    // The unmodified SDK asks for everything; it is not on the allowed list.
    rogue = await login(alice, Kind.stock);
    // It took the ID of a listed device, but has another key.
    allowed.add((deviceId: rogue.id, ed25519Key: otherKey));
    phone.received.clear();
    await verify(phone, rogue);
    for (final type in [...cachedSecrets, EventTypes.CrossSigningMasterKey]) {
      await rogue.client.encryption!.ssss.request(type);
    }
    final unreadable = (await rogue.events(
      room,
    )).where((e) => e.canRequestSessionKey).toList();
    expect(unreadable, hasLength(greaterThan(1)));
    for (final event in unreadable) {
      await event.requestKey();
    }

    bool phoneRefused(String type) =>
        (phone.client as GuardedClient).refused.contains((rogue.id, type));
    await waitUntil(
      'refusals',
      () =>
          phoneRefused(EventTypes.SecretSend) &&
          phoneRefused(EventTypes.ForwardedRoomKey),
    );
    await Future<void>.delayed(const Duration(seconds: 15));
    expect(phone.received, contains(EventTypes.SecretRequest));
    expect(rogue.received, isNot(contains(EventTypes.SecretSend)));
    expect(rogue.received, isNot(contains(EventTypes.ForwardedRoomKey)));
    expect(await searchDatabase(rogue), isEmpty);
    for (final event in unreadable) {
      expect(await isUnreadable(rogue, event.eventId), isTrue);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('known limit: another client without the guard does answer', () async {
    final laptop = await addLaptop();
    await laptop.client.encryption!.keyManager.loadAllKeysFromRoom(room);
    await laptop.read(room, 'before');
    await waitUntil(
      'trust in the asker',
      () => laptop.keysOf(rogue)?.verified ?? false,
    );
    await waitUntil(
      'trust in the laptop',
      () =>
          rogue.client.userDeviceKeys[rogue.client.userID]!.deviceKeys.values
              .where((d) => d.verified)
              .length >=
          3,
    );
    // The same requestKey() that the workplace client suppresses works here.
    // First, because the backup key would open the message too.
    final old = await phone.read(room, 'before');
    final locked = (await rogue.events(
      room,
    )).firstWhere((e) => e.eventId == old.eventId);
    expect(locked.type, EventTypes.Encrypted);
    // The SDK matches an answer only with the oldest request for a key. That
    // one is from the last test, from before this laptop signed in.
    rogue.client.encryption!.keyManager.outgoingShareRequests.clear();
    await locked.requestKey();
    await rogue.read(room, 'before');
    expect(rogue.received, contains(EventTypes.ForwardedRoomKey));
    expect(rogue.received, isNot(contains(EventTypes.SecretSend)));

    await rogue.client.encryption!.ssss.maybeRequestAll();
    await waitForSecrets(rogue);
  });
}
