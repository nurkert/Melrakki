// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
// Not exported, but the source of the SDK's own random values.
// ignore: implementation_imports
import 'package:matrix/src/utils/crypto/crypto.dart' show secureRandomBytes;

import 'oauth.dart';
import 'secure_http.dart';

/// A sign-in in the browser that waits for its answer, with all that is needed
/// to use it. It lives only in the encrypted database.
final class BrowserAttempt {
  BrowserAttempt({
    required this.shown,
    required this.returnTo,
    required this.deviceId,
    required this.deviceName,
    this.oauth,
  });

  factory BrowserAttempt.fromJson(String text) {
    final json = jsonDecode(text) as Map<String, Object?>;
    Uri address(String key) => Uri.parse(json[key]! as String);
    return BrowserAttempt(
      shown: BrowserSignIn(
        server: address('server'),
        page: address('page'),
        state: json['state']! as String,
        until: DateTime.fromMillisecondsSinceEpoch(json['until']! as int),
        isRenewal: json['is_renewal']! as bool,
      ),
      returnTo: address('return_to'),
      deviceId: json['device_id']! as String,
      deviceName: json['device_name']! as String,
      oauth: json['client_id'] == null
          ? null
          : (
              clientId: json['client_id']! as String,
              verifier: json['verifier']! as String,
              tokens: address('tokens'),
              revocation: address('revocation'),
              issuer: json['issuer'] as String?,
              namesItself: json['names_itself']! as bool,
            ),
    );
  }

  /// How long a person has for it. Servers do not wait longer either.
  static const patience = Duration(minutes: 10);

  /// What is left of it while its answer is used: no secret, and out of time,
  /// so that no answer works twice. If the app is closed meanwhile, this tells
  /// the next one that the sign-in was interrupted.
  BrowserAttempt get spent => BrowserAttempt(
    shown: BrowserSignIn(
      server: shown.server,
      page: shown.page,
      state: shown.state,
      until: DateTime.fromMillisecondsSinceEpoch(0),
      isRenewal: shown.isRenewal,
    ),
    returnTo: returnTo,
    deviceId: deviceId,
    deviceName: deviceName,
  );

  final BrowserSignIn shown;
  final Uri returnTo;
  final String deviceId;
  final String deviceName;

  /// Null for the older way, in which the answer brings a token to sign in
  /// with. It has no proof that the answer goes to the one who asked.
  ///
  /// The addresses are those from the beginning: another description of the
  /// server in between cannot send the answer elsewhere.
  final ({
    String clientId,
    String verifier,
    Uri tokens,
    Uri revocation,
    String? issuer,
    bool namesItself,
  })?
  oauth;

  String toJson() => jsonEncode({
    'server': '${shown.server}',
    'page': '${shown.page}',
    'state': shown.state,
    'until': shown.until.millisecondsSinceEpoch,
    'is_renewal': shown.isRenewal,
    'return_to': '$returnTo',
    'device_id': deviceId,
    'device_name': deviceName,
    if (oauth case final oauth?) ...{
      'client_id': oauth.clientId,
      'verifier': oauth.verifier,
      'tokens': '${oauth.tokens}',
      'revocation': '${oauth.revocation}',
      'issuer': oauth.issuer,
      'names_itself': oauth.namesItself,
    },
  });

  /// [deviceId] is that of the session to go on with, if there is one.
  static Future<BrowserAttempt> begin(
    SecureHttpClient network,
    ServerInfo info, {
    required Uri returnTo,
    required AppIntroduction app,
    required String? deviceId,
    required DateTime now,
  }) async {
    final server = info.address;
    final device = deviceId ?? generateRandomDeviceId();
    BrowserSignIn shown(Uri page, String state) => BrowserSignIn(
      server: server,
      page: page,
      state: state,
      until: now.add(patience),
      isRenewal: deviceId != null,
    );
    final oauth = await OAuthServer.find(network, server);
    if (oauth == null) {
      // The older way has no proof of who asked, and nobody chose it.
      if (info.usesOAuth) {
        throw const AccountException(AccountFailure.unexpected);
      }
      final state = base64UrlEncodeNoPadding(secureRandomBytes(32));
      final page = server
          .resolve('/_matrix/client/v3/login/sso/redirect')
          .replace(
            queryParameters: {
              'redirectUrl':
                  '${returnTo.replace(queryParameters: {'state': state})}',
            },
          );
      return BrowserAttempt(
        shown: shown(page, state),
        returnTo: returnTo,
        deviceId: device,
        deviceName: app.deviceName,
      );
    }
    final versions = await MatrixApi(
      homeserver: server,
      httpClient: network,
    ).getVersions().timeout(const Duration(seconds: 30));
    final session = await oauth.begin(
      app: app,
      returnTo: returnTo,
      deviceId: device,
      hasStableScopes: versions.versions.any(_hasStableScopes),
    );
    return BrowserAttempt(
      shown: shown(session.authenticationUri, session.state),
      returnTo: returnTo,
      deviceId: device,
      deviceName: app.deviceName,
      oauth: (
        clientId: session.oidcClientData.clientId,
        verifier: session.codeVerifier,
        tokens: oauth.tokenEndpoint,
        revocation: oauth.revocationEndpoint,
        issuer: oauth.issuer,
        namesItself: oauth.namesItself,
      ),
    );
  }

  /// From Matrix 1.15 on.
  static bool _hasStableScopes(String version) {
    final parts = RegExp(r'^v(\d+)\.(\d+)$').firstMatch(version);
    if (parts == null) return false;
    final (major, minor) = (int.parse(parts[1]!), int.parse(parts[2]!));
    return major > 1 || major == 1 && minor >= 15;
  }

  /// The code or token in [answer]. Throws if it says no or is not for this.
  String read(Uri answer, DateTime now) {
    final values = answer.queryParametersAll;
    // Twice the same name could mean one thing here and another elsewhere.
    String? value(String name) => switch (values[name]) {
      null => null,
      [final single] => single,
      _ => throw const AccountException(AccountFailure.signInExpired),
    };

    if (answer.scheme != returnTo.scheme ||
        answer.path != returnTo.path ||
        value('state') != shown.state ||
        now.isAfter(shown.until)) {
      throw const AccountException(AccountFailure.signInExpired);
    }
    if (oauth case final oauth?) {
      final issuer = value('iss');
      if (issuer == null ? oauth.namesItself : issuer != oauth.issuer) {
        throw const AccountException(AccountFailure.refused);
      }
    }
    if (value('error') case final error?) {
      throw AccountException(
        error == 'access_denied'
            ? AccountFailure.cancelled
            : AccountFailure.refused,
      );
    }
    final given = value(oauth == null ? 'loginToken' : 'code');
    if (given == null || given.isEmpty) {
      throw const AccountException(AccountFailure.refused);
    }
    return given;
  }
}
