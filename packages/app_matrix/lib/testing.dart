// SPDX-License-Identifier: AGPL-3.0-or-later

/// Somebody to talk to in tests of the app, which may not use the SDK itself.
/// The app must not import this: it accepts servers without a certificate.
library;

// This is a test, only for another package.
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:async';

import 'package:app_core/app_core.dart';

import 'src/matrix_account.dart';

/// Another person with this app, but without its screens, on a local server.
final class TestPerson {
  TestPerson._(this._account);

  static Future<TestPerson> signIn({
    required Uri server,
    required String user,
    required String password,
    required OpenDatabase openDatabase,
    required Future<void> Function() loadLibrary,
  }) async {
    final account = await MatrixAccount.open(
      openDatabase: openDatabase,
      loadLibrary: loadLibrary,
      allowLoopbackHttp: true,
    );
    await account.signIn(
      await account.findServer('$server'),
      user: user,
      password: password,
      deviceName: 'Test',
    );
    final identity = account.ownIdentity;
    while (identity.status.state != IdentityState.missing) {
      await identity.statuses.first.timeout(const Duration(seconds: 30));
    }
    final setup = await identity.begin();
    await setup.finish(setup.recoveryKey, approve: (_) async => password);
    return TestPerson._(account).._agree();
  }

  final MatrixAccount _account;
  ChatTimeline? _timeline;

  /// Says yes to every comparison, as if both looked at the same.
  void _agree() => _account.ownIdentity.requests.listen((comparison) {
    comparison.states.listen((state) {
      if (state == ComparisonState.comparing) {
        unawaited(comparison.answer(isSame: true));
      }
    });
    unawaited(comparison.accept());
  });

  /// Accepts the first invitation. False if there is none yet.
  Future<bool> join() async {
    final client = _account.sdkClient!;
    final room = client.rooms.firstOrNull;
    if (room == null) return false;
    await room.join();
    await client.waitForRoomInSync(room.id, join: true);
    _timeline = await _account.openTimeline(room.id);
    return true;
  }

  Future<void> send(String text) => _timeline!.send(text);

  /// Everything that could be decrypted, newest first.
  List<String> get texts => [
    for (final message in _timeline!.state.messages)
      if (message.content case TextContent(:final text)) text,
  ];

  Future<void> close() => _account.close();
}
