// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_vault/testing.dart';
import 'package:http/http.dart' as http;

import 'homeserver.dart';
import 'storage.dart';

/// Delivers the first message, but holds back the answer and all later news.
/// Further messages do not get out.
final class _LostAnswers extends http.BaseClient {
  final _inner = http.Client();
  final firstDelivered = Completer<void>();
  var _isHolding = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final never = Completer<http.StreamedResponse>().future;
    final isMessage = request.url.path.contains('/send/m.room.encrypted/');
    if (isMessage && _isHolding) return never;
    if (isMessage) _isHolding = true;
    final response = await _inner.send(request);
    if (isMessage) {
      if (response.statusCode != 200) throw StateError('not delivered');
      firstDelivered.complete();
    }
    final isSync = request.url.path.endsWith('/sync');
    return _isHolding && (isMessage || isSync) ? never : response;
  }
}

/// Signs in, writes two messages, adds a file and waits to be killed. The only line it may
/// print is the ID of the chat.
Future<void> main(List<String> args) async {
  final [root, folder, key, user, contact, first, second, third] = args;
  await loadLibrary(root: root);
  final storage = Storage(Directory(folder), await testKey(base64Decode(key)));
  final network = _LostAnswers();
  final MatrixAccount account = await storage.openAccount(
    httpClient: network,
    load: () => loadLibrary(root: root),
  );
  await account.signInAs(user);
  final chat = await account.createChat([contact]);
  final timeline = await account.openTimeline(chat);
  await timeline.send(first);
  await timeline.send(second);
  await timeline.attachments.send([
    NewAttachment(
      kind: AttachmentKind.file,
      name: '$third.txt',
      bytes: Stream.value(utf8.encode('$third in the file ' * 1000)),
    ),
  ]);
  await network.firstDelivered.future;
  stdout.writeln(chat);
}
