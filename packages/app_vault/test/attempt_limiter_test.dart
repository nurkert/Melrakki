// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late DateTime now;
  AttemptLimiter limiter() => AttemptLimiter(directory, now: () => now);

  setUp(() {
    directory = Directory.systemTemp.createTempSync('attempts-');
    now = DateTime.utc(2030);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  test(
    'four typing mistakes are free, then the wait grows to 15 minutes',
    () async {
      final waits = <int>[];
      for (var i = 0; i < 11; i++) {
        await limiter().recordFailure();
        waits.add((await limiter().remaining).inSeconds);
      }
      expect(waits, [0, 0, 0, 0, 5, 30, 60, 300, 900, 900, 900]);
    },
  );

  test('the wait passes, and success resets it', () async {
    for (var i = 0; i < 6; i++) {
      await limiter().recordFailure();
    }
    now = now.add(const Duration(seconds: 10));
    expect(await limiter().remaining, const Duration(seconds: 20));
    now = now.add(const Duration(seconds: 20));
    expect(await limiter().remaining, Duration.zero);
    await limiter().reset();
    await limiter().reset();
    await limiter().recordFailure();
    expect(await limiter().remaining, Duration.zero);
  });

  test('setting the clock back does not shorten the wait', () async {
    for (var i = 0; i < 6; i++) {
      await limiter().recordFailure();
    }
    now = now.subtract(const Duration(days: 400));
    expect(await limiter().remaining, const Duration(seconds: 30));
  });

  test('a damaged file does not lock the user out', () async {
    for (final content in [
      '',
      '[]',
      '{"count":"x"}',
      '{"count":-3,"last":"2030-01-01"}',
      '{"count":9,"last":"never"}',
    ]) {
      File('${directory.path}/attempts.json').writeAsStringSync(content);
      expect(await limiter().remaining, Duration.zero, reason: content);
    }
  });
}
