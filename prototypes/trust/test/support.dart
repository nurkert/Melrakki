// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:trust_prototype/guards.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

final homeserver = Uri.parse(
  'http://127.0.0.1:${Platform.environment['TRUST_PORT'] ?? '28008'}',
);

/// Throwaway password for invented accounts on the local test server.
const _password = 'test-only';

Future<void> initCrypto() async {
  Logs().level = Level.error;
  sqfliteFfiInit();
  if (!vod.isInitialized()) await vod.init(libraryPath: 'build/native/');
}

/// Registers an invented account and returns its user name.
Future<String> register(String prefix) async {
  final name = '$prefix-${DateTime.now().microsecondsSinceEpoch}';
  final response = await http.post(
    homeserver.resolve('/_matrix/client/v3/register'),
    body: jsonEncode({
      'username': name,
      'password': _password,
      'inhibit_login': true,
      'auth': {'type': 'm.login.dummy'},
    }),
  );
  if (response.statusCode != 200) throw StateError(response.body);
  return name;
}

enum Kind { full, workplace, workplaceFiltered, stock }

/// One signed-in device with its own database folder.
class TestDevice {
  TestDevice._(this.kind, this.directory, this._allowed);

  final Kind kind;
  final Directory directory;
  final Set<FullDevice> _allowed;
  late Client client;
  late Database database;

  /// Types of all decrypted to-device events this device received.
  final received = <String>[];

  String get id => client.deviceID!;

  FullDevice get identity => (deviceId: id, ed25519Key: client.fingerprintKey);

  /// [allowed] holds the devices a [Kind.full] device shares secrets with.
  static Future<TestDevice> login(
    String user,
    Kind kind, {
    Set<FullDevice>? allowed,
  }) async {
    final device = TestDevice._(
      kind,
      Directory.systemTemp.createTempSync('trust-'),
      allowed ?? {},
    );
    await device._open();
    await device.client.checkHomeserver(homeserver, checkWellKnown: false);
    await device.client.login(
      LoginType.mLoginPassword,
      identifier: AuthenticationUserIdentifier(user: user),
      password: _password,
    );
    return device;
  }

  Future<void> _open() async {
    database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/matrix.sqlite',
      options: OpenDatabaseOptions(singleInstance: false),
    );
    const methods = {KeyVerificationMethod.numbers};
    const share = ShareKeysWith.crossVerified;
    if (kind == Kind.workplace || kind == Kind.workplaceFiltered) {
      final store = WorkplaceDatabase('trust', database: database);
      await store.open();
      client = WorkplaceClient(
        'trust',
        database: store,
        verificationMethods: methods,
        shareKeysWith: share,
        syncFilter: kind == Kind.workplaceFiltered
            ? workplaceSyncFilter()
            : null,
      );
    } else {
      final store = await MatrixSdkDatabase.init('trust', database: database);
      client = kind == Kind.full
          ? GuardedClient(
              'trust',
              database: store,
              verificationMethods: methods,
              shareKeysWith: share,
              fullDevices: _allowed,
            )
          : Client(
              'trust',
              database: store,
              verificationMethods: methods,
              shareKeysWith: share,
            );
    }
    client.onToDeviceEvent.stream.listen((e) => received.add(e.type));
  }

  /// Restarts the client and reads the [room] once, so that the later polling
  /// does not hit the SDK defect shown in database_race_test.dart.
  Future<void> restart(RoomId room) async {
    await restartUnread();
    await events(room);
  }

  /// Restarts the client without reading anything.
  Future<void> restartUnread() async {
    await client.dispose();
    await _open();
    await client.init();
  }

  Future<void> close() async {
    await client.dispose();
    directory.deleteSync(recursive: true);
  }

  /// The event ending in [text], once it has arrived and is readable. The SDK
  /// puts a quote of the original in front of a reply's own text.
  Future<Event> read(RoomId room, String text) => waitFor(
    'message "$text"',
    () async =>
        (await events(room)).where((e) => e.body.endsWith(text)).firstOrNull,
  );

  Future<List<Event>> events(RoomId room) async {
    final timeline = await client.getRoomById(room)!.getTimeline();
    timeline.cancelSubscriptions();
    return timeline.events;
  }

  DeviceKeys? keysOf(TestDevice other) => client
      .userDeviceKeys[other.client.userID]
      ?.deviceKeys[other.client.deviceID];
}

/// Polls [probe] until it returns something other than null.
Future<T> waitFor<T extends Object>(
  String what,
  Future<T?> Function() probe, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final result = await probe();
    if (result != null) return result;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Timed out waiting for $what');
}

Future<void> waitUntil(String what, bool Function() condition) =>
    waitFor(what, () async => condition() ? true : null);

/// An encrypted room of both accounts.
Future<RoomId> createSharedRoom(Client owner, Client guest) async {
  final id = await owner.createGroupChat(
    enableEncryption: true,
    invite: [guest.userID!],
  );
  await guest.joinRoom(id);
  await waitUntil('join', () {
    final room = guest.getRoomById(id);
    return room?.membership == Membership.join && room!.encrypted;
  });
  return id;
}

/// Verifies [other] from [phone] by comparing numbers, as a user would.
Future<void> verify(TestDevice phone, TestDevice other) async {
  final incoming = other.client.onKeyVerificationRequest.stream.first;
  await waitUntil('device list', () => phone.keysOf(other) != null);
  final ours = await phone.keysOf(other)!.startVerification();
  final theirs = await incoming;
  await theirs.acceptVerification();
  await waitUntil(
    'numbers',
    () =>
        ours.state == KeyVerificationState.askSas &&
        theirs.state == KeyVerificationState.askSas,
  );
  if (ours.sasNumbers.join() != theirs.sasNumbers.join()) {
    throw StateError('The numbers differ');
  }
  await ours.acceptSas();
  await theirs.acceptSas();
  await waitUntil(
    'end of verification',
    () =>
        ours.state == KeyVerificationState.done &&
        theirs.state == KeyVerificationState.done,
  );
  await waitUntil('signature', () => !other.client.isUnknownSession);
}
