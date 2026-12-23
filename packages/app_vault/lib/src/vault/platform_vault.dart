// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sodium/sodium_sumo.dart';

import '../keys/keychain_access.dart';
import '../keys/plugin_key_store.dart';
import '../keys/slot_store.dart';
import '../keys/system_key_store.dart';
import 'vault.dart';

/// The vault in [directory] with the slots this system offers: on Apple and
/// Android a device slot, and the passphrase slot in the system's key store.
/// On Linux, on Windows and in a Mac build without access to the Keychain the
/// passphrase slot is a file and there is no device slot.
Future<Vault> platformVault(
  Directory directory,
  BiometricPromptText prompt, {
  @visibleForTesting bool? hasKeyStore,
}) async {
  final sodium = await SodiumSumoInit.init();
  final files = FileSlotStore(directory);
  hasKeyStore ??= Platform.isAndroid || mayUseKeychain();
  if (!hasKeyStore) {
    return Vault(sodium: sodium, directory: directory, slots: files);
  }
  final system = PluginKeyStore(prompt);
  return Vault(
    sodium: sodium,
    directory: directory,
    slots: SplitSlotStore(files: files, system: SystemSlotStore(system)),
    deviceKeys: SystemDeviceKeys(sodium, system),
  );
}
