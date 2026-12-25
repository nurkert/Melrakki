// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vodozemac/vodozemac.dart' show PkSigning;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open({DateTime Function() now = DateTime.now}) async =>
      account = await storage.openAccount(httpClient: server, now: now);

  Future<void> close() async {
    await account!.close();
    account = null;
  }

  Future<MatrixAccount> signedIn() async {
    final account = await open();
    await account.signInTo(server);
    return account;
  }

  Future<MatrixAccount> withChat(String message) async {
    final account = await signedIn();
    await account.receiveChat(server, [text(message)]);
    return account;
  }

  group('finding a server', () {
    test('lists the ways to sign in', () async {
      final found = await (await open()).findServer('example.test');
      expect(found.address, Uri.parse('https://example.test'));
      expect(found.methods, {SignInMethod.password, SignInMethod.browser});
    });

    test('follows the address a domain names', () async {
      server.overrides['/.well-known'] = (call) =>
          call.url.host == 'example.test'
          ? (302, 'https://www.example.test/.well-known/matrix/client')
          : (
              200,
              {
                'm.homeserver': {'base_url': 'https://matrix.example.test/'},
              },
            );
      final found = await (await open()).findServer('example.test');
      expect(found.address.host, 'matrix.example.test');
      expect(server.called('/login').single.url.host, 'matrix.example.test');
    });

    test('never uses plain HTTP, wherever the address comes from', () async {
      final account = await open();
      await expectLater(
        account.findServer('http://example.test'),
        failsWith(AccountFailure.insecureConnection),
      );
      server.overrides['/.well-known'] = (_) => (
        200,
        {
          'm.homeserver': {'base_url': 'http://example.test'},
        },
      );
      await expectLater(
        account.findServer('example.test'),
        failsWith(AccountFailure.insecureConnection),
      );
      server.overrides['/.well-known'] = (_) => (302, 'http://example.test/x');
      await expectLater(
        account.findServer('example.test'),
        failsWith(AccountFailure.insecureConnection),
      );
      await expectLater(
        account.signIn(
          ServerInfo(Uri.parse('http://example.test'), {}),
          user: 'alice',
          password: password,
          deviceName: 'Test',
        ),
        failsWith(AccountFailure.insecureConnection),
      );
      expect(server.calls.where((c) => c.url.isScheme('http')), isEmpty);
    });

    test('refuses a certificate that nobody vouches for', () async {
      final folder = storage.directory.path;
      final made = await Process.run('openssl', [
        ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1'],
        ...['-subj', '/CN=localhost', '-keyout', 'key', '-out', 'cert'],
      ], workingDirectory: folder);
      expect(made.exitCode, 0, reason: '${made.stderr}');
      final other = await HttpServer.bindSecure(
        'localhost',
        0,
        SecurityContext()
          ..useCertificateChain('$folder/cert')
          ..usePrivateKey('$folder/key'),
      );
      addTearDown(() => other.close(force: true));
      final requests = <HttpRequest>[];
      other.listen(requests.add, onError: (_) {});
      // flutter_test answers all requests itself, except in here.
      await HttpOverrides.runWithHttpOverrides(() async {
        account = await storage.openAccount();
        await expectLater(
          account!.findServer('https://localhost:${other.port}'),
          failsWith(AccountFailure.insecureConnection),
        );
      }, _RealNetwork());
      expect(requests, isEmpty);
    });

    test('says what is wrong', () async {
      final account = await open();
      await expectLater(
        account.findServer('not a name'),
        failsWith(AccountFailure.invalidServer),
      );
      server.overrides['/_matrix/client/versions'] = (_) => (200, '<html>');
      await expectLater(
        account.findServer('example.test'),
        failsWith(AccountFailure.invalidServer),
      );
      server.isOnline = false;
      await expectLater(
        account.findServer('example.test'),
        failsWith(AccountFailure.unreachable),
      );
    });
  });

  group('session', () {
    test('a wrong password leaves the account signed out', () async {
      final account = await open();
      final found = await account.findServer('example.test');
      Future<void> signIn(String password) => account.signIn(
        found,
        user: 'alice',
        password: password,
        deviceName: 'Test',
      );
      await expectLater(
        signIn('wrong'),
        failsWith(AccountFailure.wrongCredentials),
      );
      server.overrides['/login'] = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED'});
      await expectLater(
        signIn(password),
        failsWith(AccountFailure.tooManyAttempts),
      );
      expect(account.state, AccountState.signedOut);
      expect(account.identity, isNull);
    });

    test('a sign-in that fails halfway ends the new session', () async {
      final account = await open();
      server.overrides['/keys/upload'] = (_) => (500, {'errcode': 'M_UNKNOWN'});
      await expectLater(
        account.signIn(
          await account.findServer('example.test'),
          user: 'alice',
          password: password,
          deviceName: 'Test',
        ),
        throwsA(isA<AccountException>()),
      );
      expect(server.called('/logout'), hasLength(1));
      expect(account.state, AccountState.signedOut);
      await close();
      expect(await storage.dump(), isNot(contains('invented-token')));
    });

    test('continues after a restart, also offline', () async {
      await withChat('still here');
      await close();
      server.isOnline = false;
      final account = await open();
      expect(account.identity!.userId, userId);
      expect(account.chats.single.name, 'Invented');
      await account.reaches(AccountState.offline);
      server.isOnline = true;
      await account.reaches(AccountState.online);
      expect(
        server.called('/login').where((c) => c.method == 'POST'),
        hasLength(1),
      );
    });

    test('only the first sync is slim', () async {
      await withChat('one');
      final filters = [
        for (final call in server.called('/sync'))
          call.url.queryParameters['filter'],
      ];
      final first = jsonDecode(filters.first!) as Map<String, Object?>;
      final room = first['room']! as Map<String, Object?>;
      expect((room['timeline']! as Map<String, Object?>)['limit'], 1);
      // Left out now, receipts would never come: later syncs bring changes.
      expect(room, isNot(contains('ephemeral')));
      expect(filters.skip(1), everyElement('filter'));
    });

    test('signing out ends the session and deletes everything', () async {
      final account = await withChat('delete me');
      await account.signOut();
      expect(account.state, AccountState.signedOut);
      expect(account.chats, isEmpty);
      expect(server.called('/logout'), hasLength(1));
      await close();
      final rest = await storage.dump();
      expect(rest, isNot(contains('delete me')));
      expect(rest, isNot(contains(userId)));
    });

    test('signing out offline fails and keeps everything', () async {
      final account = await withChat('keep me');
      server.isOnline = false;
      await expectLater(
        account.signOut(),
        failsWith(AccountFailure.unreachable),
      );
      expect(account.chats, hasLength(1));
      await close();
      expect(await storage.dump(), contains('keep me'));
    });

    test('work that is still running writes nothing afterwards', () async {
      const bob = '@bob:example.test';
      final account = await signedIn();
      await account.receiveChat(
        server,
        [text('first')],
        state: [encryption(), member(bob)],
      );
      final timeline = await account.openTimeline(roomId);
      final signedOut = Completer<void>();
      Future<(int, Object)> late(Object answer) async {
        await signedOut.future;
        return (200, answer);
      }

      final asked = <String>{};
      server.overrides['/rooms/'] = (call) {
        if (call.path.endsWith('/messages')) {
          asked.add('history');
          return late({
            'start': 'before',
            'end': 'x',
            'chunk': [text('late history')],
          });
        }
        if (!call.path.contains('/send/')) return (200, {'chunk': <Object?>[]});
        asked.add('send');
        return late({'event_id': r'$late'});
      };
      await timeline.send('late message');
      final loading = expectLater(
        timeline.loadOlder(),
        failsWith(AccountFailure.wrongState),
      );
      while (!asked.containsAll({'history', 'send'})) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      server.overrides['/keys/query'] = (_) {
        asked.add('keys');
        return late({
          'device_keys': {bob: <String, Object?>{}},
          'master_keys': {
            bob: {
              'user_id': bob,
              'usage': ['master'],
              'keys': {'ed25519:${'A' * 43}': 'A' * 43},
            },
          },
        });
      };
      server.pushDevicesChanged(bob);
      while (!asked.contains('keys')) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await account.signOut(loseKeys: true);

      // Not into the next session either.
      server.overrides.clear();
      await account.signInTo(server);
      signedOut.complete();
      await loading;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(
        server.called('/rooms/').where((c) => c.path.contains('/send/')),
        hasLength(1),
      );
      await close();
      final rest = await storage.dump();
      for (final trace in [bob, roomId, 'late', 'A' * 43]) {
        expect(rest, isNot(contains(trace)));
      }
    });

    test('the data is deleted after the last running write', () async {
      final account = await withChat('first');
      final client = account.sdkClient!;
      final canWrite = Completer<void>();
      final written = client.database.transaction(() async {
        await client.database.storeUserProfile(
          const UserId('@late:example.test'),
          CachedProfileInformation.fromProfile(
            ProfileInformation(displayname: 'late'),
            outdated: false,
            updated: DateTime(2026),
          ),
        );
        await canWrite.future;
      });
      final signingOut = account.signOut(loseKeys: true);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      canWrite.complete();
      await written;
      await signingOut;
      await close();
      expect(await storage.dump(), isNot(contains('@late')));
    });

    test('two sign-ins at once make one session', () async {
      final account = await open();
      final found = await account.findServer('example.test');
      Future<void> signIn() => account.signIn(
        found,
        user: 'alice',
        password: password,
        deviceName: 'Test',
      );
      await Future.wait([
        signIn(),
        expectLater(signIn(), failsWith(AccountFailure.wrongState)),
      ]);
      expect(server.called('/logout'), isEmpty);
      await account.reaches(AccountState.online);
      await close();
      await (await open()).reaches(AccountState.online);
    });

    test('closing during a sign-in leaves no session', () async {
      final account = await open();
      final found = await account.findServer('example.test');
      final asked = Completer<void>();
      final answer = Completer<void>();
      server.overrides['/login'] = (_) async {
        asked.complete();
        await answer.future;
        server.validToken = 'invented-token';
        return (
          200,
          {
            'access_token': 'invented-token',
            'user_id': userId,
            'device_id': 'FAKEDEVICE',
          },
        );
      };
      final signingIn = expectLater(
        account.signIn(
          found,
          user: 'alice',
          password: password,
          deviceName: 'Test',
        ),
        failsWith(AccountFailure.wrongState),
      );
      await asked.future;
      final closing = account.close();
      answer.complete();
      await signingIn;
      await closing;
      expect(server.validToken, isNull);
      // Closing again is no error.
      await close();
      expect(await storage.dump(), isNot(contains('invented-token')));
    });

    test('closing does not wait for a server that does not answer', () async {
      final account = await open();
      final found = await account.findServer('example.test');
      final asked = Completer<void>();
      server.overrides['/login'] = (_) {
        asked.complete();
        return Completer<(int, Object)>().future;
      };
      unawaited(
        account
            .signIn(
              found,
              user: 'alice',
              password: password,
              deviceName: 'Test',
            )
            .onError((_, _) {}),
      );
      await asked.future;
      await account.close().timeout(const Duration(seconds: 4));
    });

    test('a server that only answers with errors shows as offline', () async {
      final account = await signedIn();
      server.overrides['/sync'] = (_) => (500, {'errcode': 'M_UNKNOWN'});
      server.push({});
      await account.reaches(AccountState.offline);
      server.overrides.clear();
      server.calls.clear();
      await account.reaches(AccountState.online);
      // Asked without waiting for news, to know at once.
      expect(server.called('/sync').first.url.queryParameters['timeout'], '0');
    });

    test(
      'so does one that does not answer, except to the first sync',
      () async {
        final account = await open();
        final answer = Completer<void>();
        server.overrides['/sync'] = (_) async {
          await answer.future;
          return (200, {'next_batch': 'first'});
        };
        final signingIn = account.signInTo(server);
        await account.reaches(AccountState.connecting);
        // As the SDK reports it, after 10 and 40 seconds.
        void timeOut() => account.sdkClient!.onSyncStatus.add(
          SyncStatusUpdate(
            SyncStatus.error,
            error: SdkError(exception: TimeoutException('invented')),
          ),
        );
        timeOut();
        await Future<void>.delayed(Duration.zero);
        expect(account.state, AccountState.connecting);
        server.overrides.clear();
        answer.complete();
        await signingIn;
        timeOut();
        await account.reaches(AccountState.offline);
      },
    );

    test('a soft logout asks for the password and keeps the data', () async {
      final account = await withChat('still here');
      final device = server.called('/keys/upload').length;
      server.endSession(soft: true);
      await account.reaches(AccountState.passwordNeeded);
      expect(account.chats, hasLength(1));

      await expectLater(
        account.continueSession('wrong'),
        failsWith(AccountFailure.wrongCredentials),
      );
      expect(account.state, AccountState.passwordNeeded);
      await account.continueSession(password);
      await account.reaches(AccountState.online);
      expect(server.called('/login').last.body['device_id'], 'FAKEDEVICE');
      expect(server.called('/keys/upload'), hasLength(device));

      // The new token is stored.
      await close();
      await (await open()).reaches(AccountState.online);
    });

    test('another account cannot take over a soft logout', () async {
      final account = await signedIn();
      server.endSession(soft: true);
      await account.reaches(AccountState.passwordNeeded);
      server.overrides['/login'] = (_) => (
        200,
        {
          'access_token': 'other',
          'user_id': '@mallory:example.test',
          'device_id': 'FAKEDEVICE',
        },
      );
      await expectLater(
        account.continueSession(password),
        failsWith(AccountFailure.refused),
      );
      expect(account.state, AccountState.passwordNeeded);
    });

    test('a hard logout drops token and keys and hides messages', () async {
      final account = await withChat('hidden for now');
      final timeline = await account.openTimeline(roomId);
      server.endSession(soft: false);
      await account.reaches(AccountState.ended);
      expect(account.chats, isEmpty);
      await expectLater(
        timeline.send('too late'),
        failsWith(AccountFailure.wrongState),
      );
      await expectLater(
        account.openTimeline(roomId),
        failsWith(AccountFailure.wrongState),
      );
      await expectLater(
        account.signIn(
          ServerInfo(Uri.parse('https://example.test'), {}),
          user: 'alice',
          password: password,
          deviceName: 'Test',
        ),
        failsWith(AccountFailure.wrongState),
      );
      await close();
      final rest = await storage.dump();
      expect(rest, isNot(contains('invented-token')));
      expect(rest, isNot(contains('olm_account')));
      expect(rest, contains('hidden for now'));

      // Seven days, also over a restart.
      var now = DateTime.now().add(const Duration(days: 6));
      final again = await open(now: () => now);
      expect(again.state, AccountState.ended);
      expect(again.identity!.userId, userId);
      await close();
      now = DateTime.now().add(const Duration(days: 8));
      expect((await open(now: () => now)).state, AccountState.signedOut);
      await close();
      expect(await storage.dump(), isNot(contains('hidden for now')));
    });

    test('nothing is added after a hard logout', () async {
      final account = await withChat('hidden for now');
      final timeline = await account.openTimeline(roomId);
      final answer = Completer<void>();
      server.overrides['/rooms/'] = (_) async {
        await answer.future;
        return (
          200,
          {
            'start': 'before',
            'chunk': [text('too late')],
          },
        );
      };
      final loading = expectLater(
        timeline.loadOlder(),
        failsWith(AccountFailure.wrongState),
      );
      while (server.called('/rooms/').isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      server.endSession(soft: false);
      await account.reaches(AccountState.ended);
      answer.complete();
      await loading;
      await close();
      expect(await storage.dump(), isNot(contains('too late')));
    });

    test('what is left after a hard logout can be deleted at once', () async {
      final account = await withChat('hidden for now');
      server.endSession(soft: false);
      await account.reaches(AccountState.ended);
      await account.deleteEndedData();
      expect(account.state, AccountState.signedOut);
      expect(account.identity, isNull);
      await close();
      expect(await storage.dump(), isNot(contains('hidden for now')));
    });
  });

  group('a new chat that exists is reported', () {
    const bob = '@bob:example.test';

    test('when the next sync is slow', () async {
      final account = await signedIn();
      expect(await account.createChat([bob]), roomId);
      expect(server.called('/createRoom'), hasLength(1));
    });

    test('when its state arrives in two parts', () async {
      final account = await signedIn();
      final creating = account.createChat([bob]);
      await account.receiveChat(server, []);
      await account.receiveChat(server, [], state: [encryption()]);
      expect(await creating, roomId);
    });

    test('when it cannot be marked as direct', () async {
      final account = await signedIn();
      server.overrides['/user/'] = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      final creating = account.createChat([bob]);
      await account.receiveChat(server, [], state: [encryption()]);
      expect(await creating, roomId);
      expect(server.called('/user/').last.path, contains('m.direct'));
    });
  });

  test('an identity that appears while the server is asked is seen', () async {
    final identity = (await signedIn()).ownIdentity;
    await identity.reaches(IdentityState.missing);

    // The last question of a look, after the one for the identity.
    final asked = Completer<void>();
    final answered = Completer<void>();
    server.overrides['/room_keys/version'] = (_) async {
      if (!asked.isCompleted) asked.complete();
      await answered.future;
      return (404, {'errcode': 'M_NOT_FOUND'});
    };
    final look = identity.refresh();
    await asked.future;
    // Another device creates one. What a sync asks for because of it takes
    // longer than the rest of that look.
    final changed = Completer<void>();
    final listed = Completer<void>();
    server.overrides['/keys/query'] = (_) async {
      if (!changed.isCompleted) changed.complete();
      await listed.future;
      return (
        200,
        {
          'device_keys': <String, Object?>{},
          'master_keys': {
            userId: crossSigningKey(userId, PkSigning(), ['master']),
          },
        },
      );
    };
    server.pushDevicesChanged(userId);
    await changed.future;
    answered.complete();
    await look;
    expect(identity.status.state, IdentityState.missing);
    listed.complete();
    await identity.reaches(IdentityState.unconfirmed);
  });

  test('an answer is decoded without holding up the interface', () async {
    final account = await signedIn();
    var hasDrawn = false;
    server.overrides['/sync'] = (_) {
      // Would have to wait if the main isolate decoded.
      Timer.run(() => hasDrawn = true);
      return (200, {'next_batch': 'invented'});
    };
    await account.sdkClient!.sync(since: 'x');
    expect(hasDrawn, isTrue);
  });

  group('a start that fails deletes nothing', () {
    Future<void> setValue(String key, String value) => storage.inspect(
      'matrix',
      (db) => db.update(
        'box_client',
        {'v': value},
        where: 'k = ?',
        whereArgs: [key],
      ),
    );
    Future<String> value(String key) => storage.inspect(
      'matrix',
      (db) async =>
          (await db.query(
                'box_client',
                where: 'k = ?',
                whereArgs: [key],
              )).single['v']!
              as String,
    );

    test('with a damaged key account', () async {
      await withChat('still here');
      await close();
      final intact = await value('olm_account');
      await setValue('olm_account', 'damaged');
      final before = await storage.dump();
      await expectLater(open(), failsWith(AccountFailure.startFailed));
      expect(await storage.dump(), before);

      await setValue('olm_account', intact);
      expect((await open()).chats, hasLength(1));
    });

    test('with data of a newer version', () async {
      await withChat('still here');
      await close();
      await setValue('version', '999');
      final before = await storage.dump();
      await expectLater(open(), failsWith(AccountFailure.startFailed));
      expect(await storage.dump(), before);
    });

    test('with a newer list of trusted identities', () async {
      await signedIn();
      await close();
      await storage.inspect(
        'matrix_trust',
        (db) => db.execute('PRAGMA user_version = 99'),
      );
      await expectLater(open(), failsWith(AccountFailure.startFailed));
    });

    test('and an unencrypted database is refused', () async {
      await expectLater(
        MatrixAccount.open(
          profile: const PersonalProfile(),
          openDatabase: (name) => databaseFactoryFfi.openDatabase(
            '${storage.directory.path}/plain-$name.db',
            options: OpenDatabaseOptions(singleInstance: false),
          ),
          httpClient: server,
          loadLibrary: loadLibrary,
        ),
        failsWith(AccountFailure.startFailed),
      );
    });
  });
}

final class _RealNetwork extends HttpOverrides {}
