// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Changes a vault and kills itself at a given step. Started by
// vault_kill_test.dart as: vault_child.dart <directory> <task> <step>
import 'dart:async';
import 'dart:io';

import 'package:app_vault/src/keys/new_recovery_key.dart';
import 'package:app_vault/src/keys/slot.dart';
import 'package:app_vault/src/keys/slot_store.dart';
import 'package:app_vault/src/keys/system_key_store.dart';
import 'package:app_vault/src/vault/vault.dart';
import 'package:app_vault/src/vault/vault_session.dart';
import 'package:sodium/sodium_sumo.dart';

import 'file_key_store.dart';

const oldPassphrase = 'invented old passphrase';
const newPassphrase = 'invented new passphrase';
const marker = 'invented-marker-9K4T';
final oldRecoveryKey = List.filled(13, '0000').join('-');
final newRecoveryKey = '${List.filled(12, 'ZZZZ').join('-')}-ZZZG';

ConfirmedRecoveryKey confirmed(String text) =>
    NewRecoveryKey(text).confirm(text)!;

FileKeyStore keyStoreIn(Directory root, [Step? step]) =>
    FileKeyStore(Directory('${root.path}/keychain'), step: step ?? () async {});

/// The vault as on Apple and Android, with files instead of the key store.
Vault vaultIn(SodiumSumo sodium, Directory root, [Step? step]) {
  final directory = Directory('${root.path}/vault');
  final system = keyStoreIn(root, step);
  final files = FileSlotStore(directory);
  return Vault(
    sodium: sodium,
    directory: directory,
    slots: SplitSlotStore(
      files: step == null ? files : SteppedSlotStore(files, step),
      system: SystemSlotStore(system),
    ),
    deviceKeys: SystemDeviceKeys(sodium, system),
    cost: PassphraseCost.minimum,
  );
}

/// What lies in [root], without the empty file that claims the vault.
List<String> remains(Directory root) => [
  for (final entry in root.listSync())
    if (!entry.path.endsWith('vault.lock')) entry.path,
];

Future<VaultSession> createIn(Vault vault, [Step? step]) => vault.create(
  recoveryKey: confirmed(oldRecoveryKey),
  passphrase: oldPassphrase,
  deviceSlot: true,
  fill: (main) async {
    await step?.call();
    await main.execute('CREATE TABLE filled (kind TEXT NOT NULL)');
    await step?.call();
    await main.insert('filled', {'kind': 'invented'});
    await step?.call();
  },
);

Future<void> main(List<String> arguments) async {
  final [path, task, last] = arguments;
  var steps = int.parse(last);
  Future<void> step() async {
    if (steps-- > 0) return;
    Process.killPid(pid, ProcessSignal.sigkill);
    await Completer<void>().future;
  }

  final vault = vaultIn(await SodiumSumoInit.init(), Directory(path), step);
  if (task == 'create') {
    await createIn(vault, step);
  } else if (task == 'hold') {
    await vault.isCreated();
    stdout.writeln('holding');
    await stdout.flush();
    await stdin.drain<void>(); // Until it is killed.
  } else if (task == 'erase') {
    await vault.erase();
  } else {
    final session = await vault.unlockWithRecoveryKey(oldRecoveryKey);
    switch (task) {
      case 'passphrase':
        await session.changePassphrase(newPassphrase);
      case 'recovery':
        await session.replaceRecoveryKey(confirmed(newRecoveryKey));
      case 'device':
        await session.renewDeviceSlot();
      case 'write':
        final db = await session.openDatabase(VaultSession.mainDatabase);
        await db.execute('CREATE TABLE IF NOT EXISTS notes (text TEXT)');
        await db.transaction((change) async {
          for (var i = 0; i < 2000; i++) {
            await change.insert('notes', {'text': '$marker $i'});
          }
        });
        steps = 0;
        await step();
    }
  }
  exit(0);
}
