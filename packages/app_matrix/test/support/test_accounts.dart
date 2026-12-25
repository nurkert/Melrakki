// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'homeserver.dart';
import 'meddler.dart';
import 'storage.dart';

/// The accounts of one test file, closed and deleted after each test.
class TestAccounts {
  TestAccounts() {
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
  }

  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];
  final others = <Client>[];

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
}
