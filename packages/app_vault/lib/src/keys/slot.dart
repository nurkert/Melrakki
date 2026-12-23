// SPDX-License-Identifier: AGPL-3.0-or-later

/// The independent ways to open the vault.
enum Slot { device, passphrase, recovery }

enum SlotFailure {
  /// This way in was never set up here.
  missing,

  /// The content was changed or cut off.
  damaged,

  /// The secret is wrong, or the content was changed. Authenticated
  /// encryption cannot tell these apart, and nobody needs to know.
  rejected,

  /// The system did not release the key: cancelled, or biometrics changed.
  unavailable,
}

/// A slot did not open. Contains no secret, so it may be reported.
final class SlotNotOpened implements Exception {
  const SlotNotOpened(this.slot, this.failure);

  final Slot slot;
  final SlotFailure failure;

  @override
  String toString() => 'SlotNotOpened(${slot.name}, ${failure.name})';
}

/// The cost of Argon2id.
///
/// The limits also apply to values read from storage: a changed slot must
/// neither weaken the derivation nor exhaust the memory.
final class PassphraseCost {
  const PassphraseCost(this.operations, this.memoryBytes);

  static const _mebibyte = 1024 * 1024;

  /// 0.57 s on an M1 Max, see docs/prototypes/02-key-slots.md.
  static const standard = PassphraseCost(4, 256 * _mebibyte);
  static const minimum = PassphraseCost(3, 64 * _mebibyte);
  static const maximum = PassphraseCost(16, 1024 * _mebibyte);

  final int operations;
  final int memoryBytes;

  bool get isAllowed =>
      operations >= minimum.operations &&
      operations <= maximum.operations &&
      memoryBytes >= minimum.memoryBytes &&
      memoryBytes <= maximum.memoryBytes;
}
