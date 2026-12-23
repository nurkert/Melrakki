// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The process under test. It is compiled ahead of time and started by the
// tests, so that every file it writes can be watched from outside.
// Reads one JSON object from stdin; keys and passwords never appear in the
// argument list, which other processes can read.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:matrix/matrix.dart';
import 'package:vault_prototype/matrix_session.dart';

late final Map<String, dynamic> job;

Future<void> main(List<String> arguments) async {
  job = jsonDecode(stdin.readLineSync()!) as Map<String, dynamic>;
  Logs().level = Level.error;
  await loadVodozemac(job['native'] as String);
  switch (arguments.single) {
    case 'chat':
      await chat();
    case 'restart':
      await restart();
    case 'write':
      await writeUntilKilled();
    case 'sync':
      await firstSync();
    default:
      throw ArgumentError(arguments.single);
  }
  await stdout.flush();
  exit(0);
}

Uint8List? get key =>
    job['key'] == null ? null : base64.decode(job['key'] as String);

Future<Client> open(String name) => createClient(
  '${job['directory']}/$name.db',
  key: key,
  homeserver: Uri.parse(job['homeserver'] as String),
  journalMode: job['journalMode'] as String,
);

void report(Map<String, Object?> result) => print(jsonEncode(result));

/// Two fresh devices meet in an encrypted room and exchange text and a file.
Future<void> chat() async {
  final marker = job['marker'] as String;
  final alice = await open('alice');
  final bob = await open('bob');
  await signIn(alice, job['alice'] as String, job['password'] as String);
  await signIn(bob, job['bob'] as String, job['password'] as String);

  final roomId = await alice.createGroupChat(
    groupName: 'room $marker',
    enableEncryption: true,
    invite: [bob.userID!],
  );
  await bob.joinRoom(roomId);
  await bob.waitForRoomInSync(roomId, join: true);
  final room = alice.getRoomById(roomId)!;
  while ((await room.requestParticipants([Membership.join])).length < 2) {
    await alice.oneShotSync();
  }

  final received = expectText(bob, 'to bob $marker');
  await room.sendTextEvent('to bob $marker');
  final event = await received;

  final receivedFile = bob.onTimelineEvent.stream.firstWhere(
    (e) => e.messageType == MessageTypes.File,
  );
  await room.sendFileEvent(
    MatrixFile(bytes: utf8.encode('file $marker'), name: '$marker.txt'),
  );
  final fileEvent = await receivedFile.timeout(const Duration(seconds: 30));
  final file = await fileEvent.downloadAndDecryptAttachment();

  final answered = expectText(alice, 'to alice $marker');
  await bob.getRoomById(roomId)!.sendTextEvent('to alice $marker');
  await answered;

  report({
    'room': roomId,
    'encryptedOnServer': event.originalSource?.type == EventTypes.Encrypted,
    'file': utf8.decode(file.bytes),
    'secrets': [alice.accessToken, bob.accessToken],
    'device': alice.deviceID,
  });
  await alice.dispose();
  await bob.dispose();
}

/// Opens the databases again without signing in, reads the old messages from
/// them and exchanges a new one.
Future<void> restart() async {
  final marker = job['marker'] as String;
  final alice = await open('alice');
  final bob = await open('bob');
  await alice.init();
  await bob.init();
  final roomId = RoomId(job['room'] as String);

  final timeline = await bob.getRoomById(roomId)!.getTimeline();
  final stored = [for (final e in timeline.events) e.body];

  final received = expectText(bob, 'again $marker');
  await alice.getRoomById(roomId)!.sendTextEvent('again $marker');
  await received;
  report({'device': alice.deviceID, 'stored': stored});
  await alice.dispose();
  await bob.dispose();
}

/// Sends messages without pause until the parent kills the process.
Future<void> writeUntilKilled() async {
  final alice = await open('alice');
  await alice.init();
  final room = alice.getRoomById(RoomId(job['room'] as String))!;
  print('writing');
  await stdout.flush();
  for (var i = 0; ; i++) {
    await Future.wait([
      for (var j = 0; j < 5; j++)
        room.sendTextEvent('$i.$j ${job['marker']} ' * 50),
    ]);
  }
}

/// Measures the first sync of a fresh device with an existing account.
Future<void> firstSync() async {
  final client = await open('sync');
  final processing = Stopwatch();
  client.onSyncStatus.stream.listen((update) {
    if (update.status == SyncStatus.processing) processing.start();
    if (update.status == SyncStatus.cleaningUp) processing.stop();
  });
  final total = Stopwatch()..start();
  await client.init(
    newToken: job['token'] as String,
    newUserID: UserId(job['user'] as String),
    newDeviceID: DeviceId(job['device'] as String),
    newDeviceName: 'bench',
    newHomeserver: client.homeserver,
  );
  total.stop();
  report({
    'totalMs': total.elapsedMicroseconds / 1000,
    'processingMs': processing.elapsedMicroseconds / 1000,
    'rooms': client.rooms.length,
  });
}

Future<Event> expectText(Client client, String text) => client
    .onTimelineEvent
    .stream
    .firstWhere(
      (event) => event.type == EventTypes.Message && event.body == text,
    )
    .timeout(const Duration(seconds: 30));
