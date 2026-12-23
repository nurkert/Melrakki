// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:http/http.dart' as http;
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
Future<Client> otherDevice(String user) async {
  final client = Client(
    'other',
    database: await MatrixSdkDatabase.init(
      'other',
      database: await databaseFactoryFfi.openDatabase(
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
