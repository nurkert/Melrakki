// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'storage.dart';

/// Set by tool/with_homeserver.sh.
final homeserver = Platform.environment['HOMESERVER'];

/// For invented accounts on the throwaway server.
const testPassword = 'invented-password-of-a-test';

/// Registers an account and returns its user name.
Future<String> register(String prefix) async {
  final name = '$prefix-${DateTime.now().microsecondsSinceEpoch}';
  final response = await http.post(
    Uri.parse('$homeserver/_matrix/client/v3/register'),
    body: jsonEncode({
      'username': name,
      'password': testPassword,
      'inhibit_login': true,
      'auth': {'type': 'm.login.dummy'},
    }),
  );
  if (response.statusCode != 200) throw StateError(response.body);
  return name;
}

extension RealSession on MatrixAccount {
  Future<void> signInAs(String user, {String? server}) async => signIn(
    await findServer(server ?? homeserver!),
    user: user,
    password: testPassword,
    deviceName: 'Test',
  );

  /// Creates the identity as a user does and returns the recovery key.
  Future<String> createIdentity({bool replace = false}) async {
    if (!replace) await ownIdentity.reaches(IdentityState.missing);
    final setup = await ownIdentity.begin(replace: replace);
    final key = setup.recoveryKey;
    await setup.finish(key, approve: byPassword);
    await ownIdentity.shows((s) => s.isComplete);
    return key;
  }
}

Future<String?> byPassword(ApprovalRequest request) async => testPassword;

/// A device with the unchanged SDK: another app, or an attacker.
Future<Client> otherDevice(String user, {Database? database}) async {
  final client = Client(
    'other',
    database: await MatrixSdkDatabase.init(
      'other',
      database:
          database ??
          await databaseFactoryFfi.openDatabase(
            inMemoryDatabasePath,
            options: OpenDatabaseOptions(singleInstance: false),
          ),
    ),
  );
  client.onUiaRequest.stream
      .where((request) => request.state == UiaRequestState.waitForUser)
      .listen(
        (request) => request.completeStage(
          AuthenticationPassword(
            session: request.session,
            password: testPassword,
            identifier: AuthenticationUserIdentifier(user: user),
          ),
        ),
      );
  await client.checkHomeserver(Uri.parse(homeserver!), checkWellKnown: false);
  await client.login(
    LoginType.mLoginPassword,
    identifier: AuthenticationUserIdentifier(user: user),
    password: testPassword,
  );
  return client;
}

/// Asks until [probe] returns something.
Future<T> eventually<T extends Object>(
  String what,
  Future<T?> Function() probe,
) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(end)) {
    final result = await probe();
    if (result != null) return result;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Timed out waiting for $what');
}

/// Joins a chat and waits until a sync has brought it.
///
/// It listens before it joins: `waitForRoomInSync` waits for the next sync, so
/// asked afterwards it can miss the only one and wait for ever.
Future<void> enter(Client client, RoomId id) =>
    Future.wait([client.waitForRoomInSync(id, join: true), client.joinRoom(id)])
        .timeout(const Duration(minutes: 1));

/// Waits until [client] knows that it is in a chat, one it has made itself too.
Future<void> inside(Client client, RoomId id) => eventually(
  'the chat',
  () async =>
      client.getRoomById(id)?.membership == Membership.join ? true : null,
);

/// Somebody who talks to the server without any app, to send what no app would.
final class RawUser {
  RawUser._(this.name, this.id, this._token);

  static Future<RawUser> signUp(String prefix) async {
    final name = await register(prefix);
    final response = await http.post(
      Uri.parse('$homeserver/_matrix/client/v3/login'),
      body: jsonEncode({
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': name},
        'password': testPassword,
      }),
    );
    final json = _read(response);
    return RawUser._(
      name,
      json['user_id']! as String,
      json['access_token']! as String,
    );
  }

  final String name;
  final String id;
  final String _token;
  var _sent = 0;

  /// With the session of an app.
  static RawUser of(Client client) =>
      RawUser._('', client.userID!, client.accessToken!);

  static Map<String, Object?> _read(http.Response response) {
    if (response.statusCode != 200) throw StateError(response.body);
    return jsonDecode(response.body) as Map<String, Object?>;
  }

  Future<http.Response> request(
    String method,
    String path, [
    Object? body,
  ]) async {
    final request = http.Request(method, Uri.parse('$homeserver$path'))
      ..headers['authorization'] = 'Bearer $_token';
    if (body != null) request.body = jsonEncode(body);
    return http.Response.fromStream(await request.send());
  }

  Future<Map<String, Object?>> call(
    String method,
    String path, [
    Object? body,
  ]) async => _read(await request(method, '/_matrix/client/v3$path', body));

  Future<String> createRoom({
    List<String> invite = const [],
    String? name,
    bool isEncrypted = false,
    bool isDirect = false,
    List<Map<String, Object?>> state = const [],
  }) async {
    final room = await call('POST', '/createRoom', {
      'preset': 'private_chat',
      'name': ?name,
      'invite': invite,
      'is_direct': isDirect,
      'initial_state': [
        if (isEncrypted)
          {
            'type': 'm.room.encryption',
            'content': {'algorithm': 'm.megolm.v1.aes-sha2'},
          },
        ...state,
      ],
    });
    return room['room_id']! as String;
  }

  Future<void> join(String room) =>
      call('POST', '/join/${Uri.encodeComponent(room)}', {});

  /// Returns the ID of the event.
  Future<String> send(String room, String type, Object content) async {
    final event = await call(
      'PUT',
      '/rooms/${Uri.encodeComponent(room)}/send/$type/${_sent++}',
      content,
    );
    return event['event_id']! as String;
  }

  static var _questions = 0;

  /// How many messages of [room] the server counts as unread, for a client that
  /// asks for each thread: in the main lane, and by first message in threads.
  Future<({int main, Map<String, int> threads})> unreadIn(String room) async {
    final filter = jsonEncode({
      'room': {
        'rooms': [room],
        'timeline': {
          // It gives its old answer to the same question for minutes.
          'limit': 1 + ++_questions % 100,
          'unread_thread_notifications': true,
        },
      },
    });
    final sync = await call(
      'GET',
      '/sync?filter=${Uri.encodeQueryComponent(filter)}',
    );
    final counts = ((sync['rooms']! as Map)['join'] as Map)[room] as Map;
    int of(Object? counts) =>
        (counts as Map?)?['notification_count'] as int? ?? 0;
    final threads = counts['unread_thread_notifications'] as Map? ?? const {};
    return (
      main: of(counts['unread_notifications']),
      threads: {
        for (final MapEntry(:key, :value) in threads.entries)
          if (of(value) > 0) key as String: of(value),
      },
    );
  }

  Future<void> redact(String room, String event) => call(
    'PUT',
    '/rooms/${Uri.encodeComponent(room)}/redact/${Uri.encodeComponent(event)}/${_sent++}',
    {},
  );
}

/// Leads a comparison until both sides see pictures.
Future<(IdentityComparison, KeyVerification)> beginComparison(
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
  final (started, request) = await beginComparison(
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
