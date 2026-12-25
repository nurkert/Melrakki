// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/matchers.dart';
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

  Future<Storage> newStorage() async {
    final storage = await Storage.temporary();
    storages.add(storage);
    return storage;
  }

  /// Our own app, by default with a cross-signed device.
  Future<MatrixAccount> signIn(
    String user, {
    Storage? storage,
    bool isSigned = true,
  }) async {
    final account = await (storage ?? await newStorage()).openAccount();
    accounts.add(account);
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    if (isSigned) await account.createIdentity();
    return account;
  }

  Future<Client> otherOf(String user) async {
    final client = await otherDevice(user);
    others.add(client);
    return client;
  }

  String idOf(MatrixAccount account) => account.identity!.userId;

  /// The timelines of a new chat, for [from] and [to].
  Future<(ChatTimeline, ChatTimeline)> newChat(
    MatrixAccount from,
    MatrixAccount to,
  ) async {
    final id = await from.createChat([idOf(to)]);
    await to.sdkClient!.joinRoom(RoomId(id));
    await to.sdkClient!.waitForRoomInSync(RoomId(id), join: true);
    return (await from.openTimeline(id), await to.openTimeline(id));
  }

  Matcher hasIssue(RecipientProblem problem, String userId) => contains(
    isA<RecipientIssue>()
        .having((i) => i.problem, 'problem', problem)
        .having((i) => i.userId, 'userId', userId),
  );

  /// What [client] can read of its newest messages.
  Future<List<String>> readable(Client client, String chat) async {
    final timeline = await client.getRoomById(RoomId(chat))!.getTimeline();
    timeline.cancelSubscriptions();
    return [
      for (final event in timeline.events)
        if (event.type == EventTypes.Message) event.body,
    ];
  }

  /// The types of the messages as the server has them.
  Future<List<String>> typesOnServer(MatrixAccount account, String chat) async {
    final page = await account.sdkClient!.getRoomEvents(
      RoomId(chat),
      Direction.b,
    );
    return [
      for (final event in page.chunk)
        if (event.type.startsWith('m.room.message') ||
            event.type == EventTypes.Encrypted)
          event.type,
    ];
  }

  test('two people write to each other, also after a restart', () async {
    final storage = await newStorage();
    final alice = await signIn(await register('alice'), storage: storage);
    final bob = await signIn(await register('bob'));
    final (atAlice, atBob) = await newChat(alice, bob);
    await atAlice.send('hello Bob');
    final received = await atBob.message('hello Bob');
    expect(received.protection, Protection.confirmed);
    await atBob.send('hello Alice');
    await atAlice.message('hello Alice');
    await atAlice.message('hello Bob', Delivery.sent);
    expect(atAlice.state.issues, isEmpty);
    final chat = alice.chats.single;
    expect((chat.isDirect, chat.isEncrypted), (true, true));

    // Reading ends the count, also at the server, and Bob hears nothing of it.
    await eventually(
      'the unread message',
      () async => alice.chats.single.unread == 1 ? true : null,
    );
    await alice.markRead(chat.id, tellOthers: false);
    await eventually(
      'the end of the count, here and at the server',
      () async =>
          alice.chats.single.unread == 0 &&
              alice.sdkClient!.rooms.single.notificationCount == 0
          ? true
          : null,
    );
    final receipts = bob.sdkClient!.rooms.single.receiptState;
    expect(receipts.global.otherUsers, isNot(contains(idOf(alice))));

    await alice.close();
    accounts.remove(alice);
    final again = await storage.openAccount();
    accounts.add(again);
    await again.reaches(AccountState.online);
    final timeline = await again.openTimeline(chat.id);
    await timeline.message('hello Alice');
    await timeline.send('back again');
    await atBob.message('back again');
  });

  test('a contact without keys: encrypted anyway, and visible', () async {
    final alice = await signIn(await register('alice'));
    final carol = '@${await register('carol')}:localhost';
    final id = await alice.createChat([carol]);
    expect(alice.chats.single.isEncrypted, isTrue);
    final timeline = await alice.openTimeline(id);
    await timeline.shows((s) => s.issues.isNotEmpty);
    expect(timeline.state.issues, hasIssue(RecipientProblem.noKeys, carol));
    await timeline.send('for later');
    await timeline.message('for later', Delivery.sent);
    expect(await typesOnServer(alice, id), [EventTypes.Encrypted]);
  });

  test('an unsigned device gets no key', () async {
    final alice = await signIn(await register('alice'));
    final name = await register('bob');
    final bob = await signIn(name);
    final rogue = await otherOf(name);
    final (atAlice, atBob) = await newChat(alice, bob);
    await atAlice.shows((s) => s.issues.isNotEmpty);
    expect(
      atAlice.state.issues,
      hasIssue(RecipientProblem.unconfirmedDevices, idOf(bob)),
    );
    await atAlice.send('only for signed devices');
    await atBob.message('only for signed devices');
    final chat = alice.chats.single.id;
    await eventually('the message at the unsigned device', () async {
      final last = rogue.getRoomById(RoomId(chat))?.lastEvent;
      return last?.type == EventTypes.Encrypted ? last : null;
    });
    expect(await readable(rogue, chat), isEmpty);
  });

  test('a changed identity stops sending until it is confirmed', () async {
    final alice = await signIn(await register('alice'));
    final name = await register('bob');
    final bob = await signIn(name);
    final (atAlice, atBob) = await newChat(alice, bob);
    await atAlice.send('before');
    await atBob.message('before');
    // What Bob can read out is what is known of him here.
    expect(bob.identityKey, isNotNull);
    expect(
      alice.sdkClient!.userDeviceKeys[idOf(bob)]!.masterKey!.publicKey,
      bob.identityKey,
    );

    final intruder = await otherOf(name);
    await intruder.initCryptoIdentity();
    final issue = (await atAlice.shows(
      (s) => s.issues.any((i) => i.problem == RecipientProblem.identityChanged),
    )).issues.single;
    expect(issue.userId, idOf(bob));
    await expectLater(
      atAlice.send('to whom?'),
      failsWith(AccountFailure.identityChanged),
    );
    // Neither past our interface.
    final room = alice.sdkClient!.rooms.single;
    await expectLater(
      room.sendTextEvent('to whom?'),
      throwsA(isA<MatrixException>()),
    );
    expect(await typesOnServer(alice, room.id), hasLength(1));
    expect(await readable(intruder, room.id), isEmpty);

    await expectLater(
      alice.confirmIdentity(issue.userId, 'another key'),
      failsWith(AccountFailure.identityChanged),
    );
    await alice.confirmIdentity(issue.userId, issue.identity!);
    await atAlice.send('after');
    await eventually(
      'the message at the confirmed device',
      () async =>
          (await readable(intruder, room.id)).contains('after') ? true : null,
    );
    expect(await readable(intruder, room.id), isNot(contains('before')));
  });

  test('secrets and old keys go to listed devices only', () async {
    final name = await register('alice');
    final alice = await signIn(name);
    final bob = await signIn(await register('bob'));
    final (atAlice, atBob) = await newChat(alice, bob);
    await atAlice.send('old');
    await atBob.message('old');
    final chat = RoomId(alice.chats.single.id);

    // Signed by Alice, so the SDK alone would give it everything.
    final work = await otherOf(name);
    final received = <String>[];
    work.onToDeviceEvent.stream.listen((e) => received.add(e.type));
    final client = alice.sdkClient!;
    final atPhone = await eventually(
      'the new device',
      () async =>
          client.userDeviceKeys[client.userID]?.deviceKeys[work.deviceID],
    );
    await atPhone.setVerified(true);
    final phone = await eventually('the signature', () async {
      final own = work.userDeviceKeys[work.userID]?.deviceKeys;
      final signatures = own?[work.deviceID]?.signatures?[work.userID];
      return (signatures?.length ?? 0) > 1 ? own![client.deviceID] : null;
    });
    await phone.setVerified(true, false);

    final locked = await eventually(
      'the old message',
      () async => work.getRoomById(chat)?.lastEvent,
    );
    Future<void> askForAll() async {
      for (final type in [
        EventTypes.MegolmBackup,
        EventTypes.CrossSigningSelfSigning,
        EventTypes.CrossSigningUserSigning,
      ]) {
        await work.encryption!.ssss.request(type, [phone]);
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
    }

    final asked = client.onToDeviceEvent.stream
        .where((e) => e.type == EventTypes.RoomKeyRequest)
        .first;
    await askForAll();
    await asked;
    // Answers would leave before this message does.
    await atAlice.send('new');
    await eventually(
      'the new message',
      () async => (await readable(work, chat)).contains('new') ? true : null,
    );
    expect(received, contains(EventTypes.RoomKey));
    expect(received, isNot(contains(EventTypes.SecretSend)));
    expect(received, isNot(contains(EventTypes.ForwardedRoomKey)));
    expect(await readable(work, chat), isNot(contains('old')));

    // What the SDK calls verified is no comparison.
    await expectLater(
      alice.ownIdentity.setOwner(work.deviceID!, isMine: true),
      failsWith(AccountFailure.wrongState),
    );

    // Control: the same requests work once the device is listed.
    work.verificationMethods = {KeyVerificationMethod.emoji};
    await compare(alice, work);
    await alice.ownIdentity.setOwner(work.deviceID!, isMine: true);
    await askForAll();
    await eventually(
      'the answers',
      () async =>
          // More if those from before were not dropped yet.
          received.where((t) => t == EventTypes.SecretSend).length >= 3 &&
              received.contains(EventTypes.ForwardedRoomKey)
          ? true
          : null,
    );

    // And stop when it is taken off the list.
    await alice.ownIdentity.setOwner(work.deviceID!, isMine: false);
    // Answers to what it asked before the no are on their way until here.
    await atAlice.send('taken back');
    await eventually(
      'what was sent before',
      () async =>
          (await readable(work, chat)).contains('taken back') ? true : null,
    );
    received.clear();
    await askForAll();
    await atAlice.send('last');
    await eventually(
      'the last message',
      () async => (await readable(work, chat)).contains('last') ? true : null,
    );
    expect(received, isNot(contains(EventTypes.SecretSend)));
  });

  test('killed while sending: nothing lost, doubled or readable', () async {
    const first = 'marker-arrived-without-answer';
    const second = 'marker-never-left';
    const third = 'marker-of-a-file';
    final bob = await signIn(await register('bob'));
    final name = await register('alice');
    final storage = await newStorage();
    final temporary = Directory.systemTemp.createTempSync('killed-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final key = storage.key.extractBytes();

    final app = await Process.start(
      '${Platform.environment['FLUTTER_ROOT']}/bin/dart',
      [
        'run',
        'test/support/killed_app.dart',
        Directory.current.path,
        storage.directory.path,
        base64Encode(key),
        name,
        idOf(bob),
        first,
        second,
        third,
      ],
      environment: {'TMPDIR': temporary.path},
    );
    final errors = app.stderr.transform(utf8.decoder).join();
    final output = <String>[];
    try {
      await for (final line
          in app.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .timeout(const Duration(minutes: 3))) {
        output.add(line);
        if (line.contains('!')) break;
      }
    } finally {
      app.kill(ProcessSignal.sigkill);
    }
    await app.exitCode;
    final chat = output.lastOrNull ?? fail(await errors);
    // Logs of the SDK would be here.
    expect('${output.join('\n')}\n${await errors}', isNot(contains(name)));
    expect(output, hasLength(1));

    await Future.wait([
      bob.sdkClient!.waitForRoomInSync(RoomId(chat), join: true),
      bob.sdkClient!.joinRoom(RoomId(chat)),
    ]);
    Iterable<File> files() => [storage.directory, temporary]
        .expand((d) => d.listSync(recursive: true))
        .whereType<File>()
        // Code that the Dart tool unpacks, not data.
        .where((f) => !f.path.contains('dart_native_assets'));
    expect(files().map((f) => f.path), contains(endsWith('.db-wal')));
    List<String> foundInFiles(Iterable<String> needles) => [
      for (final file in files())
        for (final needle in needles)
          if (latin1.decode(file.readAsBytesSync()).contains(needle))
            '$needle in ${file.path}',
    ];
    final needles = [
      first,
      second,
      third,
      name,
      testPassword,
      chat,
      'syt_', // how Synapse starts its access tokens
      latin1.decode(key),
      base64Encode(key),
      'SQLite format 3',
    ];
    expect(foundInFiles(needles), isEmpty);

    final alice = await storage.openAccount();
    accounts.add(alice);
    final timeline = await alice.openTimeline(chat);
    await timeline.message(second, Delivery.sent);
    await timeline.message(first, Delivery.sent);
    bool isFile(Message m) =>
        m.content is AttachmentContent && m.delivery == Delivery.sent;
    final sent = (await timeline.shows((s) => s.messages.any(isFile))).messages
        .firstWhere(isFile);
    final own = await timeline.attachments.load(sent.id, AttachmentPart.full);
    expect(utf8.decode(await own!.readAll()), startsWith('$third in the file'));
    expect(await typesOnServer(alice, chat), hasLength(3));
    final atBob = await bob.openTimeline(chat);
    await atBob.shows((s) => s.messages.length == 3);

    // Control: what the search looks for is there behind the encryption.
    await alice.close();
    accounts.remove(alice);
    final readable = await storage.dump();
    for (final needle in [
      first,
      second,
      '$third in the file',
      name,
      chat,
      'syt_',
    ]) {
      expect(readable, contains(needle));
    }
    expect(readable, isNot(contains(testPassword)));
    expect(foundInFiles(needles), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('the server ends the session', () async {
    final storage = await newStorage();
    final name = await register('alice');
    final alice = await signIn(name, storage: storage);
    final bob = await signIn(await register('bob'));
    final (atAlice, _) = await newChat(alice, bob);
    await atAlice.send('kept for a week');
    await atAlice.message('kept for a week', Delivery.sent);
    final token = alice.sdkClient!.accessToken!;
    await (await otherOf(name)).logoutAll();
    await alice.reaches(AccountState.ended);
    await alice.close();
    accounts.remove(alice);
    final rest = await storage.dump();
    expect(rest, contains('kept for a week'));
    expect(rest, isNot(contains(token)));
    expect(rest, isNot(contains('olm_account')));
  });

  test('signing out ends the session at the server', () async {
    final storage = await newStorage();
    final alice = await signIn(await register('alice'), storage: storage);
    final token = alice.sdkClient!.accessToken!;
    await alice.signOut(loseKeys: true);
    expect(alice.state, AccountState.signedOut);
    await expectLater(
      MatrixApi(
        homeserver: Uri.parse(homeserver!),
        accessToken: token,
      ).getTokenOwner(),
      throwsA(
        isA<MatrixException>().having(
          (e) => e.error,
          'error',
          MatrixError.M_UNKNOWN_TOKEN,
        ),
      ),
    );
    await alice.close();
    accounts.remove(alice);
    expect(await storage.dump(), isNot(contains(token)));
  });
}
