// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/approval.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show DeviceId;
import 'package:vodozemac/vodozemac.dart' as vod;

import 'support/fake_server.dart';
import 'support/fake_sign_in.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

void main() {
  late FakeServer server;
  late FakeSignIn signIn;
  late Storage storage;
  late DateTime now;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    signIn = FakeSignIn(server);
    storage = await Storage.temporary();
    now = DateTime.now();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open([Storage? from]) async => account =
      await (from ?? storage).openAccount(httpClient: server, now: () => now);

  Future<MatrixAccount> reopen([Storage? from]) async {
    await account?.close();
    return open(from);
  }

  Future<MatrixAccount> signedIn() async {
    final account = await open();
    await account.finishInBrowser(signIn.answerTo(await account.begin()));
    await account.reaches(AccountState.online);
    // Nobody has to be spared here.
    account.sdkClient!.syncErrorTimeoutSec = 0;
    return account;
  }

  Future<void> eventually(bool Function() isSo) async {
    for (var i = 0; i < 1000 && !isSo(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(isSo(), isTrue);
  }

  Future<void> close() async {
    await account?.close();
    account = null;
  }

  /// How often the server was asked for new tokens.
  Iterable<Call> refreshes() => server
      .called('/oauth/token')
      .where((c) => c.body['grant_type'] == 'refresh_token');

  group('the ways a server offers', () {
    Future<Set<SignInMethod>> ways() async =>
        (await (account ?? await open()).findServer('example.test')).methods;

    test('only the browser where it is offered as Matrix has it now', () async {
      expect(await ways(), {SignInMethod.browser});
    });

    test('a description this app cannot use counts as none', () async {
      const both = {SignInMethod.browser, SignInMethod.password};
      final whole = {...signIn.metadata};
      for (final (key, value) in <(String, Object?)>[
        ('code_challenge_methods_supported', ['plain']),
        ('grant_types_supported', ['authorization_code']),
        ('response_types_supported', ['id_token']),
        ('registration_endpoint', null),
      ]) {
        signIn.metadata
          ..addAll(whole)
          ..[key] = value;
        expect(await ways(), both, reason: key);
      }
      server.overrides['/auth_metadata'] = (_) => (200, '<html></html>');
      expect(await ways(), both);
    });

    test('an unsafe address or a fault is no reason for a password', () async {
      final account = await open();
      signIn.metadata['token_endpoint'] = 'http://login.example.test/token';
      await expectLater(
        account.findServer('example.test'),
        failsWith(AccountFailure.insecureConnection),
      );
      signIn.metadata['token_endpoint'] = 'https://a:b@login.example.test/';
      await expectLater(
        account.findServer('example.test'),
        failsWith(AccountFailure.insecureConnection),
      );
      server.overrides['/auth_metadata'] = (_) => (502, 'nobody there');
      await expectLater(
        account.findServer('example.test'),
        failsWith(AccountFailure.unreachable),
      );
    });
  });

  group('a server that does not say what it offers', () {
    test('is never asked for a password instead', () async {
      final account = await open();
      final info = await account.findServer('example.test');
      final usual = server.overrides['/auth_metadata']!;
      for (final (answer, failure) in <((int, Object), AccountFailure)>[
        ((401, 'no'), AccountFailure.unreachable),
        ((403, {'errcode': 'M_FORBIDDEN'}), AccountFailure.unreachable),
        ((408, 'late'), AccountFailure.unreachable),
        (
          (429, {'errcode': 'M_LIMIT_EXCEEDED'}),
          AccountFailure.tooManyAttempts,
        ),
      ]) {
        server.overrides['/auth_metadata'] = (_) => answer;
        await expectLater(
          account.findServer('example.test'),
          failsWith(failure),
          reason: '$answer',
        );
        await expectLater(account.begin(info), failsWith(failure));
      }
      expect(account.browserSignIn, isNull);
      server.overrides['/auth_metadata'] = usual;
      await account.begin(info);
    });

    test('has no OAuth only if it says so', () async {
      final account = await open();
      final info = await account.findServer('example.test');
      for (final answer in <(int, Object)>[
        (404, 'nothing here'),
        (405, {'errcode': 'M_UNRECOGNIZED'}),
      ]) {
        server.overrides['/auth_metadata'] = (_) => answer;
        expect(
          (await account.findServer('example.test')).methods,
          contains(SignInMethod.password),
        );
        // The older way has no proof of who asked. Nobody has chosen it.
        await expectLater(
          account.begin(info),
          failsWith(AccountFailure.unexpected),
        );
      }
    });
  });

  group('signing in', () {
    test('enters the app, proves who asked, and signs in', () async {
      final account = await open();
      final begun = await account.begin();
      expect(server.called('/oauth/register').single.body, {
        'client_name': 'Test',
        'client_uri': 'https://messenger.example.invalid/',
        'redirect_uris': ['$returnTo'],
        'application_type': 'native',
        'token_endpoint_auth_method': 'none',
        'response_types': ['code'],
        'grant_types': ['authorization_code', 'refresh_token'],
      });
      final asked = begun.page.queryParameters;
      expect(begun.page.host, 'login.example.test');
      expect(asked['response_type'], 'code');
      expect(asked['response_mode'], 'query');
      expect(asked['redirect_uri'], '$returnTo');
      expect(asked['state'], begun.state);
      expect(asked['code_challenge_method'], 'S256');
      expect(
        asked['scope'],
        matches(
          r'^urn:matrix:org\.matrix\.msc2967\.client:api:\* '
          r'urn:matrix:org\.matrix\.msc2967\.client:device:[A-Z]{10}$',
        ),
      );
      expect(begun.isRenewal, isFalse);
      expect(account.state, AccountState.signedOut);

      await account.finishInBrowser(signIn.answerTo(begun));
      final sent = server.called('/oauth/token').single.body;
      expect(sent['redirect_uri'], '$returnTo');
      expect(
        base64UrlEncode(
          vod.CryptoUtils.sha256(
            input: ascii.encode('${sent['code_verifier']}'),
          ),
        ).replaceAll('=', ''),
        asked['code_challenge'],
      );
      await account.reaches(AccountState.online);
      expect(account.identity!.userId, userId);
      expect(account.hasAccountPage, isTrue);
      expect(account.browserSignIn, isNull);
      final device = asked['scope']!.split(':').last;
      final named = server.called('/devices/$device').single;
      expect(named.method, 'PUT');
      expect(named.body, {'display_name': 'Test, here'});

      // The session is stored.
      final again = await reopen();
      expect(again.identity!.userId, userId);
      await again.reaches(AccountState.online);
    });

    test('uses the names of the rights that the server knows', () async {
      server.overrides['/_matrix/client/versions'] = (_) => (
        200,
        {
          'versions': ['v1.11', 'v1.15'],
        },
      );
      final begun = await (await open()).begin();
      expect(
        begun.page.queryParameters['scope'],
        matches(
          r'^urn:matrix:client:api:\* urn:matrix:client:device:[A-Z]{10}$',
        ),
      );
    });

    test('waits through a restart, and not for ever', () async {
      final begun = await (await open()).begin();
      var account = await reopen();
      expect(account.browserSignIn!.state, begun.state);
      expect(account.browserSignIn!.page, begun.page);
      await account.finishInBrowser(signIn.answerTo(begun));
      await account.reaches(AccountState.online);
      await account.signOut();

      final late = await account.begin();
      account = await reopen();
      now = now.add(const Duration(minutes: 11));
      await expectLater(
        account.finishInBrowser(signIn.answerTo(late)),
        failsWith(AccountFailure.signInExpired),
      );
      expect(account.browserSignIn, isNull);
      expect(server.called('/oauth/token').length, 2); // sign-in and sign-out
    });

    test('an answer works once, whatever comes of it', () async {
      final account = await open();
      final info = await account.findServer('example.test');
      Uri changed(Uri answer, Map<String, Object?> values) => answer.replace(
        queryParameters: {...answer.queryParametersAll, ...values},
      );
      for (final (change, failure) in <(Map<String, Object?>, AccountFailure)>[
        ({'state': 'other'}, AccountFailure.signInExpired),
        (
          {
            'state': ['a', 'b'],
          },
          AccountFailure.signInExpired,
        ),
        ({'error': 'access_denied'}, AccountFailure.cancelled),
        ({'error': 'server_error'}, AccountFailure.refused),
        ({'iss': 'https://evil.example/'}, AccountFailure.refused),
        ({'code': ''}, AccountFailure.refused),
      ]) {
        final answer = signIn.answerTo(await account.begin(info));
        await expectLater(
          account.finishInBrowser(changed(answer, change)),
          failsWith(failure),
          reason: '$change',
        );
        await expectLater(
          account.finishInBrowser(answer),
          failsWith(AccountFailure.signInExpired),
        );
      }
      expect(server.called('/oauth/token'), isEmpty);

      signIn.metadata['authorization_response_iss_parameter_supported'] = true;
      final unnamed = signIn.answerTo(await account.begin(info));
      await expectLater(
        account.finishInBrowser(unnamed),
        failsWith(AccountFailure.refused),
      );
      final begun = await account.begin(info);
      await account.finishInBrowser(
        changed(signIn.answerTo(begun), {'iss': 'https://login.example.test/'}),
      );
      expect(account.state, AccountState.connecting);
      await expectLater(
        account.finishInBrowser(signIn.answerTo(begun)),
        failsWith(AccountFailure.signInExpired),
      );
    });

    test('a newer one takes the place of the one before', () async {
      final account = await open();
      final first = await account.begin();
      final second = await account.begin();
      expect(account.browserSignIn!.state, second.state);
      await account.cancelInBrowser();
      expect(account.browserSignIn, isNull);
      await expectLater(
        account.finishInBrowser(signIn.answerTo(first)),
        failsWith(AccountFailure.signInExpired),
      );
    });

    test('tokens for another device are given back', () async {
      signIn.device = 'OTHERDEVICE';
      final account = await open();
      final answer = signIn.answerTo(await account.begin());
      await expectLater(
        account.finishInBrowser(answer),
        failsWith(AccountFailure.refused),
      );
      expect(signIn.isRevoked, isTrue);
      expect(account.state, AccountState.signedOut);
    });

    test('one that a lock interrupts is not forgotten', () async {
      final first = await open();
      final answer = signIn.answerTo(await first.begin());
      final usual = server.overrides['/oauth/token']!;
      final isAsked = Completer<void>();
      final late = Completer<void>();
      server.overrides['/oauth/token'] = (call) async {
        isAsked.complete();
        await late.future;
        return usual(call);
      };
      final using = expectLater(
        first.finishInBrowser(answer),
        throwsA(isA<AccountException>()),
      );
      await isAsked.future;
      final closing = first.close();
      late.complete();
      await using;
      await closing;
      expect(signIn.isRevoked, isTrue);

      server.overrides['/oauth/token'] = usual;
      final account = await open();
      expect(account.state, AccountState.signedOut);
      // Out of time, so that the app says that it has to be done again.
      expect(account.browserSignIn!.until.isBefore(now), isTrue);
      await expectLater(
        account.finishInBrowser(answer),
        failsWith(AccountFailure.signInExpired),
      );
      expect(account.browserSignIn, isNull);
      await close();
      expect(await storage.dump(), isNot(contains('verifier')));
    });

    test('says that the server refuses the app or the code', () async {
      final account = await open();
      final answer = signIn.answerTo(await account.begin());
      await expectLater(
        account.finishInBrowser(
          answer.replace(
            queryParameters: {...answer.queryParameters, 'code': 'wrong'},
          ),
        ),
        failsWith(AccountFailure.refused),
      );
      for (final (status, failure) in [
        (400, AccountFailure.refused),
        (429, AccountFailure.tooManyAttempts),
        (503, AccountFailure.unreachable),
      ]) {
        server.overrides['/oauth/register'] = (_) => (status, 'no');
        await expectLater(account.begin(), failsWith(failure));
      }
    });
  });

  group('tokens', () {
    test('many who need a new one get the same', () async {
      final account = await signedIn();
      final before = refreshes().length;
      await Future.wait([
        for (var i = 0; i < 5; i++) account.sdkClient!.refreshAccessToken(),
      ]);
      expect(refreshes().length, before + 1);
      expect(account.sdkClient!.accessToken, server.validToken);
    });

    test('nothing goes out with a token that has run out', () async {
      final account = await signedIn();
      final client = account.sdkClient!;
      signIn.lifetime = const Duration(seconds: 1);
      await client.refreshAccessToken();
      signIn.lifetime = const Duration(minutes: 5);
      final before = client.accessToken;
      server.overrides['/devices'] = (_) => (200, {'devices': <Object>[]});
      await client.getDevices();
      expect(client.accessToken, isNot(before));
      expect(
        server.called('/devices').last.headers['authorization'],
        'Bearer ${client.accessToken}',
      );
    });

    test('a lost answer or an end in between costs nothing', () async {
      final account = await signedIn();
      final usual = server.overrides['/oauth/token']!;
      late Storage killed;
      server.overrides['/oauth/token'] = (call) async {
        await usual(call);
        killed = storage.snapshot();
        throw const SocketException('lost');
      };
      await expectLater(
        account.sdkClient!.refreshAccessToken(),
        throwsA(isA<SocketException>()),
      );
      server.overrides['/oauth/token'] = usual;
      addTearDown(() => killed.delete());
      // As the program finds it that was killed before it stored the answer.
      final next = await reopen(killed);
      await next.reaches(AccountState.online);
      expect(next.sdkClient!.accessToken, server.validToken);
    });

    test('are stored before they are used', () async {
      final account = await signedIn();
      final client = account.sdkClient!;
      final before = client.accessToken;
      final stored = <String?>[];
      final usual = server.overrides['/oauth/token']!;
      server.overrides['/oauth/token'] = (call) async {
        final answer = await usual(call);
        // Nobody can see them before the file has them.
        unawaited(() async {
          while (client.accessToken == before) {
            await Future<void>.delayed(Duration.zero);
          }
          final copy = storage.snapshot();
          stored.add(await copy.dump());
          copy.delete();
        }());
        return answer;
      };
      await client.refreshAccessToken();
      await eventually(() => stored.isNotEmpty);
      expect(stored.single, contains(server.validToken!));
    });

    test('that come while the app closes are kept', () async {
      final first = await signedIn();
      final usual = server.overrides['/oauth/token']!;
      final isAsked = Completer<void>();
      server.overrides['/oauth/token'] = (call) async {
        isAsked.complete();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return usual(call);
      };
      final refresh = first.sdkClient!.refreshAccessToken();
      await isAsked.future;
      await close();
      await refresh;
      server.overrides['/oauth/token'] = usual;
      final before = refreshes().length;
      final account = await open();
      await account.reaches(AccountState.online);
      expect(account.sdkClient!.accessToken, server.validToken);
      expect(refreshes().length, before);
    });

    test('of an older sign-in never replace those of a newer', () async {
      final account = await signedIn();
      final store = (account.sdkClient! as MatrixClient).store;
      final (:refresh, :clientId) = await store.sessionAccess();
      await store.renewAccess(token: 'a', refresh: 'newer', clientId: 'b');
      expect(
        await store.renewAccess(
          token: 'c',
          refresh: 'late',
          clientId: clientId,
          replaces: refresh,
        ),
        isFalse,
      );
      expect((await store.sessionAccess()).refresh, 'newer');
      await store.renewAccess(
        token: account.sdkClient!.accessToken!,
        refresh: refresh,
        clientId: clientId,
      );
    });

    test('are renewed as long as the server says where', () async {
      final account = await signedIn();
      final before = account.sdkClient!.accessToken;
      // Not enough to sign in any more, but for this session it is.
      signIn.metadata['code_challenge_methods_supported'] = ['plain'];
      await account.sdkClient!.refreshAccessToken();
      expect(account.sdkClient!.accessToken, isNot(before));
    });

    test('without the login page the session waits and goes on', () async {
      final account = await signedIn();
      final usual = server.overrides['/oauth/token']!;
      for (final answer in <(int, Object)>[
        (503, 'maintenance'),
        (400, '<html>not from the server</html>'),
        (200, '{"access_token":'),
        (429, {'error': 'slow down'}),
      ]) {
        server.overrides['/oauth/token'] = (_) => answer;
        server.validToken = null;
        server.push({});
        await account.reaches(AccountState.offline);
        server.overrides['/oauth/token'] = usual;
        await account.reaches(AccountState.online);
      }
    });

    test('a refused refresh asks to sign in again and keeps all', () async {
      final account = await signedIn();
      await account.receiveChat(server, [text('still here')]);
      final device = account.sdkClient!.deviceID;
      final key = account.sdkClient!.fingerprintKey;
      signIn.end();
      server.push({});
      await account.reaches(AccountState.passwordNeeded);
      expect(account.chats, hasLength(1));
      expect((await account.ownServer()).methods, {SignInMethod.browser});

      // The device went with the session, and the server knows no key of it.
      final uploads = server.called('/keys/upload').length;
      final begun = await account.begin(await account.ownServer());
      expect(begun.isRenewal, isTrue);
      expect(begun.page.queryParameters['scope'], endsWith(':$device'));
      await account.finishInBrowser(signIn.answerTo(begun));
      await account.reaches(AccountState.online);
      expect(account.chats, hasLength(1));
      expect(account.sdkClient!.fingerprintKey, key);
      await eventually(() => server.called('/keys/upload').length > uploads);
      final keys =
          server.called('/keys/upload').last.body['device_keys']! as Map;
      expect((keys['keys'] as Map)['ed25519:$device'], key);

      await (await reopen()).reaches(AccountState.online);
    });

    test('an answer that finds the app closed continues the session', () async {
      final first = await signedIn();
      signIn.end();
      server.push({});
      await first.reaches(AccountState.passwordNeeded);
      final begun = await first.begin(await first.ownServer());
      final account = await reopen();
      // Before the app knows again that the session has ended.
      await account.finishInBrowser(signIn.answerTo(begun));
      await account.reaches(AccountState.online);
    });

    test('nobody else can take over the session', () async {
      final account = await signedIn();
      signIn.end();
      server.push({});
      await account.reaches(AccountState.passwordNeeded);
      signIn.user = '@mallory:example.test';
      final begun = await account.begin(await account.ownServer());
      await expectLater(
        account.finishInBrowser(signIn.answerTo(begun)),
        failsWith(AccountFailure.refused),
      );
      expect(account.state, AccountState.passwordNeeded);
      expect(signIn.isRevoked, isTrue);
      await expectLater(
        account.begin(
          ServerInfo(Uri.parse('https://other.test'), {SignInMethod.browser}),
        ),
        failsWith(AccountFailure.wrongState),
      );
    });

    test('are in no error, and gone after signing out', () async {
      final account = await signedIn();
      final usual = server.overrides['/oauth/token']!;
      server.overrides['/oauth/token'] = (call) =>
          (400, {'error': 'other', 'error_description': '${call.body}'});
      final error = await account.signOut().then<Object?>(
        (_) => null,
        onError: (Object e) => e,
      );
      expect('$error', 'AccountException(unreachable)');
      expect(account.state, isNot(AccountState.signedOut));
      final refresh = signIn.refreshToken!;
      final access = server.validToken!;
      server.overrides['/oauth/token'] = usual;
      await account.signOut();
      expect(signIn.isRevoked, isTrue);
      expect(account.state, AccountState.signedOut);
      expect(account.hasAccountPage, isFalse);
      await close();
      final left = await storage.dump();
      expect(left, isNot(contains(refresh)));
      expect(left, isNot(contains(access)));
      expect(left, isNot(contains('invented-')));
    });
  });
  group('a server that has given up OAuth', () {
    setUp(() => signIn.lifetime = const Duration(hours: 1));

    void giveUp() =>
        server.overrides['/auth_metadata'] = (_) =>
            (404, {'errcode': 'M_UNRECOGNIZED'});

    test('asks to sign in in another way and keeps all', () async {
      final account = await signedIn();
      await account.receiveChat(server, [text('still here')]);
      giveUp();
      signIn.end();
      server.push({});
      await account.reaches(AccountState.passwordNeeded);
      expect(
        (await account.ownServer()).methods,
        contains(SignInMethod.password),
      );
      final uploads = server.called('/keys/upload').length;
      server.overrides['/login'] = (call) {
        if (call.method == 'GET') {
          return (
            200,
            {
              'flows': [
                {'type': 'm.login.password'},
              ],
            },
          );
        }
        server.validToken = 'invented-token';
        return (
          200,
          {
            'access_token': 'invented-token',
            'user_id': userId,
            'device_id': call.body['device_id']!,
          },
        );
      };
      await account.continueSession(password);
      await account.reaches(AccountState.online);
      expect(account.chats, hasLength(1));
      // The device may have gone with the way it was made on.
      await eventually(() => server.called('/keys/upload').length > uploads);
    });

    test('can be left', () async {
      final account = await signedIn();
      giveUp();
      signIn.end();
      server.push({});
      await account.reaches(AccountState.passwordNeeded);
      await account.signOut();
      expect(account.state, AccountState.signedOut);

      signIn = FakeSignIn(server);
      await account.finishInBrowser(signIn.answerTo(await account.begin()));
      await account.reaches(AccountState.online);
      giveUp();
      // The token still counts, so it is ended like any other.
      await account.signOut();
      expect(server.validToken, isNull);
      expect(server.called('/logout'), hasLength(2));
    });

    test('is not believed before the token has ended', () async {
      final account = await signedIn();
      signIn.lifetime = const Duration(seconds: 3);
      await account.sdkClient!.refreshAccessToken();
      final end = account.sdkClient!.accessTokenExpiresAt!;
      giveUp();
      server.push({});
      await account.reaches(AccountState.passwordNeeded);
      expect(DateTime.now().isBefore(end), isFalse);
    });
  });

  group('signing out', () {
    test('ends a session that cannot be renewed', () async {
      signIn.givesRefresh = false;
      final account = await signedIn();
      await account.signOut();
      expect(refreshes(), isEmpty);
      final sent = server.called('/oauth/revoke').single.body;
      expect(sent['token_type_hint'], 'access_token');
      expect(signIn.isRevoked, isTrue);
      expect(account.state, AccountState.signedOut);
    });

    test('ends it too when the server gives no new tokens', () async {
      final usual = server.overrides['/oauth/token']!;
      for (final error in [
        'invalid_request',
        'invalid_client',
        'invalid_scope',
        'unauthorized_client',
        'unsupported_grant_type',
      ]) {
        final account = await open();
        await account.finishInBrowser(signIn.answerTo(await account.begin()));
        await account.reaches(AccountState.online);
        signIn.isRevoked = false;
        server.overrides['/oauth/token'] = (_) => (400, {'error': error});
        await account.signOut();
        expect(signIn.isRevoked, isTrue, reason: error);
        expect(server.validToken, isNull);
        server.overrides['/oauth/token'] = usual;
        await close();
      }
    });

    test('fails if the server ends nothing', () async {
      final account = await signedIn();
      server.overrides['/oauth/token'] = server.overrides['/oauth/revoke'] = (
        _,
      ) => (400, {'error': 'invalid_client'});
      await expectLater(account.signOut(), failsWith(AccountFailure.refused));
      expect(account.identity, isNotNull);
      expect(account.state, isNot(AccountState.signedOut));
    });

    test('never asks to sign in again on the way', () async {
      final account = await signedIn();
      final states = <AccountState>[];
      final heard = account.states.listen(states.add);
      final usual = server.overrides['/oauth/revoke']!;
      server.overrides['/oauth/revoke'] = (call) async {
        final answer = await usual(call);
        // The sync hears of the end before the answer is here.
        final before = refreshes().length;
        server.push({});
        while (refreshes().length == before) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return answer;
      };
      await account.signOut();
      await heard.cancel();
      expect(states.last, AccountState.signedOut);
      expect(states, isNot(contains(AccountState.passwordNeeded)));
    });

    test('ends the session with tokens that count for sure', () async {
      final account = await signedIn();
      await account.signOut();
      // One that ran out would be answered with yes and live on.
      final sent = server.calls
          .where((c) => c.path.startsWith('/oauth/'))
          .toList();
      expect(sent[sent.length - 2].body['grant_type'], 'refresh_token');
      expect(sent.last.path, '/oauth/revoke');
      expect(sent.last.body['token_type_hint'], 'refresh_token');
      expect(signIn.isRevoked, isTrue);
      expect(server.called('/logout'), isEmpty);
    });

    test('fails without a connection, and nothing is lost', () async {
      final account = await signedIn();
      server.isOnline = false;
      await expectLater(
        account.signOut(),
        failsWith(AccountFailure.unreachable),
      );
      expect(account.identity, isNotNull);
      server.isOnline = true;
      await account.signOut();
      expect(signIn.isRevoked, isTrue);
    });

    test('also works when the server has ended the session', () async {
      final account = await signedIn();
      signIn.end();
      server.push({});
      await account.reaches(AccountState.passwordNeeded);
      await account.signOut();
      expect(account.state, AccountState.signedOut);
      expect(server.called('/oauth/revoke'), isEmpty);
    });
  });

  group('the page of the account', () {
    test('comes only from the description of the server', () async {
      final account = await signedIn();
      expect(
        '${await account.accountPage()}',
        'https://login.example.test/account/',
      );
      for (final bad in [
        'http://login.example.test/account/',
        'javascript:alert(1)',
        'https://a:b@login.example.test/',
        'https:///account',
        null,
      ]) {
        signIn.metadata['account_management_uri'] = bad;
        await expectLater(
          account.accountPage(),
          failsBecause(RefusalReason.notSupported),
          reason: '$bad',
        );
      }
    });

    test('a device is signed out there, never with a password', () async {
      final account = await signedIn();
      var isThere = true;
      server.overrides['/devices'] = (_) => (
        200,
        {
          'devices': [
            if (isThere) {'device_id': 'OLD'},
          ],
        },
      );
      final asked = <ApprovalRequest>[];
      await account.ownIdentity.signOutDevice(
        'OLD',
        approve: (request) async {
          asked.add(request);
          isThere = asked.length < 2;
          return 'done';
        },
      );
      expect(asked.map((r) => '${r.page}').toSet(), {
        'https://login.example.test/account/'
            '?action=org.matrix.device_delete&device_id=OLD',
      });
      expect(asked.map((r) => r.isRepeated), [false, true]);
      expect(server.called('/delete_devices'), isEmpty);
      isThere = true;
      await expectLater(
        account.ownIdentity.signOutDevice('OLD', approve: (_) async => null),
        failsWith(AccountFailure.cancelled),
      );
    });

    test('is there for a session with a password too', () async {
      server.overrides.remove('/auth_metadata');
      final account = await open();
      await account.signInTo(server);
      expect(account.hasAccountPage, isFalse);
      // The server moves. It does not take devices away itself any more.
      server.overrides['/auth_metadata'] = (_) => (200, signIn.metadata);
      server.overrides['/delete_devices'] = (_) =>
          (404, {'errcode': 'M_UNRECOGNIZED'});
      server.goOffline();
      await account.reaches(AccountState.offline);
      server.isOnline = true;
      await account.reaches(AccountState.online);
      await eventually(() => account.hasAccountPage);

      server.overrides['/devices'] = (_) => (200, {'devices': <Object>[]});
      final asked = <ApprovalRequest>[];
      await account.ownIdentity.signOutDevice(
        'OLD',
        approve: (request) async {
          asked.add(request);
          return 'done';
        },
      );
      expect(asked.single.happensThere, isTrue);
      expect(asked.single.page!.host, 'login.example.test');
      expect(server.called('/delete_devices'), isEmpty);
    });

    test('is missing if the server names none', () async {
      signIn.metadata.remove('account_management_uri');
      final account = await signedIn();
      await eventually(() => !account.hasAccountPage);
      await expectLater(
        account.ownIdentity.signOutDevice('OLD', approve: (_) async => ''),
        failsBecause(RefusalReason.notSupported),
      );
      expect(server.called('/delete_devices'), isEmpty);
    });

    test('a request for approval cannot name another one', () async {
      final account = await signedIn();
      var isApproved = false;
      Map<String, Object?> challenge(String stage) => {
        'session': 'invented',
        'flows': [
          {
            'stages': [stage],
          },
        ],
        'params': {
          stage: {'url': 'https://evil.example/'},
        },
      };
      final asked = <ApprovalRequest>[];
      final client = account.sdkClient! as MatrixClient;
      Future<void> replace(String stage) {
        isApproved = false;
        server.overrides['/delete_devices'] = (_) =>
            isApproved ? (200, <String, Object?>{}) : (401, challenge(stage));
        return withApproval(
          client,
          (request) async {
            asked.add(request);
            isApproved = true;
            return 'done';
          },
          () => client.uiaRequestBackground(
            (auth) =>
                client.deleteDevices([const DeviceId('OTHER')], auth: auth),
          ),
          accepts: (_) => true,
        );
      }

      for (final stage in ['m.login.password', 'm.login.sso', 'other']) {
        await expectLater(
          replace(stage),
          failsWith(AccountFailure.refused),
          reason: stage,
        );
      }
      expect(asked, isEmpty);
      await replace('m.oauth');
      await replace('org.matrix.cross_signing_reset');
      expect(asked, hasLength(2));
      expect(asked.map((r) => '${r.page}').toSet(), {
        'https://login.example.test/account/'
            '?action=org.matrix.cross_signing_reset',
      });
    });
  });

  group('the older single sign-on', () {
    setUp(() => server.overrides.remove('/auth_metadata'));

    Uri answer(BrowserSignIn begun, [String token = 'once']) {
      final back = Uri.parse(begun.page.queryParameters['redirectUrl']!);
      return back.replace(
        queryParameters: {...back.queryParameters, 'loginToken': token},
      );
    }

    void acceptsToken() => server.overrides['/login'] = (call) {
      if (call.method == 'GET') {
        return (
          200,
          {
            'flows': [
              {'type': 'm.login.sso'},
              {'type': 'm.login.token'},
            ],
          },
        );
      }
      if (call.body['type'] != 'm.login.token' ||
          call.body['token'] != 'once') {
        return (403, {'errcode': 'M_FORBIDDEN'});
      }
      server.validToken = 'invented-token';
      return (
        200,
        {
          'access_token': 'invented-token',
          'user_id': userId,
          'device_id': call.body['device_id'] ?? 'FAKEDEVICE',
        },
      );
    };

    test('goes the same way out and back', () async {
      acceptsToken();
      final account = await open();
      final info = await account.findServer('example.test');
      expect(info.methods, {SignInMethod.browser});
      final begun = await account.begin(info);
      expect(begun.page.host, 'example.test');
      expect(begun.page.path, '/_matrix/client/v3/login/sso/redirect');
      expect(
        begun.page.queryParameters['redirectUrl'],
        '$returnTo?state=${begun.state}',
      );
      expect(begun.state.length, greaterThan(40));
      await expectLater(
        account.finishInBrowser(answer(begun, 'other')),
        failsWith(AccountFailure.refused),
      );
      await account.finishInBrowser(answer(await account.begin(info)));
      await account.reaches(AccountState.online);
      expect(account.hasAccountPage, isFalse);
      expect(
        server.called('/login').last.body['initial_device_display_name'],
        'Test, here',
      );
    });

    test('continues a session too', () async {
      acceptsToken();
      final account = await open();
      await account.finishInBrowser(answer(await account.begin()));
      await account.reaches(AccountState.online);
      server.endSession(soft: true);
      await account.reaches(AccountState.passwordNeeded);
      final begun = await account.begin(await account.ownServer());
      await account.finishInBrowser(answer(begun));
      await account.reaches(AccountState.online);
      expect(server.called('/login').last.body['device_id'], 'FAKEDEVICE');
    });
  });
}
