// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' show ClientException;
import 'package:matrix/matrix.dart';
// Thrown by `init`, but not exported.
// ignore: implementation_imports
import 'package:matrix/src/utils/client_init_exception.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'secure_http.dart';

/// Runs [action] of the SDK so that nothing it prints or throws gets out.
///
/// The texts contain messages, tokens and keys: an exception of the database
/// carries the values of its statement, one of the SDK the access token.
Future<T> quietly<T>(Future<T> Function() action) {
  _silenceLogger();
  // Made outside the zone: errors do not cross from one error zone to another.
  final result = Completer<T>();
  unawaited(
    _zone.run(() async {
      try {
        result.complete(await action());
      } catch (e) {
        result.completeError(AccountException(failureOf(e)));
      }
    }),
  );
  return result.future;
}

final _zone = Zone.root.fork(
  specification: ZoneSpecification(
    print: (_, _, _, _) {},
    // From work the SDK does not wait for. It tries again by itself.
    handleUncaughtError: (_, _, _, _, _) {},
  ),
);

void _silenceLogger() {
  Logs()
    // The lowest level. It is still printed, and for work that the SDK moves
    // to the root zone the zone above does not help.
    ..level = Level.wtf
    ..onLog = (event) {
      Logs().outputEvents.clear();
      if (event.level == Level.wtf && event.exception is DatabaseException) {
        // Thrown before the print. The operation has failed anyway.
        throw const AccountException(AccountFailure.unexpected);
      }
    };
}

AccountFailure failureOf(Object error) => switch (error) {
  AccountException(:final failure) => failure,
  InsecureAddress() || TlsException() => AccountFailure.insecureConnection,
  ClientInitException(:final originalException) => failureOf(originalException),
  MatrixException(error: MatrixError.M_LIMIT_EXCEEDED) =>
    AccountFailure.tooManyAttempts,
  MatrixException() => AccountFailure.refused,
  SocketException() ||
  ClientException() ||
  TimeoutException() => AccountFailure.unreachable,
  _ => AccountFailure.unexpected,
};
