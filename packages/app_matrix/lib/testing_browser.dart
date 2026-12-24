// SPDX-License-Identifier: AGPL-3.0-or-later

/// Somebody in front of a browser, for tests against the local server of
/// tool/with_sign_in_server.sh. The app must not import this.
library;

import 'dart:convert';
import 'dart:io';

import 'package:vodozemac/vodozemac.dart' as vod;

/// Fills in the pages of the Matrix Authentication Service as a person would,
/// with plain requests. It keeps cookies, so it stays signed in there.
final class ScriptedBrowser {
  ScriptedBrowser(this.user, this.password);

  final String user;
  final String password;

  /// Whether the person allows the app what it asks for.
  var consents = true;

  final _client = HttpClient();
  final _cookies = <String, String>{};
  late Uri _service;

  /// Opens [page] and does what it asks for. Returns the address that it leads
  /// to in the end, outside of the service, without going there.
  Future<Uri> visit(Uri page) async {
    _service = page.resolve('/');
    var here = page;
    var (next, text) = await _ask('GET', here);
    for (var steps = 0; steps < 12; steps++) {
      if (next != null) {
        here = here.resolveUri(next);
        if (here.origin != _service.origin) return here;
        (next, text) = await _ask('GET', here);
        continue;
      }
      final secret = RegExp('name="csrf" value="([^"]+)"').firstMatch(text);
      if (secret == null) throw StateError('no form on ${here.path}');
      if (text.contains('name="password"')) {
        (next, text) = await _ask('POST', here, {
          'csrf': secret[1]!,
          'username': user,
          'password': password,
        });
      } else if (consents) {
        (next, text) = await _ask('POST', here, {'csrf': secret[1]!});
      } else {
        final refusal = RegExp('href="([^"]*error=access_denied[^"]*)"')
            .firstMatch(text)![1]!;
        next = Uri.parse(
          refusal.replaceAll('&amp;', '&').replaceAll('&#x2f;', '/'),
        );
      }
    }
    throw StateError('the pages lead nowhere, last ${here.path}');
  }

  /// [visit], and then the way back to a program on this computer. Returns the
  /// text that the person sees last.
  Future<String> visitAndReturn(Uri page) async {
    final request = await _client.getUrl(await visit(page));
    return utf8.decodeStream(await request.close());
  }

  Future<(Uri?, String)> _ask(
    String method,
    Uri address, [
    Object? body,
  ]) async {
    final request = await _client.openUrl(method, address);
    request.followRedirects = false;
    if (_cookies.isNotEmpty) {
      request.headers.set(
        'cookie',
        [for (final MapEntry(:key, :value) in _cookies.entries) '$key=$value']
            .join('; '),
      );
    }
    if (body is Map<String, String>) {
      request.headers.set('content-type', 'application/x-www-form-urlencoded');
      request.write(Uri(queryParameters: body).query);
    } else if (body != null) {
      request.headers
        ..set('content-type', 'application/json')
        ..set('sec-fetch-site', 'same-origin');
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    for (final cookie in response.cookies) {
      _cookies[cookie.name] = cookie.value;
    }
    final text = await utf8.decodeStream(response);
    if (response.statusCode >= 400) {
      throw StateError('${response.statusCode} from ${address.path}');
    }
    final target = response.headers.value('location');
    return (target == null ? null : Uri.parse(target), text);
  }

  /// What the page of the account does behind its buttons.
  Future<Map<String, Object?>> _askAccount(
    String question, [
    Map<String, Object?> values = const {},
  ]) async {
    final (_, text) = await _ask('POST', _service.resolve('/graphql'), {
      'query': question,
      'variables': values,
    });
    final answer = jsonDecode(text) as Map<String, Object?>;
    if (answer['errors'] != null) throw StateError(text);
    return answer['data']! as Map<String, Object?>;
  }

  Future<Map<String, Object?>> _account() async =>
      (await _askAccount(
            '{viewer {... on User {id oauth2Sessions(first: 50, state: ACTIVE) '
            '{nodes {id scope}}}}}',
          ))['viewer']!
          as Map<String, Object?>;

  /// The sessions that have not ended, by the device each belongs to. Needs a
  /// [visit] before.
  Future<Map<String, String>> sessions() async {
    final list = (await _account())['oauth2Sessions']! as Map<String, Object?>;
    return {
      for (final node in list['nodes']! as List)
        if (RegExp(r'device:(\S+)').firstMatch('${(node as Map)['scope']}')
            case final device?)
          device[1]!: node['id'] as String,
    };
  }

  /// Signs a device out on the page of the account.
  Future<void> endSession(String deviceId) async => _askAccount(
    r'mutation($id: ID!) {endOauth2Session(input: {oauth2SessionId: $id}) '
    '{status}}',
    {'id': (await sessions())[deviceId]!},
  );

  /// Allows one new identity on the page of the account.
  Future<void> allowReset() async => _askAccount(
    r'mutation($id: ID!) {allowUserCrossSigningReset(input: {userId: $id}) '
    '{user {id}}}',
    {'id': (await _account())['id']},
  );

  void close() => _client.close(force: true);
}

/// Loads the encryption library outside of a built app, from [folder].
Future<void> loadEncryptionLibraryFrom(String folder) async {
  if (!vod.isInitialized()) await vod.init(libraryPath: folder);
}
