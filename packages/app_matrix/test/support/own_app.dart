// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'homeserver.dart';
import 'storage.dart';

/// Our own app with a new device of [user]. It ends with the test.
Future<MatrixAccount> signedIn(String user, {String? server}) async {
  final storage = await Storage.temporary();
  addTearDown(storage.delete);
  final account = await storage.openAccount();
  addTearDown(account.close);
  await account.signInAs(user, server: server);
  await account.reaches(AccountState.online);
  return account;
}
