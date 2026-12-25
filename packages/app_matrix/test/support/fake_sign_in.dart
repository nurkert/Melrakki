// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';

import 'fake_server.dart';

final returnTo = Uri.parse('invalid.example.messenger:/signed-in');
final introduction = AppIntroduction(
  name: 'Test',
  website: Uri.parse('https://messenger.example.invalid/'),
  deviceName: 'Test, here',
);

/// Lets people sign in to a [FakeServer] in the browser. It treats tokens as
/// the Matrix Authentication Service does.
final class FakeSignIn {
  FakeSignIn(this._server) {
    _server.overrides
      ..['/auth_metadata'] = ((_) => (200, metadata))
      ..['/oauth/register'] = _register
      ..['/oauth/token'] = _token
      ..['/oauth/revoke'] = _revoke
      ..['/account/whoami'] = _whoami;
  }

  final FakeServer _server;

  /// What it says about itself. Tests change parts.
  final metadata = <String, Object?>{
    'issuer': 'https://login.example.test/',
    'authorization_endpoint': 'https://login.example.test/authorize?lang=en',
    'token_endpoint': 'https://login.example.test/oauth/token',
    'registration_endpoint': 'https://login.example.test/oauth/register',
    'revocation_endpoint': 'https://login.example.test/oauth/revoke',
    'response_types_supported': ['code'],
    'grant_types_supported': ['authorization_code', 'refresh_token'],
    'code_challenge_methods_supported': ['S256'],
    'account_management_uri': 'https://login.example.test/account/',
    'account_management_actions_supported': [
      'org.matrix.device_delete',
      'org.matrix.cross_signing_reset',
      'invented.later',
    ],
  };

  /// How long an access token lives.
  var lifetime = const Duration(minutes: 5);
  var user = userId;

  /// Null names the one that was asked for.
  String? device;
  String? _askedDevice;
  var _count = 0;

  /// The refresh token now, and the one before while the new pair is unused.
  String? refreshToken;
  String? _former;
  var isRevoked = false;

  /// Whether a session can be renewed.
  var givesRefresh = true;

  void end() => refreshToken = _former = _server.validToken = null;

  /// What the page leads back to when somebody signs in on it.
  Uri answerTo(BrowserSignIn begun) {
    _askedDevice = RegExp('device:([A-Z]+)')
        .firstMatch(begun.page.queryParameters['scope']!)![1];
    return returnTo.replace(
      queryParameters: {'code': 'invented-code', 'state': begun.state},
    );
  }

  (int, Object) _register(Call call) =>
      (201, {...call.body, 'client_id': 'entry-${++_count}'});

  (int, Object) _token(Call call) {
    final given = call.body['refresh_token'];
    if (call.body['grant_type'] == 'refresh_token') {
      // The old one again is fine as long as nobody has used the new pair.
      if (given == null || given != refreshToken && given != _former) {
        return (400, {'error': 'invalid_grant'});
      }
    } else if (call.body['code'] != 'invented-code') {
      return (400, {'error': 'invalid_grant'});
    }
    _former = given as String?;
    refreshToken = 'invented-refresh-${++_count}';
    _server.validToken = 'invented-access-$_count';
    return (
      200,
      {
        'access_token': _server.validToken,
        if (givesRefresh) 'refresh_token': refreshToken,
        'token_type': 'Bearer',
        'expires_in': lifetime.inSeconds,
      },
    );
  }

  (int, Object) _revoke(Call call) {
    // It says yes to all of them.
    final isRefresh = call.body['token_type_hint'] == 'refresh_token';
    if (call.body['token'] == (isRefresh ? refreshToken : _server.validToken)) {
      isRevoked = true;
      end();
    }
    return (200, <String, Object?>{});
  }

  (int, Object) _whoami(Call call) =>
      (200, {'user_id': user, 'device_id': device ?? _askedDevice!});
}

extension BrowserSession on MatrixAccount {
  Future<BrowserSignIn> begin([ServerInfo? server]) async => beginInBrowser(
    server ?? await findServer('example.test'),
    returnTo: returnTo,
    app: introduction,
  );
}
