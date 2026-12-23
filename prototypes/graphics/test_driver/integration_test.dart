// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

/// Writes screenshots and measurements to build/results/.
Future<void> main() => integrationDriver(
  timeout: const Duration(minutes: 15),
  writeResponseOnFailure: true,
  responseDataCallback: (data) async {
    final out = Directory('build/results')..createSync(recursive: true);
    final results = <String, Object?>{};
    for (final MapEntry(:key, :value) in (data ?? {}).entries) {
      if (value is String && key.endsWith('.png')) {
        File('${out.path}/$key').writeAsBytesSync(base64Decode(value));
      } else {
        results[key] = value;
      }
    }
    final name = Platform.environment['RESULT'] ?? 'result';
    const json = JsonEncoder.withIndent('  ');
    File('${out.path}/$name.json').writeAsStringSync(json.convert(results));
    stdout.writeln(json.convert(results));
  },
);
