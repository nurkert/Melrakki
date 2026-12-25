// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../keys/attempt_limiter.dart';
import '../keys/device_key_holder.dart';
import '../keys/key_slots.dart';
import '../keys/new_recovery_key.dart';
import '../keys/slot.dart';
import '../keys/slot_store.dart';
import 'backup_exclusion.dart';
import 'vault_claim.dart';
import 'vault_session.dart';

/// Too many wrong passphrases. Another try is possible after [wait].
final class TooManyAttempts implements Exception {
  const TooManyAttempts(this.wait);

  final Duration wait;

  @override
  String toString() => 'TooManyAttempts(${wait.inSeconds} s)';
}

/// The vault on this device: creating, opening and erasing it.
///
/// A file beside the directory marks a vault that is being created or erased.
/// While it exists there is no vault, only remains to clean up. Deleting it is
/// the last step of both, so an interruption leaves no half-finished vault.
///
/// Use one object per directory: it keeps creating, erasing and cleaning up
/// from running into each other. Other processes are kept out from the first
/// use on: every way in throws [VaultInUse] while another one has the vault.
final class Vault {
  Vault({
    required this._sodium,
    required this.directory,
    required SlotStore slots,
    this.deviceKeys,
    this.cost = PassphraseCost.standard,
    DateTime Function()? now,
  }) : _allSlots = slots,
       _claim = VaultClaim(File('${directory.path}.lock')),
       _limiter = AttemptLimiter(directory, now: now);

  final Directory directory;

  /// Null where the system cannot release a key by strong biometrics. The
  /// passphrase is mandatory there.
  final DeviceKeyHolder? deviceKeys;

  final PassphraseCost cost;
  final SodiumSumo _sodium;
  final SlotStore _allSlots;
  final VaultClaim _claim;
  final AttemptLimiter _limiter;
  VaultSession? _session;
  Future<void> _turn = Future.value();

  /// Replaced when the vault is erased, so that nothing started before can
  /// write a slot or open the vault afterwards.
  late RevocableSlotStore _store = RevocableSlotStore(_allSlots);
  late KeySlots _slots = KeySlots(_sodium, _store);

  File get _unfinished => File('${directory.path}.unfinished');

  /// Whether there is a vault to open. Also cleans up after an interrupted
  /// creation or erasure, and waits for one that is running.
  Future<bool> isCreated() => _inTurn(_isCreated);

  Future<bool> _isCreated() async {
    if (await _unfinished.exists()) {
      try {
        await _erase();
      } on Exception {
        // The mark is still there: tried again next time and by [create].
      }
      return false;
    }
    return directory.exists();
  }

  /// The ways in that are set up here. Asks for nothing and opens nothing.
  Future<Set<Slot>> waysIn() => _inTurn(
    () async => {
      for (final slot in Slot.values)
        if ((slot != Slot.device || deviceKeys != null) &&
            await _slots.has(slot))
          slot,
    },
  );

  /// How long [unlockWithPassphrase] still refuses, also after a restart.
  Future<Duration> passphraseWait() => _limiter.remaining;

  /// For [create] and [VaultSession.replaceRecoveryKey]. Nothing is stored.
  NewRecoveryKey newRecoveryKey() => NewRecoveryKey(_slots.createRecoveryKey());

  /// Creates the vault and leaves it open.
  ///
  /// It needs a [passphrase], a device slot, or both. With [deviceSlot] the
  /// system asks for biometrics. If it cannot store the key or does not
  /// release it, this throws, there is no vault, and a passphrase is needed.
  ///
  /// [fill] stores what the vault must never be without in its main database.
  /// It runs before any key is stored. If it fails or is interrupted, there is
  /// no vault.
  Future<VaultSession> create({
    required ConfirmedRecoveryKey recoveryKey,
    String? passphrase,
    bool deviceSlot = false,
    Future<void> Function(Database main)? fill,
  }) async {
    if (passphrase == null && !deviceSlot) {
      throw ArgumentError('needs a passphrase or a device slot');
    }
    if (deviceSlot && deviceKeys == null) {
      throw ArgumentError('no device slot on this system');
    }
    return _inTurn(() => _create(recoveryKey, passphrase, deviceSlot, fill));
  }

  Future<VaultSession> _create(
    ConfirmedRecoveryKey recoveryKey,
    String? passphrase,
    bool deviceSlot,
    Future<void> Function(Database main)? fill,
  ) async {
    if (await _isCreated()) throw StateError('there is a vault already');
    // Entries in the system's key store can outlive the files of the app.
    await _erase();
    await _unfinished.create(recursive: true);
    final key = _slots.createVaultKey();
    final session = _open(key);
    try {
      await directory.create();
      excludeFromBackup(directory);
      // Fails here, before any key is stored, if SQLite cannot encrypt.
      final main = await session.openDatabase(VaultSession.mainDatabase);
      await fill?.call(main);
      // Into the file itself, so that it is not lost with the log beside it.
      final [log] = await main.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (log['busy'] != 0) throw StateError('the log was not written back');
      await _slots.writeRecoverySlot(key, recoveryKey.text);
      if (passphrase != null) await session.changePassphrase(passphrase);
      if (deviceSlot) await session.renewDeviceSlot();
      await _unfinished.delete();
      return session;
    } catch (_) {
      try {
        await _erase();
      } on Exception {
        // The mark is still there: [isCreated] tries again.
      }
      rethrow;
    }
  }

  /// Asks for biometrics. [SlotFailure.unavailable] means cancelled, or that
  /// the enrolled biometrics changed. Then another way in opens the vault, and
  /// [VaultSession.renewDeviceSlot] creates the slot again.
  Future<VaultSession> unlockWithDevice() => _unlock(Slot.device, () {
    final holder = deviceKeys;
    if (holder == null) {
      throw const SlotNotOpened(Slot.device, SlotFailure.missing);
    }
    return _slots.openDeviceSlot(holder);
  });

  /// Throws [TooManyAttempts] after repeated failures.
  Future<VaultSession> unlockWithPassphrase(String passphrase) =>
      _unlock(Slot.passphrase, () async {
        final wait = await _limiter.remaining;
        if (wait > Duration.zero) throw TooManyAttempts(wait);
        // Counted before the try, so ending the app in between gains nothing.
        await _limiter.recordFailure();
        return _slots.openPassphraseSlot(passphrase);
      });

  Future<VaultSession> unlockWithRecoveryKey(String recoveryKey) =>
      _unlock(Slot.recovery, () => _slots.openRecoverySlot(recoveryKey));

  /// Destroys the key slots first, then everything else. Tries every step even
  /// if one fails, and throws the first failure at the end.
  Future<void> erase() => _inTurn(_erase);

  Future<void> _erase() async {
    final before = _store;
    _store = RevocableSlotStore(_allSlots);
    _slots = KeySlots(_sodium, _store);
    (Object, StackTrace)? failure;
    for (final step in [
      () => _unfinished.create(recursive: true),
      before.revoke,
      for (final slot in Slot.values) () => _slots.remove(slot),
      () async => deviceKeys?.keepOnly(null),
      () async => _session?.lock(),
      () async {
        if (await directory.exists()) await directory.delete(recursive: true);
      },
    ]) {
      try {
        await step();
      } on Exception catch (error, trace) {
        failure ??= (error, trace);
      }
    }
    if (failure case (final error, final trace)) {
      Error.throwWithStackTrace(error, trace);
    }
    await _unfinished.delete();
  }

  Future<VaultSession> _unlock(
    Slot slot,
    Future<SecureKey> Function() open,
  ) async {
    final missing = SlotNotOpened(slot, SlotFailure.missing);
    final store = _store;
    if (!await isCreated()) throw missing;
    final key = await open();
    try {
      await _limiter.reset();
    } on FileSystemException {
      // The secret was right. At worst the next typing error waits longer.
    }
    if (_store != store) {
      key.dispose();
      throw missing; // Erased meanwhile.
    }
    return _open(key);
  }

  /// Lets another process use the vault. The end of this one does the same.
  Future<void> release() => _inTurn(() async {
    await _session?.lock();
    await _claim.release();
  });

  /// Runs [task] when the tasks before it are done and the vault is claimed.
  Future<T> _inTurn<T>(Future<T> Function() task) {
    final result = _turn.then((_) => _claim.take()).then((_) => task());
    _turn = result.then((_) {}, onError: (_) {});
    return result;
  }

  VaultSession _open(SecureKey key) {
    if (_session?.isLocked == false) {
      key.dispose();
      throw StateError('the vault is open already');
    }
    return _session = VaultSession(
      directory: directory,
      key: key,
      slots: _slots,
      deviceKeys: deviceKeys,
      cost: cost,
    );
  }
}
