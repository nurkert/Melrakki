// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sync_speed/clients.dart';
import 'package:test/test.dart';

void main() {
  test('the slim filter does not leave out read receipts', () {
    // It is used once. What it leaves out never comes later, because an
    // incremental sync delivers only receipts that changed.
    final room = slimFilter.toJson()['room']! as Map<String, Object?>;
    expect(room, isNot(contains('ephemeral')));
    expect(room, contains('timeline'));
  });
}
