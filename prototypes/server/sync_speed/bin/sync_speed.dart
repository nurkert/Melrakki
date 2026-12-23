// SPDX-License-Identifier: AGPL-3.0-or-later
//
// sync_speed first|resume|send|quit <mode> <account.json> <folder>
//
// first   signs in and runs the first sync into an empty database
// send    another user sends one real encrypted message into 50 rooms
// resume  starts from that database and catches up
// quit    signs the device out
//
// The mode is "default" or any of these words joined by hyphens:
//
// slim     asks for little in the first sync, see slimFilter
// offload  decodes sync answers in a helper isolate
// isolate  runs the whole SDK in a second isolate that sends the finished chat
//          list over; "interface" then holds the stalls of the main isolate
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:matrix/matrix.dart';
import 'package:sync_speed/clients.dart';
import 'package:sync_speed/stall_meter.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

const changedRooms = 50;
final homeserver = Uri.parse('http://127.0.0.1:18008');

Future<void> main(List<String> arguments) async {
  final [step, mode, accountFile, folder] = arguments;
  final account =
      jsonDecode(await File(accountFile).readAsString())
          as Map<String, dynamic>;
  await initSdk();
  final reader = '$folder/reader.db';
  final marker = '$folder/marker.txt';
  switch (step) {
    case 'first':
      await measure(mode, (list) => first(mode, account, reader, list));
    case 'send':
      await send(account, '$folder/sender.db', marker);
    case 'resume':
      await measure(
        mode,
        (list) => resume(mode, account, reader, marker, list),
      );
    case 'quit':
      final client = await openClient(mode, reader);
      await client.init(waitForFirstSync: false);
      await client.logout();
  }
  exit(0);
}

/// Needed once in every isolate that runs the SDK.
Future<void> initSdk() async {
  Logs().level = Level.error;
  await vod.init(libraryPath: Platform.environment['VODOZEMAC_PATH']!);
}

typedef Json = Map<String, Object?>;
typedef ChatRows = List<(String, String)>;

/// Runs [work] where [mode] wants it and prints the numbers it returns.
Future<void> measure(
  String mode,
  Future<Json> Function(void Function(ChatRows) showList) work,
) async {
  final Json result;
  if (mode.contains('isolate')) {
    final clock = Stopwatch()..start();
    final meter = StallMeter()..start();
    final lists = ReceivePort();
    int? shown;
    lists.listen((rows) => shown ??= clock.elapsedMilliseconds);
    final inner = await _inIsolate(work, lists.sendPort);
    meter.stop();
    lists.close();
    result = {...inner, 'shownMs': shown, 'interface': meter.toJson()};
  } else {
    result = await work((_) {});
  }
  stdout.writeln(jsonEncode(result));
}

// Separate, so that the closure sent over captures nothing it cannot send.
Future<Json> _inIsolate(
  Future<Json> Function(void Function(ChatRows)) work,
  SendPort lists,
) => Isolate.run(() async {
  await initSdk();
  return work(lists.send);
});

/// Everything a chat list row shows; proves that the list is usable.
ChatRows chatList(Client client) => [
  for (final room in client.rooms)
    (
      room.getLocalizedDisplayname(),
      room.lastEvent?.calcLocalizedBody(const MatrixDefaultLocalizations()) ??
          '',
    ),
];

Future<void> signIn(Client client, String user, String password) async {
  client.homeserver = homeserver;
  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user),
    password: password,
  );
}

Future<Json> first(
  String mode,
  Map<String, dynamic> account,
  String database,
  void Function(ChatRows) showList,
) async {
  final client = await openClient(mode, database);
  final clock = Stopwatch()..start();
  final meter = StallMeter()..start();
  late int signedIn, answered;
  // `login` gives the first request 10 s; the sync loop then tries again.
  var failedAttempts = 0;
  client.onSyncStatus.stream
      .where((update) => update.status == SyncStatus.error)
      .listen((_) => failedAttempts++);
  final finished = client.onSyncStatus.stream.firstWhere(
    (update) => update.status == SyncStatus.finished,
  );
  client.onLoginStateChanged.stream
      .firstWhere((state) => state == LoginState.loggedIn)
      .then((_) => signedIn = clock.elapsedMilliseconds);
  client.onSyncStatus.stream
      .firstWhere((update) => update.status == SyncStatus.processing)
      .then((_) => answered = clock.elapsedMilliseconds);
  Json? usable;
  final list = client.onSync.stream.first.then((_) {
    client.backgroundSync = false;
    final before = clock.elapsedMicroseconds;
    final rows = chatList(client);
    if (rows.length != account['rooms']) {
      throw StateError('${rows.length} rooms instead of ${account['rooms']}');
    }
    usable = {
      'usableMs': clock.elapsedMilliseconds,
      'buildListMs': (clock.elapsedMicroseconds - before) / 1000,
      'untilUsable': meter.toJson(),
    };
    showList(rows);
  });
  await signIn(client, account['user'], account['password']);
  await list;
  await finished;
  final settled = clock.elapsedMilliseconds;
  meter.stop();
  return {
    'failedAttempts': failedAttempts,
    'signedInMs': signedIn,
    'answeredMs': answered,
    ...?usable,
    'settledMs': settled,
    'untilSettled': meter.toJson(),
    'databaseMb': File(database).lengthSync() / 1e6,
  };
}

Future<Json> resume(
  String mode,
  Map<String, dynamic> account,
  String database,
  String markerFile,
  void Function(ChatRows) showList,
) async {
  final marker = await File(markerFile).readAsString();
  final clock = Stopwatch()..start();
  final meter = StallMeter()..start();
  final client = await openClient(mode, database);
  client.backgroundSync = false;
  late int answered;
  client.onSyncStatus.stream
      .firstWhere((update) => update.status == SyncStatus.processing)
      .then((_) => answered = clock.elapsedMilliseconds);
  Json? usable;
  final synced = client.onSync.stream.first.then((_) {
    final rows = chatList(client);
    usable = {
      'usableMs': clock.elapsedMilliseconds,
      'decryptedPreviews': rows.where((row) => row.$2.contains(marker)).length,
      'untilUsable': meter.toJson(),
    };
    showList(rows);
  });
  final firstSync = client.init(waitForFirstSync: true);
  await client.onLoginStateChanged.stream.firstWhere(
    (state) => state == LoginState.loggedIn,
  );
  final cached = clock.elapsedMilliseconds;
  await firstSync;
  await synced;
  final settled = clock.elapsedMilliseconds;
  meter.stop();
  return {
    'cachedListMs': cached,
    'answeredMs': answered,
    ...?usable,
    'settledMs': settled,
    'untilSettled': meter.toJson(),
  };
}

Future<void> send(
  Map<String, dynamic> account,
  String database,
  String markerFile,
) async {
  final client = await openClient('default', database);
  await client.init(waitForFirstSync: false);
  client.backgroundSync = false;
  if (!client.isLogged()) {
    await signIn(client, account['sender'], account['senderPassword']);
  }
  await client.oneShotSync();
  final marker = 'marker-${DateTime.now().millisecondsSinceEpoch}';
  final rooms = (account['senderRooms'] as List).cast<String>();
  for (final id in rooms.take(changedRooms)) {
    final room = client.getRoomById(RoomId(id))!;
    if (!room.encrypted) throw StateError('$id is not encrypted');
    await room.sendTextEvent('$marker hello');
  }
  await File(markerFile).writeAsString(marker);
}
