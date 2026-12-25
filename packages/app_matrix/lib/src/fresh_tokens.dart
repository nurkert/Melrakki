// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:http/http.dart' as http;

import 'secure_http.dart';

/// The line of one session. Tokens from the browser live for a few minutes, and
/// after a sleep every waiting request would go out with one that has ended:
/// here each waits for a new one instead.
final class FreshTokens extends http.BaseClient {
  FreshTokens(this._network);

  final SecureHttpClient _network;

  /// Gives the token to send, once it can be used.
  Future<String> Function()? token;

  /// Whether a request may not go out at all, whoever makes it.
  bool Function(Uri address)? refuses;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (refuses?.call(request.url) ?? false) {
      throw const AccountException(AccountFailure.wrongState);
    }
    if (token != null && request.headers.containsKey('authorization')) {
      final ended = switch (request) {
        http.Abortable(:final abortTrigger?) => abortTrigger.then<Never>(
          (_) => throw http.RequestAbortedException(request.url),
        ),
        _ => null,
      };
      // One that was given up meanwhile does not go out.
      final fresh = await Future.any([token!(), ?ended]);
      request.headers['authorization'] = 'Bearer $fresh';
    }
    return _network.send(request);
  }

  /// The line belongs to the account and serves its next session.
  @override
  void close() {}
}
