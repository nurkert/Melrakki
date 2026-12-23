// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Compares the first sync with and without encryption. Every run is a new
// process with a new device and a new database; the variants alternate, so
// that a busy machine or server hits both.
// Usage: dart run bin/sync_comparison.dart [rooms] [messages per room] [runs]
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:vault_prototype/child_process.dart';

const password = 'invented-password';
final connection = http.Client();

Future<Map<String, dynamic>> call(
  String method,
  String path, {
  String? token,
  Object body = const <String, Object>{},
}) async {
  final request =
      http.Request(method, Uri.parse('$homeserver/_matrix/client/v3/$path'))
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode(body);
  if (token != null) request.headers['authorization'] = 'Bearer $token';
  final response = await http.Response.fromStream(
    await connection.send(request),
  );
  if (response.statusCode != 200) {
    throw StateError('$path: ${response.statusCode} ${response.body}');
  }
  return jsonDecode(response.body) as Map<String, dynamic>;
}

Future<Map<String, dynamic>> login(String user) => call(
  'POST',
  'login',
  body: {
    'type': 'm.login.password',
    'identifier': {'type': 'm.id.user', 'user': user},
    'password': password,
  },
);

/// Creates an account in [rooms] rooms with 5 members each.
Future<String> seed(int rooms, int messages) async {
  final id = DateTime.now().millisecondsSinceEpoch;
  final tokens = <String>[];
  final names = [for (var i = 0; i < 5; i++) 'member$i-$id'];
  for (final name in names) {
    await registerUser(name, password);
    tokens.add((await login(name))['access_token'] as String);
  }
  var next = 0;
  Future<void> worker() async {
    while (next < rooms) {
      final n = next++;
      final room = await call(
        'POST',
        'createRoom',
        token: tokens[0],
        body: {
          'name': 'Room $n',
          'invite': [for (final name in names.skip(1)) '@$name:vault.test'],
          'preset': 'trusted_private_chat',
        },
      );
      final roomId = Uri.encodeComponent(room['room_id'] as String);
      for (final token in tokens.skip(1)) {
        await call('POST', 'join/$roomId', token: token);
      }
      for (var m = 0; m < messages; m++) {
        await call(
          'PUT',
          'rooms/$roomId/send/m.room.message/$n-$m',
          token: tokens[m % tokens.length],
          body: {
            'msgtype': 'm.text',
            'body': 'Invented message $m in room $n. ' * (1 + m % 5),
          },
        );
      }
    }
  }

  await Future.wait([for (var i = 0; i < 4; i++) worker()]);
  return names[0];
}

double median(List<double> values) {
  final sorted = [...values]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}

Future<void> main(List<String> arguments) async {
  final numbers = arguments.map(int.parse).toList();
  final rooms = numbers.isNotEmpty ? numbers[0] : 200;
  final messages = numbers.length > 1 ? numbers[1] : 30;
  final runs = numbers.length > 2 ? numbers[2] : 15;
  final user = await seed(rooms, messages);
  print('seeded $rooms rooms with $messages messages each');

  final results = {
    for (final variant in ['plain', 'encrypted'])
      variant: {'totalMs': <double>[], 'processingMs': <double>[]},
  };
  // The first pair warms up the server's caches and is not counted.
  for (var run = -1; run < runs; run++) {
    final order = run.isEven ? ['plain', 'encrypted'] : ['encrypted', 'plain'];
    for (final variant in order) {
      final directory = Directory.systemTemp.createTempSync('vault-sync-');
      final session = await login(user);
      final result = await runPrototype(
        'sync',
        {
          'directory': directory.path,
          'key': variant == 'plain'
              ? null
              : base64.encode(List.generate(32, (i) => i)),
          'journalMode': 'WAL',
          'token': session['access_token'],
          'device': session['device_id'],
          'user': session['user_id'],
        },
        databases: ['sync'],
      );
      if (result['rooms'] != rooms) throw StateError('incomplete: $result');
      if (run >= 0) {
        for (final MapEntry(:key, :value) in results[variant]!.entries) {
          value.add((result[key] as num).toDouble());
        }
      }
      directory.deleteSync(recursive: true);
    }
  }
  for (final measure in ['totalMs', 'processingMs']) {
    final plain = results['plain']![measure]!;
    final encrypted = results['encrypted']![measure]!;
    String describe(List<double> v) {
      final sorted = [...v]..sort();
      return '${median(v).toStringAsFixed(0)} '
          '(${sorted.first.toStringAsFixed(0)}–${sorted.last.toStringAsFixed(0)})';
    }

    final overhead = (median(encrypted) / median(plain) - 1) * 100;
    print(
      '$measure, median (range) of $runs: plain ${describe(plain)}, '
      'encrypted ${describe(encrypted)}, ${overhead.toStringAsFixed(1)} %',
    );
  }
  connection.close();
}
