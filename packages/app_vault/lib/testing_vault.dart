// SPDX-License-Identifier: AGPL-3.0-or-later

/// A real vault for the tests of other packages, which may not use libsodium
/// themselves. The app must not import this: the passphrase is cheap to guess.
library;

import 'dart:io';

import 'package:sodium/sodium_sumo.dart';

import 'app_vault.dart';

/// Without [deviceKeys] it is like Linux or a Mac build without a signature.
Future<Vault> testVault(
  Directory directory, {
  TestDeviceKeys? deviceKeys,
  DateTime Function()? now,
}) async => Vault(
  sodium: await SodiumSumoInit.init(),
  directory: directory,
  slots: FileSlotStore(directory),
  deviceKeys: deviceKeys,
  cost: PassphraseCost.minimum,
  now: now ?? DateTime.now,
);

/// Stands for a key store with biometrics, in memory.
class TestDeviceKeys implements DeviceKeyHolder {
  final _keys = <String, SecureKey>{};

  /// As if the person cancelled or the device had no biometrics.
  bool refuses = false;

  @override
  Future<void> store(String id, SecureKey key) async =>
      refuses ? throw StateError('refused') : _keys[id] = key.copy();

  @override
  Future<SecureKey?> release(String id) async =>
      refuses ? null : _keys[id]?.copy();

  @override
  Future<void> keepOnly(String? id) async =>
      _keys.removeWhere((other, _) => other != id);
}
