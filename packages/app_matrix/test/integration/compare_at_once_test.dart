// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 9))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:http/http.dart';

import '../support/homeserver.dart';
import '../support/storage.dart';

/// Two of this app compare over a slow line, where both can begin.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  test('two of this app always get to the pictures', () async {
    final storages = [await Storage.temporary(), await Storage.temporary()];
    final accounts = <MatrixAccount>[];
    addTearDown(() async {
      for (final account in accounts) {
        await account.close();
      }
      for (final storage in storages) {
        storage.delete();
      }
    });
    final name = await register('alice');
    final line = _SlowLine();
    for (final storage in storages) {
      final account = await storage.openAccount(httpClient: line);
      accounts.add(account);
      await account.signInAs(name);
      await account.reaches(AccountState.online);
      if (accounts.length == 1) await account.createIdentity();
    }
    final [first, second] = accounts;
    await second.ownIdentity.shows((s) => s.hasOtherDevices);
    final ends = <String>[];
    // Who asks gets there with the start shortly before the other side begins
    // by itself, or after it. Whose start counts then depends on the IDs of the
    // devices, so both of them ask.
    for (final pause in [2500, 2800, 3100, 3400]) {
      for (final (asks, answers) in [(first, second), (second, first)]) {
        final asked = answers.ownIdentity.requests.first;
        final started = await asks.ownIdentity.compareDevice(
          answers.sdkClient!.deviceID,
        );
        final request = await asked;
        line.pause = Duration(milliseconds: pause);
        await request.accept();
        for (final side in [started, request]) {
          await until<ComparisonState>(
            side.states,
            () => side.state,
            (s) =>
                s == ComparisonState.comparing ||
                s == ComparisonState.cancelled,
          );
        }
        ends.add('${started.state.name} ${request.state.name}');
        expect(started.pictures, request.pictures, reason: '$pause ms');
        line.pause = Duration.zero;
        await started.cancel();
        await until<ComparisonState>(
          request.states,
          () => request.state,
          (s) => s == ComparisonState.cancelled,
        ).onError<StateError>((_, _) => ComparisonState.cancelled);
      }
    }
    expect(ends, everyElement('comparing comparing'));
  });
}

/// Everything that is sent to devices takes its time.
final class _SlowLine extends BaseClient {
  final _inner = Client();
  var pause = Duration.zero;

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    if (request.url.path.contains('/sendToDevice/')) {
      await Future<void>.delayed(pause);
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
