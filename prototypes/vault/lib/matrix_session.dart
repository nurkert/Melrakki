// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:vodozemac/vodozemac.dart' as vod;

import 'encrypted_database.dart';

/// Loads the vodozemac library from [directory], which must end with a slash.
Future<void> loadVodozemac(String directory) =>
    vod.init(libraryPath: directory);

/// A Matrix SDK client whose only storage is the database at [path].
///
/// `fileStorageLocation` stays unset on purpose: with it the SDK would write
/// attachments to disk in plain text. `secureStorage` stays unset as well, so
/// tokens exist only inside the database.
Future<Client> createClient(
  String path, {
  required Uint8List? key,
  required Uri homeserver,
  String journalMode = 'WAL',
  http.Client? httpClient,
}) async {
  final database = await MatrixSdkDatabase.init(
    'session',
    database: await openDatabaseFile(path, key: key, journalMode: journalMode),
  );
  return Client('session', database: database, httpClient: httpClient)
    ..homeserver = homeserver;
}

Future<void> signIn(Client client, String user, String password) =>
    client.login(
      LoginType.mLoginPassword,
      identifier: AuthenticationUserIdentifier(user: user),
      password: password,
    );
