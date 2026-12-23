// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:matrix/encryption.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Counts how often the SDK defect of database_race_test.dart loses a message
/// in ordinary use. Off by default: TRUST_RESTARTS sets the number of restarts.
void main() {
  final restarts = int.parse(Platform.environment['TRUST_RESTARTS'] ?? '0');

  test(
    'messages lost in $restarts restarts of the unmodified client',
    () async {
      await initCrypto();
      final alice = await TestDevice.login(await register('alice'), Kind.stock);
      final bob = await TestDevice.login(await register('bob'), Kind.stock);
      addTearDown(alice.close);
      addTearDown(bob.close);
      await alice.client.initCryptoIdentity();
      await bob.client.initCryptoIdentity();
      final room = await createSharedRoom(alice.client, bob.client);

      var lost = 0;
      for (var i = 0; i < restarts; i++) {
        await alice.restartUnread();
        final synced = <String>{};
        final arrivals = alice.client.onTimelineEvent.stream.listen(
          (event) => synced.add(event.eventId),
        );
        final id = await bob.client.getRoomById(room)!.sendTextEvent('$i');
        Future<bool> isShown() async =>
            (await alice.events(room)).any((e) => e.eventId == id);
        // The interface opens the chat while the message arrives.
        await waitFor('message $i in sync', () async {
          await isShown();
          return synced.contains(id) ? true : null;
        });
        await arrivals.cancel();
        if (!await isShown()) lost++;
      }
      // The number is the result; it depends on the machine.
      // ignore: avoid_print
      print('Lost $lost messages in $restarts restarts');
      if (Platform.environment['TRUST_PATCHED'] == '1') expect(lost, 0);
    },
    skip: restarts == 0 ? 'set TRUST_RESTARTS' : false,
    timeout: Timeout.none,
  );
}
