// SPDX-License-Identifier: AGPL-3.0-or-later

/// Allows a vault with nothing but the recovery slot. For unsigned CI builds,
/// which cannot use the Keychain:
/// `--dart-define=VAULT_RECOVERY_ONLY=true`.
const recoveryOnlyVaults = bool.fromEnvironment('VAULT_RECOVERY_ONLY');

/// Stops the compiler when a release build sets the flag: the division by zero
/// is evaluated while compiling.
const recoveryOnlyIsRefusedInRelease =
    1 ~/
    (recoveryOnlyVaults && bool.fromEnvironment('dart.vm.product') ? 0 : 1);
