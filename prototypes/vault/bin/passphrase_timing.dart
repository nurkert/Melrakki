// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures how long opening the passphrase slot takes, from reading the file
// to the vault key, for several costs of Argon2id.
import 'dart:io';

import 'package:sodium/sodium_sumo.dart';
import 'package:vault_prototype/key_slots.dart';

const runs = 15;
const passphrase = 'invented passphrase';

Future<void> main() async {
  final sodium = await SodiumSumoInit.init();
  print('libsodium ${sodium.version}');
  final directory = Directory.systemTemp.createTempSync('vault-timing-');
  final slots = KeySlots(sodium, directory);
  final vaultKey = slots.createVaultKey();
  for (final mebibytes in [64, 128, 256]) {
    for (final operations in [3, 4, 5, 6]) {
      final cost = PassphraseCost(operations, mebibytes * 1024 * 1024);
      await slots.writePassphraseSlot(vaultKey, passphrase, cost: cost);
      final times = <int>[];
      for (var run = 0; run < runs; run++) {
        final watch = Stopwatch()..start();
        final opened = await slots.openPassphraseSlot(passphrase);
        times.add(watch.elapsedMilliseconds);
        if (opened != vaultKey) throw StateError('wrong key');
      }
      times.sort();
      print(
        '$mebibytes MiB, $operations passes: median ${times[runs ~/ 2]} ms '
        '(${times.first}–${times.last})',
      );
    }
  }
  directory.deleteSync(recursive: true);
}
