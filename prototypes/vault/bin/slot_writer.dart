// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Rewrites the recovery slot without pause until the parent kills it. Prints
// every new recovery key before it writes the slot.
// Usage: slot_writer.dart <directory> <recovery key>
import 'dart:io';

import 'package:sodium/sodium_sumo.dart';
import 'package:vault_prototype/key_slots.dart';

Future<void> main(List<String> arguments) async {
  final slots = KeySlots(await SodiumSumoInit.init(), Directory(arguments[0]));
  final vaultKey = await slots.openRecoverySlot(arguments[1]);
  while (true) {
    final recoveryKey = slots.createRecoveryKey();
    stdout.writeln(recoveryKey);
    await stdout.flush();
    await slots.writeRecoverySlot(vaultKey, recoveryKey);
  }
}
