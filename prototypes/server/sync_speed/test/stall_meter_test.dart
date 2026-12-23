// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:sync_speed/stall_meter.dart';
import 'package:test/test.dart';

void main() {
  test('sees a blocked isolate, and only that', () async {
    final meter = StallMeter()..start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    sleep(const Duration(milliseconds: 80));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    meter.stop();
    expect(meter.longest.inMilliseconds, inInclusiveRange(80, 200));
    expect(
      meter.stalls.where((stall) => stall.length.inMilliseconds >= 80),
      hasLength(1),
    );
  });
}
