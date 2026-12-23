// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sodium/sodium_sumo.dart';

/// Keeps random keys that the system releases after Face ID, Touch ID or
/// strong biometrics.
abstract interface class DeviceKeyHolder {
  Future<void> store(String id, SecureKey key);

  /// The stored key, or null if it is gone or was not released, for example
  /// because the enrolled biometrics changed. The caller disposes it.
  Future<SecureKey?> release(String id);

  /// Deletes every key except [id]. Null deletes all.
  Future<void> keepOnly(String? id);
}
