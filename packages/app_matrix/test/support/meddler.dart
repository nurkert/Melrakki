// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart';

typedef Passing = ({String method, String path, Object? body});
typedef Reply = (int status, Object body);

/// Stands between the app and a real server: the server that lies, or the line
/// that breaks.
final class Meddler extends BaseClient {
  final _real = Client();

  /// What went through, without `/_matrix/client/v3`.
  final passed = <Passing>[];

  /// Answers in place of the server.
  Reply? Function(Passing request)? answer;

  /// Changes what the server said.
  Object? Function(Passing request, Object? json)? change;

  /// Keeps an answer of the server back for as long as this takes.
  Future<void>? Function(Passing request)? holds;

  /// Ends the connection before or after the server did it. A question for the
  /// password is not yet that.
  bool Function(Passing request) cutsBefore = (_) => false;
  bool Function(Passing request) cutsAfter = (_) => false;
  var isCut = false;

  Iterable<Passing> writes(String part) =>
      passed.where((p) => p.method != 'GET' && p.path.contains(part));

  @override
  Future<StreamedResponse> send(BaseRequest request) async {
    final body = request is Request ? request.body : '';
    final Passing passing = (
      method: request.method,
      path: Uri.decodeComponent(
        request.url.path.replaceFirst('/_matrix/client/v3', ''),
      ),
      body: body.isEmpty ? null : jsonDecode(body),
    );
    if (isCut || cutsBefore(passing)) {
      isCut = true;
      throw const SocketException('cut');
    }
    if (answer?.call(passing) case final reply?) {
      return _respond(request, reply.$1, utf8.encode(jsonEncode(reply.$2)));
    }
    passed.add(passing);
    final response = await _real.send(request);
    final bytes = await response.stream.toBytes();
    await holds?.call(passing);
    if (isCut || response.statusCode != 401 && cutsAfter(passing)) {
      isCut = true;
      throw const SocketException('cut');
    }
    final change = this.change;
    return change == null || bytes.isEmpty
        ? _respond(request, response.statusCode, bytes)
        : _respond(
            request,
            response.statusCode,
            utf8.encode(
              jsonEncode(change(passing, jsonDecode(utf8.decode(bytes)))),
            ),
          );
  }

  static StreamedResponse _respond(
    BaseRequest request,
    int status,
    List<int> bytes,
  ) => StreamedResponse(ByteStream.fromBytes(bytes), status, request: request);

  /// The app closes it with an account, tests use it for the next one.
  @override
  void close() {}
}
