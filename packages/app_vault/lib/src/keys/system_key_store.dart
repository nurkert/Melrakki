// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'device_key_holder.dart';
import 'slot.dart';
import 'slot_store.dart';

/// The key store of the system: Keychain or Android Keystore. Entries stay on
/// this device and are never synced.
abstract interface class SystemKeyStore {
  Future<Set<String>> names();
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);

  /// Deletes every entry that is not guarded, even if none can be read.
  Future<void> deleteAll();

  /// Stores [value] so that only the strong biometrics enrolled now release it.
  Future<void> writeGuarded(String name, String value);

  /// Asks for biometrics. Null if the entry is gone or was not released.
  Future<String?> readGuarded(String name);

  Future<void> deleteGuarded(String name);
}

/// Keeps slots in the key store of the system.
///
/// An entry there cannot be replaced safely in place. Each content therefore
/// gets a new number. The lowest number counts, so the old content is valid
/// until its deletion, which is the last step.
final class SystemSlotStore implements SlotStore {
  const SystemSlotStore(this._store);

  final SystemKeyStore _store;

  @override
  Future<Uint8List?> read(Slot slot) async {
    final numbers = await _numbers(slot);
    if (numbers.isEmpty) return null;
    final value = await _store.read(_name(slot, numbers.first));
    return value == null ? null : base64.decode(value);
  }

  @override
  Future<void> write(Slot slot, Uint8List content) async {
    final numbers = await _numbers(slot);
    // Left by an interrupted replacement. It would count once the old content
    // is deleted, so it goes first.
    for (final number in numbers.skip(1)) {
      await _store.delete(_name(slot, number));
    }
    final old = numbers.firstOrNull;
    final name = _name(slot, (old ?? 0) + 1);
    final value = base64.encode(content);
    await _store.write(name, value);
    if (await _store.read(name) != value) {
      throw StateError('the key store did not keep the entry');
    }
    if (old != null) await _store.delete(_name(slot, old));
  }

  /// If the entries cannot even be listed, for example because their key is
  /// lost, all of them go. Otherwise nobody could ever erase the vault and
  /// set up a new one. Guarded entries nobody remembers then stay behind; they
  /// open nothing.
  @override
  Future<void> delete(Slot slot) async {
    final List<int> numbers;
    try {
      numbers = await _numbers(slot);
    } on Exception {
      return _store.deleteAll();
    }
    for (final number in numbers.reversed) {
      await _store.delete(_name(slot, number));
    }
  }

  static String _name(Slot slot, int number) => '${slot.name}.$number';

  Future<List<int>> _numbers(Slot slot) async {
    final prefix = '${slot.name}.';
    return [
      for (final name in await _store.names())
        if (name.startsWith(prefix)) int.parse(name.substring(prefix.length)),
    ]..sort();
  }
}

/// Keeps the device key in the key store of the system, behind biometrics.
///
/// Guarded entries cannot be listed without a prompt. An unguarded entry with
/// the same name, written first and deleted last, remembers each of them.
final class SystemDeviceKeys implements DeviceKeyHolder {
  const SystemDeviceKeys(this._sodium, this._store);

  static const _prefix = 'device.';

  final SodiumSumo _sodium;
  final SystemKeyStore _store;

  @override
  Future<void> store(String id, SecureKey key) async {
    await _store.write('$_prefix$id', '');
    await _store.writeGuarded(
      '$_prefix$id',
      key.runUnlockedSync(base64.encode),
    );
  }

  @override
  Future<SecureKey?> release(String id) async {
    final value = await _store.readGuarded('$_prefix$id');
    if (value == null) return null;
    final bytes = base64.decode(value);
    final key = _sodium.secureCopy(bytes);
    bytes.fillRange(0, bytes.length, 0);
    return key;
  }

  @override
  Future<void> keepOnly(String? id) async {
    for (final name in await _store.names()) {
      if (!name.startsWith(_prefix) || name == '$_prefix$id') continue;
      await _store.deleteGuarded(name);
      await _store.delete(name);
    }
  }
}
