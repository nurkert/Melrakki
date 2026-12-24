// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'browser_trips.dart';

/// The browser of the person and an address on this computer (RFC 8252, 7.3),
/// for Linux and Windows. It listens only while a trip lasts, and nothing from
/// the network can reach it.
final class LoopbackGate implements BrowserGate {
  LoopbackGate(this._openLink);

  static const _path = '/signed-in';

  final Future<bool> Function(Uri page) _openLink;
  late bool Function(Uri answer) _onAnswer;
  HttpServer? _listener;

  /// Counts, so that a listener that opens after its end closes at once.
  var _closes = 0;

  @override
  bool get answersAfterRestart => false;

  @override
  void connect({
    required bool Function(Uri answer) onAnswer,
    required void Function() onClosed,
  }) => _onAnswer = onAnswer;

  @override
  Future<Uri> prepare(ReturnPage texts) async {
    final closing = close();
    final before = _closes;
    await closing;
    final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_closes != before) {
      await listener.close();
      throw const HttpException('nobody waits any more');
    }
    listener
      ..serverHeader = null
      ..idleTimeout = const Duration(seconds: 5)
      ..listen(
        (request) => unawaited(_answer(request, listener, texts)),
        onError: (_) {},
      );
    _listener = listener;
    return Uri(
      scheme: 'http',
      host: listener.address.address,
      port: listener.port,
      path: _path,
    );
  }

  @override
  Future<bool> open(Uri page) => _openLink(page);

  @override
  Future<void> close() async {
    _closes++;
    final listener = _listener;
    _listener = null;
    // A page that is being sent still arrives.
    await listener?.close();
  }

  Future<void> _answer(
    HttpRequest request,
    HttpServer listener,
    ReturnPage texts,
  ) async {
    final response = request.response;
    try {
      final isRight =
          request.method == 'GET' &&
          request.uri.path == _path &&
          // Another name for this computer would be a page that wants in.
          request.headers.value(HttpHeaders.hostHeader) ==
              '${listener.address.address}:${listener.port}' &&
          _onAnswer(request.requestedUri);
      response
        ..statusCode = isRight ? HttpStatus.ok : HttpStatus.notFound
        ..headers.contentType = ContentType.html
        ..headers.set('cache-control', 'no-store')
        ..headers.set('referrer-policy', 'no-referrer')
        ..headers.set('x-content-type-options', 'nosniff')
        ..headers.set(
          'content-security-policy',
          "default-src 'none'; style-src 'unsafe-inline'; "
              "frame-ancestors 'none'; base-uri 'none'",
        )
        ..persistentConnection = false
        ..write(_page(texts.title, isRight ? texts.done : texts.wrong));
      await response.close();
    } catch (_) {
      // The browser has gone away.
    }
  }

  /// Without scripts, pictures or the name of the server.
  static String _page(String title, String text) {
    const escape = HtmlEscape();
    return '<!doctype html><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width">'
        '<meta name="color-scheme" content="light dark">'
        '<title>${escape.convert(title)}</title>'
        '<style>body{font:18px/1.5 system-ui,sans-serif;max-width:26em;'
        'margin:20vh auto;padding:0 1.5em;text-align:center}</style>'
        '<h1>${escape.convert(title)}</h1><p>${escape.convert(text)}</p>';
  }
}
