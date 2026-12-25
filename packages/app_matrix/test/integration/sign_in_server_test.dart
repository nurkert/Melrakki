// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/testing_browser.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/homeserver.dart' show eventually;
import '../support/matchers.dart';
import '../support/storage.dart';

/// Against a server on which people sign in in the browser:
/// sh tool/with_sign_in_server.sh sh tool/check_app.sh
void main() {
  final address = Platform.environment['SIGN_IN_SERVER'];
  if (address == null) {
    test('Sign-in service', () {}, skip: 'SIGN_IN_SERVER is not set');
    return;
  }

  final returnTo = Uri.parse('http://127.0.0.1:9/signed-in');
  final introduction = AppIntroduction(
    name: 'Test',
    website: Uri.parse('https://messenger.example.invalid/'),
    deviceName: 'Test on nothing',
  );
  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];
  final browsers = <ScriptedBrowser>[];

  setUpAll(loadLibrary);
  tearDown(() async {
    for (final account in accounts) {
      await account.close();
    }
    for (final storage in storages) {
      storage.delete();
    }
    for (final browser in browsers) {
      browser.close();
    }
    accounts.clear();
    storages.clear();
    browsers.clear();
  });

  ScriptedBrowser browserOf(String user) {
    final browser = ScriptedBrowser(user, 'invented-password-of-a-test');
    browsers.add(browser);
    return browser;
  }

  Future<MatrixAccount> open([Storage? from]) async {
    final storage = from ?? await Storage.temporary();
    if (!storages.contains(storage)) storages.add(storage);
    final account = await storage.openAccount();
    accounts.add(account);
    return account;
  }

  Future<void> goThrough(MatrixAccount account, ScriptedBrowser browser) async {
    final begun = await account.beginInBrowser(
      account.state == AccountState.signedOut
          ? await account.findServer(address)
          : await account.ownServer(),
      returnTo: returnTo,
      app: introduction,
    );
    await account.finishInBrowser(await browser.visit(begun.page));
    await account.reaches(AccountState.online);
  }

  Future<String> createIdentity(MatrixAccount account) async {
    await account.ownIdentity.reaches(IdentityState.missing);
    final setup = await account.ownIdentity.begin();
    final key = setup.recoveryKey;
    // The first one needs no approval.
    await setup.finish(key, approve: (_) async => null);
    await account.ownIdentity.shows((s) => s.isComplete);
    return key;
  }

  test('signs in, renews its tokens and goes on after a restart', () async {
    final account = await open();
    final server = await account.findServer(address);
    expect(server.methods, {SignInMethod.browser});
    await goThrough(account, browserOf('anna'));
    expect(account.hasAccountPage, isTrue);
    final page = await account.accountPage();
    expect(page.origin, Platform.environment['SIGN_IN_SERVICE']);

    // They live for a minute, which the SDK takes for almost over.
    final client = account.sdkClient!;
    final first = client.accessToken;
    await eventually(
      'new tokens',
      () async => client.accessToken == first ? null : true,
    );
    await client.getTokenOwner();
    expect(account.state, AccountState.online);

    final device = client.deviceID;
    await account.close();
    final again = await open(storages.single);
    await again.reaches(AccountState.online);
    expect(again.sdkClient!.deviceID, device);
    expect((await again.ownIdentity.devices()).single.id, device);
  });

  test('a new pair that was never stored does no harm', () async {
    final account = await open();
    await goThrough(account, browserOf('berta'));
    final client = account.sdkClient!..backgroundSync = false;
    await client.abortSync();
    await client.refreshAccessToken();
    final before = storages.single.snapshot();
    // The answer arrives, and the program is killed before it is stored.
    await client.refreshAccessToken();
    await account.close();
    final again = await open(before);
    await again.reaches(AccountState.online);
    await again.sdkClient!.refreshAccessToken();
    await again.sdkClient!.getTokenOwner();
  });

  test('signing out ends the session at the server', () async {
    final browser = browserOf('carla');
    final account = await open();
    await goThrough(account, browser);
    final device = account.sdkClient!.deviceID!;
    expect(await browser.sessions(), contains(device));
    await account.signOut();
    expect(account.state, AccountState.signedOut);
    expect(await browser.sessions(), isNot(contains(device)));
  });

  test('after a session ended there, a new sign-in keeps all', () async {
    final browser = browserOf('dora');
    final account = await open();
    await goThrough(account, browser);
    final recoveryKey = await createIdentity(account);
    final device = account.sdkClient!.deviceID!;
    final key = account.sdkClient!.identityKey;

    await browser.endSession(device);
    await account.reaches(AccountState.passwordNeeded);
    await goThrough(account, browser);
    expect(account.sdkClient!.deviceID, device);
    expect(account.sdkClient!.identityKey, key);

    // Somebody else sees the same device again, still confirmed.
    final other = await open();
    await goThrough(other, browser);
    await other.ownIdentity.reaches(IdentityState.unconfirmed);
    await other.ownIdentity.confirmWithKey(recoveryKey);
    await eventually('the device in the list', () async {
      final devices = await other.ownIdentity.devices();
      return devices.any((d) => d.id == device && d.isConfirmed) ? true : null;
    });
  });

  test('another device is signed out on the page of the account', () async {
    final browser = browserOf('emma');
    final account = await open();
    await goThrough(account, browser);
    final other = await open();
    await goThrough(other, browser);
    final device = other.sdkClient!.deviceID!;

    final asked = <ApprovalRequest>[];
    await account.ownIdentity.signOutDevice(
      device,
      approve: (request) async {
        asked.add(request);
        // Coming back without having done it is noticed.
        if (asked.length > 1) await browser.endSession(device);
        return '';
      },
    );
    expect(asked.map((a) => a.isRepeated), [false, true]);
    expect(asked.every((a) => a.happensThere), isTrue);
    expect(asked.first.page!.queryParameters['device_id'], device);
    await other.reaches(AccountState.passwordNeeded);
    expect((await account.ownIdentity.devices()).single.isThis, isTrue);
  });

  test('a new identity is allowed on the page of the account', () async {
    final browser = browserOf('frida');
    final account = await open();
    await goThrough(account, browser);
    final old = await createIdentity(account);

    final setup = await account.ownIdentity.begin(replace: true);
    final key = setup.recoveryKey;
    final asked = <ApprovalRequest>[];
    await setup.finish(
      key,
      approve: (request) async {
        asked.add(request);
        await browser.allowReset();
        return '';
      },
    );
    expect(asked.single.page, isNotNull);
    expect(asked.single.happensThere, isFalse);
    await account.ownIdentity.shows((s) => s.isComplete);
    expect(key, isNot(old));
  });

  test('a refusal on the page signs nobody in', () async {
    final browser = browserOf('greta')..consents = false;
    final account = await open();
    final begun = await account.beginInBrowser(
      await account.findServer(address),
      returnTo: returnTo,
      app: introduction,
    );
    await expectLater(
      account.finishInBrowser(await browser.visit(begun.page)),
      failsWith(AccountFailure.cancelled),
    );
    expect(account.state, AccountState.signedOut);
    expect(account.browserSignIn, isNull);
    browser.consents = true;
    await goThrough(account, browser);
  });
}
