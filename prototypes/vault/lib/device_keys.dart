// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sodium/sodium_sumo.dart';

/// A place for random keys that the system releases, such as Keychain items
/// bound to the enrolled biometrics or Keystore keys.
abstract interface class DeviceKeyHolder {
  Future<void> store(String id, SecureKey key);

  /// The stored key, or null if there is none any more, for example because
  /// the enrolled biometrics changed. The caller disposes it.
  Future<SecureKey?> release(String id);

  /// Deletes every key except [id].
  Future<void> keepOnly(String id);
}

/// Keeps the keys in memory. It only shows how the slots behave; it says
/// nothing about Face ID, Touch ID or the Keychain.
class SimulatedDeviceKeyHolder implements DeviceKeyHolder {
  final keys = <String, SecureKey>{};

  @override
  Future<void> store(String id, SecureKey key) async => keys[id] = key.copy();

  @override
  Future<SecureKey?> release(String id) async => keys[id]?.copy();

  @override
  Future<void> keepOnly(String id) async =>
      keys.removeWhere((other, _) => other != id);
}
