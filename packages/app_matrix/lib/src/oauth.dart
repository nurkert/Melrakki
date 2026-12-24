// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'secure_http.dart';

/// The tokens of a session that was begun in the browser.
final class OAuthTokens {
  OAuthTokens({
    required this.access,
    required this.refresh,
    required Duration? lifetime,
    DateTime? now,
  }) : expiresAt = (now ?? DateTime.now()).add(lifetime ?? _forever);

  /// Without an end the SDK would take the session for one with a password.
  static const _forever = Duration(days: 36500);

  final String access;

  /// Null if the server gave none, or left the one before valid.
  final String? refresh;
  final DateTime expiresAt;
}

/// The server gives no new tokens. Asking again changes nothing.
final class OAuthRefusal implements Exception {
  const OAuthRefusal({this.isOver = false});

  /// Whether it said that what it gave out does not count any more. Everything
  /// else, such as a request it does not understand, leaves a session alive.
  final bool isOver;
}

/// The server answers, and does not say any more that it works this way.
final class NoOAuth implements Exception {
  const NoOAuth();
}

/// The part of a server that signs people in on a page of its own, as the
/// server describes it (Matrix 1.18, section 5.7).
///
/// The SDK makes the random values, the address of the page and the entry of
/// this app. The requests for tokens are made here: the SDK reads neither an
/// answer that is not JSON nor stores a token before it uses it.
final class OAuthServer {
  OAuthServer._(this._http, this._metadata, this._json);

  /// Null if this app cannot sign in at the server this way.
  static Future<OAuthServer?> find(SecureHttpClient network, Uri server) async {
    final found = await describedBy(network, server);
    return found != null && found._canSignIn ? found : null;
  }

  /// Null if the server does not work this way. For a session that is here
  /// already it need not offer all that a sign-in needs.
  ///
  /// Only the answer that there is no such thing counts as that. An address
  /// without TLS, a limit, a block and a fault are errors: none of them may
  /// lead to typing the password into the app instead.
  static Future<OAuthServer?> describedBy(
    SecureHttpClient network,
    Uri server,
  ) async {
    final response = await network
        .get(server.resolve('/_matrix/client/v1/auth_metadata'))
        .timeout(_patience);
    if (response.statusCode == 429) throw _tooMany;
    if (response.statusCode != 200) {
      return response.statusCode == 404 || _isUnrecognized(response)
          ? null
          : throw _unreachable;
    }
    final Map<String, Object?> json;
    final GetAuthMetadataResponse metadata;
    try {
      json =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>;
      metadata = GetAuthMetadataResponse.fromJson({
        ...json,
        // The SDK fails on actions it does not know, and on a list left out.
        'account_management_actions_supported': null,
        'response_modes_supported':
            json['response_modes_supported'] ?? const [],
      });
    } catch (_) {
      return null; // some servers answer every address with a page
    }
    for (final address in [
      metadata.authorizationEndpoint,
      metadata.tokenEndpoint,
      metadata.registrationEndpoint,
      metadata.revocationEndpoint,
    ]) {
      if (!_isSafe(network, address)) throw const InsecureAddress();
    }
    return OAuthServer._(network, metadata, json);
  }

  bool get _canSignIn =>
      _metadata.codeChallengeMethodsSupported.contains('S256') &&
      _metadata.responseTypesSupported.contains('code') &&
      _metadata.grantTypesSupported.toSet().containsAll({
        'authorization_code',
        'refresh_token',
      });

  /// How a Matrix server says that it does not know an address.
  static bool _isUnrecognized(http.Response response) {
    try {
      return (jsonDecode(utf8.decode(response.bodyBytes)) as Map)['errcode'] ==
          'M_UNRECOGNIZED';
    } catch (_) {
      return false;
    }
  }

  static bool _isSafe(SecureHttpClient network, Uri address) =>
      network.accepts(address) &&
      address.host.isNotEmpty &&
      address.userInfo.isEmpty;

  static const _patience = Duration(seconds: 30);
  static const _unreachable = AccountException(AccountFailure.unreachable);
  static const _tooMany = AccountException(AccountFailure.tooManyAttempts);

  final SecureHttpClient _http;
  final GetAuthMetadataResponse _metadata;
  final Map<String, Object?> _json;

  Uri get tokenEndpoint => _metadata.tokenEndpoint;
  Uri get revocationEndpoint => _metadata.revocationEndpoint;
  String? get issuer => _json['issuer'] as String?;

  /// Whether an answer has to say from which server it is.
  bool get namesItself =>
      _json['authorization_response_iss_parameter_supported'] == true;

  /// The page of the account, for [action] and [deviceId] if it knows them.
  /// Only what the server describes counts, and only with TLS.
  Uri? accountPage([String? action, String? deviceId]) {
    final page = _metadata.accountManagementUri;
    if (page == null || !_isSafe(_http, page)) return null;
    final known = _json['account_management_actions_supported'];
    if (action == null || known is! List || !known.contains(action)) {
      return page;
    }
    return page.replace(
      queryParameters: {
        ...page.queryParametersAll,
        'action': action,
        'device_id': ?deviceId,
      },
    );
  }

  /// Enters the app at the server, as Matrix wants it before each sign-in, and
  /// makes the page with its random values.
  Future<OidcLoginSession> begin({
    required AppIntroduction app,
    required Uri returnTo,
    required String deviceId,
    required bool hasStableScopes,
  }) async {
    final client = _Outline(_http, _metadata);
    final entry = await client
        .registerOidcClient(
          redirectUris: [returnTo],
          applicationType: OidcApplicationType.native,
          clientInformation: OidcClientInformation(
            clientName: app.name,
            clientUri: app.website,
            logoUri: null,
            tosUri: null,
            policyUri: null,
          ),
        )
        .timeout(_patience);
    final prefix = hasStableScopes
        ? 'urn:matrix:client'
        : 'urn:matrix:org.matrix.msc2967.client';
    return client.initOidcLoginSession(
      oidcClientData: entry,
      redirectUri: returnTo,
      deviceId: deviceId,
      responseMode: OidcResponseMode.query,
      scopes: {'$prefix:api:*', '$prefix:device:$deviceId'},
    );
  }

  Future<OAuthTokens> refresh(String clientId, String token) =>
      askForTokens(_http, tokenEndpoint, {
        'grant_type': 'refresh_token',
        'refresh_token': token,
        'client_id': clientId,
      });

  /// Ends the session that [token] belongs to. The server also says yes to one
  /// it does not know, so it has to be one that is certainly in use.
  Future<void> revoke(String clientId, String token, {bool isRefresh = true}) =>
      endSession(
        _http,
        revocationEndpoint,
        clientId,
        token,
        isRefresh: isRefresh,
      );

  static Future<void> endSession(
    SecureHttpClient network,
    Uri endpoint,
    String clientId,
    String token, {
    bool isRefresh = true,
  }) async {
    final response = await network
        .post(
          endpoint,
          body: {
            'token': token,
            'token_type_hint': isRefresh ? 'refresh_token' : 'access_token',
            'client_id': clientId,
          },
        )
        .timeout(_patience);
    if (response.statusCode != 200) _fail(response);
  }

  /// Throws an [OAuthRefusal] only for an answer that is final.
  static Future<OAuthTokens> askForTokens(
    SecureHttpClient network,
    Uri endpoint,
    Map<String, String> question,
  ) async {
    final response = await network
        .post(endpoint, body: question)
        .timeout(_patience);
    if (response.statusCode != 200) _fail(response);
    try {
      final json =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>;
      if ('${json['token_type']}'.toLowerCase() != 'bearer') throw _unreachable;
      final seconds = json['expires_in'];
      return OAuthTokens(
        access: json['access_token']! as String,
        refresh: json['refresh_token'] as String?,
        lifetime: seconds is num
            ? Duration(seconds: seconds.clamp(0, 1 << 31).toInt())
            : null,
      );
    } catch (_) {
      throw _unreachable; // half an answer, or a page of something in between
    }
  }

  /// What RFC 6749 calls these is final. A limit, a fault or a page of
  /// something in between is not.
  static const _final = {
    'invalid_grant',
    'invalid_client',
    'invalid_request',
    'invalid_scope',
    'unauthorized_client',
    'unsupported_grant_type',
  };

  static Never _fail(http.Response response) {
    if (response.statusCode == 429) throw _tooMany;
    if (response.statusCode >= 400 && response.statusCode < 500) {
      Object? error;
      try {
        error = (jsonDecode(utf8.decode(response.bodyBytes)) as Map)['error'];
      } catch (_) {}
      if (_final.contains(error)) {
        throw OAuthRefusal(isOver: error == 'invalid_grant');
      }
    }
    throw _unreachable;
  }
}

/// Gives the SDK's functions for this what they need of a client. It is never
/// signed in and stores nothing.
final class _Outline extends Client {
  _Outline(http.Client network, this._metadata)
    : super('sign-in', database: _NoDatabase(), httpClient: network);

  final GetAuthMetadataResponse _metadata;

  @override
  Future<GetAuthMetadataResponse> getAuthMetadata({
    Duration cacheLifetime = Duration.zero,
    bool throwOnUpdateFailure = false,
  }) async => _metadata;

  /// The refusal of an entry says nothing that helps the user.
  @override
  Never unexpectedResponse(http.BaseResponse response, List<int> body) =>
      throw AccountException(
        response.statusCode == 429
            ? AccountFailure.tooManyAttempts
            : response.statusCode >= 500
            ? AccountFailure.unreachable
            : AccountFailure.refused,
      );
}

final class _NoDatabase implements DatabaseApi {
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('a sign-in stores nothing here');
}
