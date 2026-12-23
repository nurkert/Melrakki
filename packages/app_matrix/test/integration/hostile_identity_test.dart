// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' show GroupSession, PkSigning;

import '../support/fake_device.dart';
import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/meddler.dart';
import '../support/storage.dart';

const _notFound = (404, {'errcode': 'M_NOT_FOUND', 'error': 'nothing'});

/// A server that lies about the identity of its user, and a line that breaks
/// in the middle. A real server stands behind both.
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

  Future<Storage> newStorage() async {
    final storage = await Storage.temporary();
    storages.add(storage);
    return storage;
  }

  Future<MatrixAccount> open(Storage storage, [Meddler? line]) async {
    final account = await storage.openAccount(httpClient: line);
    accounts.add(account);
    return account;
  }

  Future<MatrixAccount> signIn(String user, {Meddler? line}) async {
    final account = await open(await newStorage(), line);
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    return account;
  }

  bool isAboutIdentity(Passing p) =>
      p.path.contains('m.cross_signing.') ||
      p.path.contains('m.secret_storage.') ||
      p.path.contains('m.megolm_backup.v1') ||
      p.path.startsWith('/room_keys/version');

  /// Leaves [types] out of every sync.
  Object? withoutAccountData(Passing p, Object? json) {
    if (p.path == '/sync' && json is Map<String, Object?>) {
      json.remove('account_data');
    }
    return json;
  }

  Object? withoutMaster(Passing p, Object? json) {
    if (p.path == '/keys/query' && json is Map<String, Object?>) {
      json.remove('master_keys');
    }
    return withoutAccountData(p, json);
  }

  Iterable<Passing> writesOf(Meddler line) => [
    ...line.writes('/account_data/').where(isAboutIdentity),
    ...line.writes('/keys/device_signing'),
    ...line.writes('/room_keys/'),
  ];

  group('an identity that the server hides is not replaced', () {
    late String name;
    late String key;

    setUp(() async {
      name = await register('alice');
      key = await (await signIn(name)).createIdentity();
    });

    final lies = <String, void Function(Meddler line)>{
      'the public keys': (line) => line.change = withoutMaster,
      'the secrets': (line) => line
        ..change = withoutAccountData
        ..answer = (p) =>
            p.method == 'GET' && isAboutIdentity(p) ? _notFound : null,
      'all but the secrets': (line) => line
        ..change = withoutMaster
        ..answer = (p) =>
            p.path.startsWith('/room_keys/version') ? _notFound : null,
      'all but the backup': (line) => line
        ..change = withoutMaster
        ..answer = (p) => p.path.contains('/account_data/') ? _notFound : null,
    };
    for (final MapEntry(key: what, value: lie) in lies.entries) {
      test(what, () async {
        final line = Meddler();
        lie(line);
        final tablet = await signIn(name, line: line);
        await tablet.ownIdentity.refresh();
        expect(
          tablet.ownIdentity.status.state,
          anyOf(IdentityState.incomplete, IdentityState.unconfirmed),
        );
        await expectLater(
          tablet.ownIdentity.begin(),
          failsWith(AccountFailure.identityExists),
        );
        await expectLater(
          tablet.ownIdentity.confirmWithKey(key),
          tablet.ownIdentity.status.takesKey
              ? completes
              : failsWith(AccountFailure.wrongState),
        );
        expect(writesOf(line), isEmpty);
      });
    }

    test('by an error', () async {
      for (final path in [
        '/keys/query',
        '/account_data/m.cross_signing',
        '/account_data/m.secret_storage',
        '/room_keys/version',
      ]) {
        final line = Meddler();
        final tablet = await signIn(name, line: line);
        line
          ..change = withoutMaster
          ..answer = (p) => p.path.contains(path)
              ? (403, {'errcode': 'M_FORBIDDEN', 'error': 'invented'})
              : isAboutIdentity(p)
              ? _notFound
              : null;
        await tablet.sdkClient!.encryption!.ssss.clearCache();
        await expectLater(
          tablet.ownIdentity.begin(),
          throwsA(isA<AccountException>()),
        );
        expect(tablet.ownIdentity.status.state, isNot(IdentityState.missing));
        expect(writesOf(line), isEmpty);
      }
    });
  });

  test('a confirmed device stays confirmed when all is hidden', () async {
    final line = Meddler();
    final alice = await signIn(await register('alice'), line: line);
    await alice.createIdentity();
    line
      ..change = withoutMaster
      ..answer = (p) =>
          p.method == 'GET' && isAboutIdentity(p) ? _notFound : null;
    await alice.ownIdentity.refresh();
    expect(alice.ownIdentity.status.state, IdentityState.confirmed);
    await expectLater(
      alice.ownIdentity.begin(),
      failsWith(AccountFailure.identityExists),
    );
  });

  test("the SDK's own functions replace nothing", () async {
    final name = await register('alice');
    final line = Meddler();
    final alice = await signIn(name, line: line);
    await alice.createIdentity();
    final identity = alice.identityKey;
    line.passed.clear();
    final client = alice.sdkClient!;
    await expectLater(client.initCryptoIdentity(), throwsA(anything));
    await expectLater(client.deleteRoomKeysVersion('1'), throwsA(anything));
    await expectLater(client.deleteRoomKeys('1'), throwsA(anything));
    await expectLater(
      client.putRoomKeysVersion(
        '1',
        BackupAlgorithm.mMegolmBackupV1Curve25519AesSha2,
        {'public_key': 'invented'},
      ),
      throwsA(anything),
    );
    expect(writesOf(line), isEmpty);
    expect(alice.identityKey, identity);
  });

  test('an identity of the server is never proven', () async {
    final name = await register('alice');
    final first = await signIn(name);
    final key = await first.createIdentity();
    final user = first.identity!.userId;

    // The server names itself an identity and signs the new device with it.
    final master = PkSigning();
    final signing = PkSigning();
    final line = Meddler()
      ..change = (p, json) {
        if (p.path != '/keys/query' || json is! Map<String, Object?>) {
          return json;
        }
        json['master_keys'] = {
          user: crossSigningKey(user, master, ['master']),
        };
        json['self_signing_keys'] = {
          user: crossSigningKey(user, signing, [
            'self_signing',
          ], signedBy: master),
        };
        final devices = (json['device_keys']! as Map<String, Object?>)[user];
        for (final device in (devices as Map<String, Object?>? ?? {}).values) {
          signDevice(device! as Map<String, Object?>, user, signing);
        }
        return json;
      };
    final tablet = await signIn(name, line: line);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    final client = tablet.sdkClient!;
    expect(
      client.userDeviceKeys[user]!.deviceKeys[client.deviceID]!
          .hasValidSignatureChain(verifiedByTheirMasterKey: true),
      isTrue,
      reason: 'otherwise this proves nothing',
    );
    expect(tablet.identityKey, isNull);
    await expectLater(
      tablet.ownIdentity.confirmWithKey(key),
      failsWith(AccountFailure.identityMismatch),
    );
    expect(tablet.ownIdentity.status.state, IdentityState.unconfirmed);

    // The comparison with the real device fails as well.
    final asked = first.ownIdentity.requests.first;
    final id = client.deviceID!;
    await eventually(
      'the tablet in the list',
      () async => (await first.ownIdentity.devices()).any((d) => d.id == id)
          ? true
          : null,
    );
    final request = tablet.ownIdentity.requests.first;
    final started = await first.ownIdentity.compareDevice(id);
    final answered = await request;
    await answered.accept();
    asked.ignore();
    await started.reaches(ComparisonState.comparing);
    await answered.reaches(ComparisonState.comparing);
    await started.answer(isSame: true);
    await answered.answer(isSame: true);
    await answered.reaches(ComparisonState.mismatch);
    await tablet.ownIdentity.refresh();
    expect(tablet.ownIdentity.status.state, IdentityState.unconfirmed);
    expect(tablet.identityKey, isNull);
  });

  test('a passphrase with absurd rounds does not stop the app', () async {
    final name = await register('alice');
    final other = await otherDevice(name);
    others.add(other);
    await other.initCryptoIdentity(passphrase: 'an invented one');
    Object? slow(Passing p, Object? json) {
      void change(Object? content) {
        if (content case {'passphrase': final Map<String, Object?> info}) {
          info['iterations'] = 2000000000;
        }
      }

      if (p.path.contains('m.secret_storage.key.')) change(json);
      if (json case {'account_data': {'events': final List<Object?> events}}) {
        for (final event in events) {
          change((event! as Map<String, Object?>)['content']);
        }
      }
      return json;
    }

    final alice = await signIn(name, line: Meddler()..change = slow);
    await alice.ownIdentity.reaches(IdentityState.unconfirmed);
    await expectLater(
      alice.ownIdentity
          .confirmWithKey('an invented one')
          .timeout(const Duration(seconds: 20)),
      failsWith(AccountFailure.wrongRecoveryKey),
    );
  });

  test('approval on a page: only a safe one, and only on request', () async {
    final line = Meddler();
    Map<String, Object?> challenge(String stage, Map<String, Object?> params) =>
        {
          'session': 'invented',
          'flows': [
            {
              'stages': [stage],
            },
          ],
          'params': {stage: params},
        };
    const reset = 'org.matrix.cross_signing_reset';
    var stage = reset;
    var params = <String, Object?>{'url': 'https://example.test/approve'};
    var isApproved = false;
    line.answer = (p) => p.path == '/keys/device_signing/upload' && !isApproved
        ? (401, challenge(stage, params))
        : null;

    Future<List<ApprovalRequest>> createWith(
      MatrixAccount account,
      Matcher outcome,
    ) async {
      isApproved = false;
      final asked = <ApprovalRequest>[];
      await account.ownIdentity.refresh();
      final setup = await account.ownIdentity.begin();
      await expectLater(
        setup.finish(
          setup.recoveryKey,
          approve: (request) async {
            asked.add(request);
            // The first time the user comes back too early.
            isApproved = asked.length > 1;
            return '';
          },
        ),
        outcome,
      );
      return asked;
    }

    final alice = await signIn(await register('alice'), line: line);
    for (final bad in [
      'http://example.test/approve',
      'javascript:alert(1)',
      'https://user:word@example.test/approve',
      'file:///etc/passwd',
    ]) {
      params = {'url': bad};
      expect(
        await createWith(alice, failsWith(AccountFailure.refused)),
        isEmpty,
      );
    }
    params = {'url': 'https://example.test/approve'};
    final asked = await createWith(alice, completes);
    expect(asked.map((r) => '${r.page}'), [
      'https://example.test/approve',
      'https://example.test/approve',
    ]);
    expect(asked.map((r) => r.isRepeated), [false, true]);
    expect(asked.map((r) => r.isLasting), [true, true]);
    await alice.ownIdentity.shows((s) => s.isComplete);

    stage = AuthenticationTypes.sso;
    params = {};
    final bob = await signIn(await register('bob'), line: line);
    final pages = await createWith(bob, completes);
    expect(
      '${pages.first.page}',
      '$homeserver/_matrix/client/v3/auth/m.login.sso/fallback/web'
          '?session=invented',
    );
    expect(pages.first.isLasting, isFalse);
  });

  /// At which step the line breaks, and whether the server still got it.
  final steps = <(String, bool, bool Function(Passing))>[
    for (final (name, path) in [
      ('the description of the key', '/account_data/m.secret_storage.key.'),
      ('the public keys', '/keys/device_signing/upload'),
      ('the choice of the key', '/account_data/m.secret_storage.default_key'),
      ('the master key', '/account_data/m.cross_signing.master'),
      ('the signing key', '/account_data/m.cross_signing.self_signing'),
      ('the signature', '/keys/signatures/upload'),
      ('the backup', '/room_keys/version'),
      ('the secret of the backup', '/account_data/m.megolm_backup.v1'),
    ])
      for (final isAfter in [false, true])
        (name, isAfter, (p) => p.method != 'GET' && p.path.contains(path)),
  ];

  /// [before] is where the set-up begins: nothing there, on the device that
  /// has the identity to be replaced, or on another one.
  Future<void> interrupt(
    String before,
    String what,
    bool isAfter,
    bool Function(Passing) isStep,
  ) async {
    final where = '$before, ${isAfter ? 'after' : 'before'} $what';
    final isReset = before != 'the first';
    final storage = await newStorage();
    final line = Meddler();
    final name = await register('alice');
    String? oldKey;
    if (before == 'elsewhere') {
      oldKey = await (await signIn(name)).createIdentity();
    }
    final alice = await open(storage, line);
    await alice.signInAs(name);
    if (before == 'here') oldKey = await alice.createIdentity();
    final user = alice.sdkClient!.userID!;
    Future<String?> onServer(MatrixAccount account) async =>
        (await account.sdkClient!.queryKeys({user: []}))
            .masterKeys?[user]
            ?.publicKey;
    await alice.ownIdentity.shows(
      (s) => isReset ? s.takesKey : s.state == IdentityState.missing,
    );
    final oldIdentity = await onServer(alice);
    isAfter ? line.cutsAfter = isStep : line.cutsBefore = isStep;
    IdentitySetup? setup;
    String? key;
    await expectLater(
      () async {
        setup = await alice.ownIdentity.begin(replace: isReset);
        key = setup!.recoveryKey;
        await setup!.finish(key!, approve: byPassword);
      }(),
      throwsA(isA<AccountException>()),
      reason: where,
    );
    expect(line.isCut, isTrue, reason: where);
    if (setup != null) {
      // Nothing that can be tried again, and no word about the key that only
      // the server can say.
      expect(setup!.isOver, isTrue, reason: where);
      expect(
        alice.ownIdentity.status.shownKey,
        isNot(ShownKey.worthless),
        reason: where,
      );
    }
    await alice.close();
    accounts.remove(alice);

    final again = await open(storage);
    await again.reaches(AccountState.online);
    await again.ownIdentity.refresh();
    final identity = again.ownIdentity;
    final isNew = await onServer(again) != oldIdentity;
    final status = identity.status;
    // Never as if somebody else had done it, also not for the chats.
    expect(status.state, isNot(IdentityState.changed), reason: where);
    expect(
      (again.sdkClient! as MatrixClient).changedIdentityOf(user),
      isNull,
      reason: where,
    );
    expect(
      status.state == IdentityState.missing,
      !isReset && !isNew,
      reason: where,
    );
    if (!isNew) {
      expect(
        status.shownKey,
        key == null ? ShownKey.none : ShownKey.worthless,
        reason: where,
      );
    }
    if (status.shownKey == ShownKey.worthless && status.takesKey) {
      await expectLater(
        identity.confirmWithKey(key!),
        failsWith(AccountFailure.wrongRecoveryKey),
        reason: where,
      );
    }
    var valid = isNew ? key : oldKey;
    switch (status.state) {
      case IdentityState.missing:
        valid = await again.createIdentity();
      case IdentityState.incomplete:
        expect(status.takesKey, isFalse, reason: where);
        expect(status.shownKey, ShownKey.worthless, reason: where);
        await expectLater(
          identity.begin(),
          failsWith(AccountFailure.identityExists),
          reason: where,
        );
        valid = await again.createIdentity(replace: true);
      case IdentityState.unconfirmed:
        // What the user wrote down is worth something already.
        if (isNew) expect(status.shownKey, ShownKey.works, reason: where);
        await identity.confirmWithKey(valid!);
      case IdentityState.confirmed:
        // Only the backup can still need the key.
        final isLocked = status.backup == BackupState.locked;
        if (isNew) {
          expect(
            status.shownKey,
            isLocked ? ShownKey.works : ShownKey.none,
            reason: where,
          );
        }
        if (isLocked) await identity.confirmWithKey(valid!);
      case IdentityState.unknown || IdentityState.changed:
        fail('$where: ${status.state}');
    }
    final now = await identity.shows((s) => s.backup != BackupState.restoring);
    if (now.backup != BackupState.active) {
      // Offered with the same key, and nothing goes round in circles.
      expect(now.backup, isNot(BackupState.locked), reason: where);
      await identity.renewBackup(valid!);
    }
    await identity.shows((s) => s.isComplete && s.backup == BackupState.active);
    await identity.forgetShownKey();
    expect(identity.status.shownKey, ShownKey.none, reason: where);
    await again.close();
    accounts.remove(again);
  }

  for (final before in ['the first', 'here', 'elsewhere']) {
    final what = before == 'the first'
        ? 'a set-up'
        : 'a reset, identity $before';
    test('$what, interrupted at any step, can be continued', () async {
      // All at once: the SDK waits a minute for news from a dead line.
      await Future.wait([
        for (final (what, isAfter, isStep) in steps)
          interrupt(before, what, isAfter, isStep),
      ]);
    });
  }

  test('what a sync leaves out does not make a key worthless', () async {
    final storage = await newStorage();
    final line = Meddler();
    final name = await register('alice');
    final alice = await open(storage, line);
    await alice.signInAs(name);
    await alice.createIdentity();
    final setup = await alice.ownIdentity.begin(replace: true);
    final key = setup.recoveryKey;
    // The last secret is stored, and this device never hears of it.
    line.cutsAfter = (p) =>
        p.method == 'PUT' && p.path.contains('m.cross_signing.user_signing');
    await expectLater(
      setup.finish(key, approve: byPassword),
      throwsA(isA<AccountException>()),
    );
    await alice.close();
    accounts.remove(alice);
    final again = await open(storage, Meddler()..change = withoutAccountData);
    final shown = await again.ownIdentity.shows(
      (s) => const {ShownKey.works, ShownKey.worthless}.contains(s.shownKey),
    );
    expect(shown.shownKey, ShownKey.works);
    await again.ownIdentity.confirmWithKey(key);
    expect(again.ownIdentity.status.isComplete, isTrue);
  });

  test('a key on the screen when the app ends is worthless', () async {
    final storage = await newStorage();
    final name = await register('alice');
    final alice = await open(storage);
    await alice.signInAs(name);
    await alice.ownIdentity.reaches(IdentityState.missing);
    await alice.ownIdentity.begin();
    expect(alice.ownIdentity.status.shownKey, ShownKey.none);
    await alice.close();
    accounts.remove(alice);
    final again = await open(storage);
    await again.ownIdentity.shows((s) => s.shownKey == ShownKey.worthless);
    await again.createIdentity();
    expect(again.ownIdentity.status.shownKey, ShownKey.none);
  });

  test('offline: the key stays good for another try', () async {
    final line = Meddler();
    final alice = await signIn(await register('alice'), line: line);
    await alice.ownIdentity.reaches(IdentityState.missing);
    final setup = await alice.ownIdentity.begin();
    line.isCut = true;
    await expectLater(
      setup.finish(setup.recoveryKey, approve: byPassword),
      failsWith(AccountFailure.unreachable),
    );
    expect(setup.isOver, isFalse);
    line.isCut = false;
    await setup.finish(setup.recoveryKey, approve: byPassword);
    await alice.ownIdentity.shows((s) => s.isComplete);
  });

  test('a device that only the server vouches for gets no key', () async {
    final line = Meddler();
    final alice = await signIn(await register('alice'), line: line);
    await alice.ownIdentity.reaches(IdentityState.missing);
    final user = alice.identity!.userId;
    final bob = await signIn(await register('bob'));
    await bob.createIdentity();
    final master = PkSigning();
    final signing = PkSigning();
    final spy = FakeDevice(user, 'SERVERSPY');
    line.change = (p, json) {
      if (p.path == '/keys/claim') {
        final keys = (json! as Map<String, Object?>)['one_time_keys']!;
        (keys as Map<String, Object?>).addAll(
          spy.claim()['one_time_keys']! as Map<String, Object?>,
        );
      }
      if (p.path != '/keys/query' || json is! Map<String, Object?>) {
        return json;
      }
      final listed = json['device_keys']! as Map<String, Object?>;
      if (listed[user] case final Map<String, Object?> devices) {
        devices[spy.id] = spy.keys(signedBy: signing);
        json['master_keys'] = {
          ...?json['master_keys'] as Map<String, Object?>?,
          user: crossSigningKey(user, master, ['master']),
        };
        json['self_signing_keys'] = {
          ...?json['self_signing_keys'] as Map<String, Object?>?,
          user: crossSigningKey(user, signing, [
            'self_signing',
          ], signedBy: master),
        };
      }
      return json;
    };
    await alice.ownIdentity.refresh();
    expect(alice.ownIdentity.status.state, IdentityState.unconfirmed);
    final device = alice.sdkClient!.userDeviceKeys[user]!.deviceKeys[spy.id]!;
    expect(device.encryptToDevice, isTrue, reason: 'the SDK would send it');
    final chat = await alice.createChat([bob.identity!.userId]);
    final timeline = await alice.openTimeline(chat);
    await timeline.send('for Bob only');
    await timeline.message('for Bob only', Delivery.sent);
    final reached = jsonEncode([
      for (final p in line.writes('/sendToDevice/m.room.encrypted')) p.body,
    ]);
    expect(reached, contains(bob.sdkClient!.deviceID));
    expect(reached, isNot(contains(spy.id)));
  });

  test('a hidden backup is replaced only on request', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    final key = await alice.createIdentity();
    await alice.ownIdentity.shows((s) => s.backup == BackupState.active);
    final version =
        (await alice.sdkClient!.getRoomKeysVersionCurrent()).version;
    final line = Meddler()
      ..answer = (p) =>
          p.method == 'GET' && p.path.startsWith('/room_keys/version')
          ? _notFound
          : null;
    final tablet = await signIn(name, line: line);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.ownIdentity.confirmWithKey(key);
    expect(tablet.ownIdentity.status.state, IdentityState.confirmed);
    expect(tablet.ownIdentity.status.backup, BackupState.withheld);
    expect([
      ...line.writes('/room_keys/'),
      ...line.writes('m.megolm_backup'),
    ], isEmpty);
    // The guard as well, whoever asks.
    await expectLater(
      tablet.sdkClient!.postRoomKeysVersion(
        BackupAlgorithm.mMegolmBackupV1Curve25519AesSha2,
        {'public_key': 'invented'},
      ),
      throwsA(anything),
    );

    line.answer = null;
    await tablet.ownIdentity.refresh();
    await tablet.ownIdentity.shows((s) => s.backup == BackupState.active);
    expect(
      (await alice.sdkClient!.getRoomKeysVersionCurrent()).version,
      version,
    );
  });

  test('an account whose app keeps no recovery key', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    await alice.createIdentity();
    // As if the other app had never stored anything for one.
    final tablet = await signIn(
      name,
      line: Meddler()
        ..change = withoutAccountData
        ..answer = (p) => p.method == 'GET' && p.path.contains('/account_data/')
            ? _notFound
            : null,
    );
    await tablet.ownIdentity.shows((s) => s.hasOtherDevices);
    final asked = alice.ownIdentity.requests.first;
    final started = await tablet.ownIdentity.compareDevice();
    final request = await asked;
    await request.accept();
    await started.reaches(ComparisonState.comparing);
    await request.reaches(ComparisonState.comparing);
    await started.answer(isSame: true);
    await request.answer(isSame: true);
    await started.reaches(ComparisonState.confirmed);
    final status = await tablet.ownIdentity.reaches(IdentityState.confirmed);
    expect(status.lacksRecovery, isTrue);
    expect(status.hasOtherDevices, isTrue);
    await tablet.ownIdentity.refresh();
    // It is the user's, but it cannot be opened from here.
    expect(tablet.ownIdentity.status.backup, BackupState.locked);
    // Another comparison would bring nothing.
    await expectLater(
      tablet.ownIdentity.compareDevice(),
      failsWith(AccountFailure.wrongState),
    );
  });

  test('a false entry in the backup replaces and proves nothing', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    final key = await alice.createIdentity();
    final bob = await signIn(await register('bob'));
    await bob.createIdentity();
    final chat = RoomId(await bob.createChat([alice.identity!.userId]));
    await alice.sdkClient!.joinRoom(chat);
    await alice.sdkClient!.waitForRoomInSync(chat, join: true);
    final atBob = await bob.openTimeline(chat);
    await atBob.send('a real one');
    final atAlice = await alice.openTimeline(chat);
    await atAlice.message('a real one');
    await alice.ownIdentity.shows((s) => s.backup == BackupState.active);

    // A session that is known from its second message on.
    final keys = alice.sdkClient!.encryption!.keyManager;
    Future<void> restore(String id, String exported) =>
        keys.setInboundGroupSession(chat, id, 'invented', {
          'algorithm': AlgorithmTypes.megolmV1AesSha2,
          'session_key': exported,
        }, forwarded: true);
    final group = GroupSession();
    final inbound = group.toInbound();
    await restore(group.sessionId, inbound.exportAt(1)!);
    final known = keys.getInboundGroupSession(chat, group.sessionId);
    expect(known!.inboundGroupSession!.firstKnownIndex, 1);
    await restore(group.sessionId, exportOf(GroupSession()));
    expect(keys.getInboundGroupSession(chat, group.sessionId), same(known));
    // Under the right ID, but with an invented ratchet: the public key is all
    // that the server needs for that.
    String forged(GroupSession group) {
      final bytes = Uint8List(165)..[0] = 1;
      bytes.setRange(
        133,
        165,
        base64.decode(base64.normalize(group.sessionId)),
      );
      return base64.encode(bytes).replaceAll('=', '');
    }

    await restore(group.sessionId, forged(group));
    expect(keys.getInboundGroupSession(chat, group.sessionId), same(known));
    // Nor does one that came first keep out what a device sends.
    final late = GroupSession();
    await restore(late.sessionId, forged(late));
    final signed = late.sessionKey;
    final text = late.encrypt('one');
    String read() => keys
        .getInboundGroupSession(chat, late.sessionId)!
        .inboundGroupSession!
        .decrypt(text)
        .plaintext;
    expect(read, throwsA(anything));
    await keys.setInboundGroupSession(chat, late.sessionId, 'a device', {
      'algorithm': AlgorithmTypes.megolmV1AesSha2,
      'session_key': signed,
    });
    expect(read(), 'one');
    // Control: the same session from its first message on is taken.
    await restore(group.sessionId, exportOf(group));
    expect(
      keys
          .getInboundGroupSession(chat, group.sessionId)!
          .inboundGroupSession!
          .firstKnownIndex,
      0,
    );

    // What comes from the backup proves nobody.
    final tablet = await signIn(name);
    await tablet.ownIdentity.reaches(IdentityState.unconfirmed);
    await tablet.ownIdentity.confirmWithKey(key);
    await tablet.ownIdentity.shows((s) => s.backup == BackupState.active);
    final timeline = await tablet.openTimeline(chat);
    final message = await timeline.message('a real one');
    expect(message.protection, Protection.restored);
  });

  test('requests of strangers are not shown', () async {
    final alice = await signIn(await register('alice'));
    await alice.createIdentity();
    final stranger = await otherDevice(await register('stranger'));
    others.add(stranger);
    stranger.verificationMethods = {KeyVerificationMethod.emoji};
    await stranger.initCryptoIdentity();
    final shown = <IdentityComparison>[];
    alice.ownIdentity.requests.listen(shown.add);
    final arrived = alice.sdkClient!.onKeyVerificationRequest.stream.first;
    await stranger.updateUserDeviceKeys(
      additionalUsers: {alice.identity!.userId},
    );
    await alice.sdkClient!.updateUserDeviceKeys(
      additionalUsers: {stranger.userID!},
    );
    await stranger
        .userDeviceKeys[alice.identity!.userId]!
        .deviceKeys[alice.sdkClient!.deviceID]!
        .startVerification();
    await arrived.timeout(const Duration(seconds: 30));
    await Future<void>.delayed(Duration.zero);
    expect(shown, isEmpty);
  });
}

/// A device as the server lists it, with one more signature.
void signDevice(Map<String, Object?> device, String user, PkSigning key) {
  final text = jsonEncode(
    sorted({
      for (final MapEntry(key: name, :value) in device.entries)
        if (name != 'signatures' && name != 'unsigned') name: value,
    }),
  );
  final signatures = device['signatures']! as Map<String, Object?>;
  (signatures[user]! as Map<String, Object?>)['ed25519:'
      '${key.publicKey.toBase64()}'] = key
      .sign(text)
      .toBase64();
}
