// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

final class InsecureAddress implements Exception {
  const InsecureAddress();
}

/// Sends nothing without TLS, wherever the address comes from.
final class SecureHttpClient extends http.BaseClient {
  SecureHttpClient({http.Client? inner, this.allowLoopback = false})
    : _inner =
          inner ??
          IOClient(
            HttpClient()..connectionTimeout = const Duration(seconds: 15),
          );

  final http.Client _inner;

  /// Plain HTTP to this computer, for test servers.
  final bool allowLoopback;

  bool accepts(Uri url) =>
      url.isScheme('https') ||
      allowLoopback &&
          url.isScheme('http') &&
          {'127.0.0.1', '::1', 'localhost'}.contains(url.host);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!accepts(request.url)) throw const InsecureAddress();
    // The inner client would follow a redirect to plain HTTP.
    request.followRedirects = false;
    return _inner.send(request);
  }

  /// A GET without credentials that follows redirects, each one checked.
  Future<http.Response> getFollowing(Uri url) async {
    for (var hops = 0; ; hops++) {
      final response = await get(url);
      final target = response.headers['location'];
      if (!response.isRedirect || target == null || hops == 5) return response;
      url = url.resolve(target);
    }
  }

  @override
  void close() => _inner.close();
}
