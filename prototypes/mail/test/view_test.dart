// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mail_prototype/blocks.dart';
import 'package:mail_prototype/mail_reader.dart';
import 'package:mail_prototype/mail_view.dart';

import 'corpus/corpus.dart';
import 'corpus/hostile.dart';
import 'corpus/ordinary.dart';

/// Notes every attempt to open a connection through `dart:io`.
class _Recorder extends HttpOverrides {
  _Recorder(this.note);
  final void Function(String) note;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    note('HttpClient');
    return super.createHttpClient(context);
  }
}

final class _Sockets extends IOOverrides {
  _Sockets(this.note);
  final void Function(String) note;

  Never _refuse(String kind, Object? host, int port) {
    note('$kind $host:$port');
    throw const SocketException('blocked by the test');
  }

  @override
  Future<Socket> socketConnect(host, int port, {sourceAddress, int sourcePort = 0, Duration? timeout}) => _refuse('connect', host, port);

  @override
  Future<ConnectionTask<Socket>> socketStartConnect(host, int port, {sourceAddress, int sourcePort = 0}) => _refuse('start', host, port);
}

/// Overrides do not reach other isolates, so this runs on the parser isolate itself.
void Function() _watch(SendPort port, {bool connect = false}) => () {
      HttpOverrides.global = _Recorder(port.send);
      IOOverrides.global = _Sockets(port.send);
      if (!connect) return;
      HttpClient().close();
      try {
        unawaited(Socket.connect('tracker.example', 443));
      } on SocketException {
        // Expected: the recorder refuses.
      }
    };

/// All files that [start] imports, exports or includes, directly or not.
Map<String, String> _sources(Iterable<String> start) {
  final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map<String, dynamic>;
  final roots = {
    for (final p in (config['packages'] as List).cast<Map<String, dynamic>>())
      p['name'] as String: File('.dart_tool/package_config.json').absolute.uri.resolve('${p['rootUri']}/').resolve('${p['packageUri']}'),
  };
  final found = <String, String>{};
  void visit(Uri uri) {
    if (uri.isScheme('package')) {
      // The framework is not part of the parser; what mail_reader.dart takes from it is one annotation.
      if (uri.pathSegments.first == 'flutter') return;
      uri = roots[uri.pathSegments.first]!.resolve(uri.pathSegments.skip(1).join('/'));
    }
    if (uri.isScheme('dart') || found.containsKey('$uri')) return;
    final text = found['$uri'] = File.fromUri(uri).readAsStringSync();
    for (final directive in RegExp(r'^\s*(?:import|export|part)\s+(?!of\b)([^;]+);', multiLine: true).allMatches(text)) {
      for (final m in RegExp('''['"]([^'"]+)['"]''').allMatches(directive[1]!)) {
        visit(uri.resolve(m[1]!));
      }
    }
  }

  start.map(Uri.parse).forEach(visit);
  return found;
}

void main() {
  testWidgets('showing the whole corpus opens no connection and builds no input field', (tester) async {
    // Tall enough to build many lines; corpus_test.dart checks the text of all of them.
    tester.view.physicalSize = const Size(2400, 12000);
    addTearDown(tester.view.reset);
    final seen = <String>[], parser = <String>[];
    final port = ReceivePort();
    await tester.runAsync(() async => port.listen((m) => parser.add('$m')));
    await tester.runAsync(() => IOOverrides.runWithIOOverrides(
          () => HttpOverrides.runWithHttpOverrides(() async {
            for (final mail in [...hostile, ...ordinary]) {
              final rendered = await renderMail(mail.raw, limit: const Duration(seconds: 2), prepare: _watch(port.sendPort));
              await tester.pumpWidget(MaterialApp(home: Material(child: MailView(rendered, key: UniqueKey()))));
              await Future<void>.delayed(const Duration(milliseconds: 5));
              await tester.pump();
              expect(tester.takeException(), isNull, reason: mail.name);
              expect(find.byType(EditableText), findsNothing);
              expect(find.byType(Image), findsNothing);
              if (!mail.fallback) expect(find.textContaining(secret, findRichText: true), findsNothing, reason: mail.name);
            }
          }, _Recorder(seen.add)),
          _Sockets(seen.add),
        ));
    expect(seen, isEmpty);

    // Control: a connection from the parser isolate is noticed. Messages arrive
    // in order, so nothing from the corpus can still be under way after it.
    await tester.runAsync(() async {
      await renderMail(ordinary.first.raw, prepare: _watch(port.sendPort, connect: true));
      for (var i = 0; i < 500 && parser.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    port.close();
    expect(parser, ['HttpClient', 'connect tracker.example:443']);

    // Control: so is a widget that loads something.
    await tester.runAsync(() => HttpOverrides.runWithHttpOverrides(() async {
          await tester.pumpWidget(MaterialApp(home: Image.network(tracker, errorBuilder: (_, _, _) => const SizedBox())));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }, _Recorder(seen.add)));
    expect(seen, isNotEmpty);
  });

  test('nothing the parser is built from can open a connection', () {
    // Secure and raw sockets pass by the overrides above, so the sources of all packages are searched, too.
    final network = RegExp(r'\b(Raw\w*Socket|SecureSocket|Socket|HttpClient|WebSocket|InternetAddress)\b|\bProcess\.|dart:(ffi|html|js|js_interop)\b|package:(http|web)/');
    Iterable<String> found(String start) => _sources([start]).entries.where((e) => network.hasMatch(e.value.replaceAll(RegExp(r'^\s*//.*', multiLine: true), ''))).map((e) => e.key);
    expect(_sources(['package:mail_prototype/mail_reader.dart']).length, greaterThan(100));
    expect(found('package:mail_prototype/mail_reader.dart'), isEmpty);
    // Control: the entry point with the clients for IMAP and SMTP is noticed.
    expect(found('package:enough_mail/enough_mail.dart'), isNotEmpty);
  });

  test('the library does not import anything that can load or run content', () {
    final forbidden = RegExp(r'dart:io|dart:html|dart:ffi|package:http|webview|NetworkImage|Image\.network|url_launcher');
    for (final file in Directory('lib').listSync().whereType<File>().where((f) => !f.path.endsWith('main.dart'))) {
      expect(forbidden.hasMatch(file.readAsStringSync()), isFalse, reason: file.path);
    }
  });

  testWidgets('a picture with too many points is not decoded', (tester) async {
    final huge = Uint8List.fromList(png);
    ByteData.sublistView(huge)
      ..setUint32(16, 30000)
      ..setUint32(20, 30000);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(home: SafeImage(huge, alt: 'Picture')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
      expect(find.text('Picture'), findsOneWidget);
      await tester.pumpWidget(MaterialApp(home: SafeImage(png, key: UniqueKey())));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await tester.pump();
      expect(find.byType(RawImage), findsOneWidget);
    });
  });

  test('lines are small', () {
    final mail = readMail(mime('<p>${'word ' * 200000}</p><p>${'x' * 100000}</p>'));
    expect(mail.lines.map((l) => (l.block as TextBlock).spans.map((s) => s.text.length).fold(0, (a, b) => a + b)), everyElement(lessThanOrEqualTo(1200)));
    expect(RegExp('word').allMatches(plainText(mail.lines.map((l) => l.block))), hasLength(200000));
  });
}
