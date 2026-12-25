// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app/src/browser/browser_trips.dart';
import 'package:app/src/browser/loopback_gate.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/testing_browser.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing.dart' show testKey;
import 'package:flutter_test/flutter_test.dart';

/// The way over a port of this computer with everything real but the browser:
/// sh tool/with_sign_in_server.sh sh tool/check_app.sh
void main() {
  final address = Platform.environment['SIGN_IN_SERVER'];
  test(
    'signs in with an answer to a port of this computer',
    skip: address == null ? 'SIGN_IN_SERVER is not set' : false,
    () async {
      await loadEncryptionLibraryFrom('../packages/app_matrix/build/native/');
      final folder = Directory.systemTemp.createTempSync('sign-in-');
      final key = await testKey();
      final account = await MatrixAccount.open(
        profile: const PersonalProfile(),
        openDatabase: (name) =>
            EncryptedDatabase.open('${folder.path}/$name.db', key),
        loadLibrary: () async {},
        allowLoopbackHttp: true,
      );
      final browser = ScriptedBrowser('hanna', 'invented-password-of-a-test');
      late Future<String> lastPage;
      final trips = BrowserTrips(
        LoopbackGate((page) async {
          lastPage = browser.visitAndReturn(page);
          return true;
        }),
      );
      try {
        final returnTo = await trips.prepare(
          const ReturnPage(title: 'Test', done: 'Go back', wrong: 'Nobody'),
        );
        final begun = await account.beginInBrowser(
          await account.findServer(address!),
          returnTo: returnTo,
          app: AppIntroduction(
            name: 'Test',
            website: Uri.parse('https://messenger.example.invalid/'),
            deviceName: 'Test',
          ),
        );
        await trips.open(begun.page, state: begun.state);
        expect(await lastPage, contains('Go back'));
        await account.finishInBrowser(trips.take(begun.state)!);
        if (account.state != AccountState.online) {
          await account.states
              .firstWhere((s) => s == AccountState.online)
              .timeout(const Duration(seconds: 30));
        }
        expect(account.identity!.userId, startsWith('@hanna:'));
        await account.signOut();
        expect(await browser.sessions(), isEmpty);
      } finally {
        await trips.cancel();
        await account.close();
        browser.close();
        folder.deleteSync(recursive: true);
      }
    },
  );
}
