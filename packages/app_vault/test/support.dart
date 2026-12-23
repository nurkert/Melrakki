// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_vault/app_vault.dart';
import 'package:sodium/sodium_sumo.dart';

/// Keeps keys in memory. Says nothing about a real Keychain.
class FakeDeviceKeyHolder implements DeviceKeyHolder {
  final keys = <String, SecureKey>{};
  String? failAfter;

  @override
  Future<void> store(String id, SecureKey key) async {
    keys[id] = key.copy();
    if (failAfter == 'store') throw StateError('interrupted');
  }

  @override
  Future<SecureKey?> release(String id) async => keys[id]?.copy();

  @override
  Future<void> keepOnly(String? id) async {
    if (failAfter == 'write') throw StateError('interrupted');
    keys.removeWhere((other, _) => other != id);
  }
}
