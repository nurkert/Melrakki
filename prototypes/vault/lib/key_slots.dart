// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';

import 'device_keys.dart';

enum Slot { device, passphrase, recovery }

/// The slot is missing, damaged, or was opened with the wrong secret. The
/// last two cannot be told apart, and callers do not need to.
class SlotNotOpened implements Exception {
  const SlotNotOpened(this.slot, this.reason);
  final Slot slot;
  final String reason;
  @override
  String toString() => 'SlotNotOpened(${slot.name}): $reason';
}

/// Cost of Argon2id. The limits also apply to values read from a file: a
/// changed file must neither weaken the derivation nor exhaust the memory.
class PassphraseCost {
  const PassphraseCost(this.operations, this.memoryBytes);

  static const standard = PassphraseCost(4, 256 * _mebibyte);
  static const _minimum = PassphraseCost(3, 64 * _mebibyte);
  static const _maximum = PassphraseCost(16, 1024 * _mebibyte);
  static const _mebibyte = 1024 * 1024;

  final int operations;
  final int memoryBytes;

  bool get isAllowed =>
      operations >= _minimum.operations &&
      operations <= _maximum.operations &&
      memoryBytes >= _minimum.memoryBytes &&
      memoryBytes <= _maximum.memoryBytes;
}

/// The vault key, wrapped once per slot. Every slot is a file of its own, so
/// damage or an interrupted write can never reach another slot.
///
/// File: one line of JSON, a nonce, and the vault key encrypted with
/// `crypto_aead_xchacha20poly1305_ietf_encrypt`. The JSON line is the
/// additional data, so a change to any byte of the file is detected.
class KeySlots {
  KeySlots(this.sodium, this.directory);

  final SodiumSumo sodium;
  final Directory directory;

  Aead get _aead => sodium.crypto.aeadXChaCha20Poly1305IETF;

  SecureKey createVaultKey() => sodium.secureRandom(32);

  bool has(Slot slot) => _file(slot).existsSync();

  /// Wraps [vaultKey] with a new random key and hands that to [holder].
  ///
  /// The old key is deleted only after the new slot file is in place, so an
  /// interruption at any point leaves a slot that opens.
  Future<void> writeDeviceSlot(
    SecureKey vaultKey,
    DeviceKeyHolder holder,
  ) async {
    final id = base64.encode(sodium.randombytes.buf(16));
    final key = _aead.keygen();
    try {
      await holder.store(id, key);
      await _write(Slot.device, {'keyId': id}, vaultKey, key);
      await holder.keepOnly(id);
    } finally {
      key.dispose();
    }
  }

  Future<SecureKey> openDeviceSlot(DeviceKeyHolder holder) async {
    final content = await _read(Slot.device);
    final key = await holder.release('${content.header['keyId']}');
    if (key == null) {
      throw const SlotNotOpened(Slot.device, 'no key from the device');
    }
    try {
      return _unwrap(Slot.device, content, key);
    } finally {
      key.dispose();
    }
  }

  Future<void> writePassphraseSlot(
    SecureKey vaultKey,
    String passphrase, {
    PassphraseCost cost = PassphraseCost.standard,
  }) async {
    if (!cost.isAllowed) throw ArgumentError('cost out of bounds');
    final salt = sodium.randombytes.buf(sodium.crypto.pwhash.saltBytes);
    final key = await _derive(passphrase, salt, cost);
    try {
      await _write(
        Slot.passphrase,
        {
          'salt': base64.encode(salt),
          'operations': cost.operations,
          'memoryBytes': cost.memoryBytes,
        },
        vaultKey,
        key,
      );
    } finally {
      key.dispose();
    }
  }

  Future<SecureKey> openPassphraseSlot(String passphrase) async {
    final content = await _read(Slot.passphrase);
    final Uint8List salt;
    final PassphraseCost cost;
    try {
      salt = base64.decode(content.header['salt'] as String);
      cost = PassphraseCost(
        content.header['operations'] as int,
        content.header['memoryBytes'] as int,
      );
    } on Object {
      throw const SlotNotOpened(Slot.passphrase, 'damaged');
    }
    if (!cost.isAllowed || salt.length != sodium.crypto.pwhash.saltBytes) {
      throw const SlotNotOpened(Slot.passphrase, 'damaged');
    }
    final key = await _derive(passphrase, salt, cost);
    try {
      return _unwrap(Slot.passphrase, content, key);
    } finally {
      key.dispose();
    }
  }

  /// A new random recovery key in groups for writing down. Show it and have it
  /// confirmed before [writeRecoverySlot] replaces the old one.
  String createRecoveryKey() {
    final key = _aead.keygen();
    try {
      final hex = key.runUnlockedSync(
        (bytes) =>
            [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join(),
      );
      return RegExp('.{4}').allMatches(hex).map((m) => m[0]).join(' ');
    } finally {
      key.dispose();
    }
  }

  Future<void> writeRecoverySlot(SecureKey vaultKey, String recoveryKey) async {
    final key = _parseRecoveryKey(recoveryKey);
    try {
      await _write(Slot.recovery, {}, vaultKey, key);
    } finally {
      key.dispose();
    }
  }

  Future<SecureKey> openRecoverySlot(String recoveryKey) async {
    final key = _parseRecoveryKey(recoveryKey);
    try {
      return _unwrap(Slot.recovery, await _read(Slot.recovery), key);
    } finally {
      key.dispose();
    }
  }

  SecureKey _parseRecoveryKey(String text) {
    final hex = text.replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
      throw const SlotNotOpened(Slot.recovery, 'not a recovery key');
    }
    return sodium.secureCopy(
      Uint8List.fromList([
        for (var i = 0; i < 64; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]),
    );
  }

  /// Deletes the slot and what an interrupted write may have left of it.
  Future<void> remove(Slot slot) async {
    for (final file in [_temporary(slot), _file(slot)]) {
      if (file.existsSync()) await file.delete();
    }
  }

  File _file(Slot slot) => File('${directory.path}/${slot.name}.slot');
  File _temporary(Slot slot) => File('${_file(slot).path}.new');

  /// Argon2id on another isolate, because it takes most of a second.
  Future<SecureKey> _derive(
    String passphrase,
    Uint8List salt,
    PassphraseCost cost,
  ) {
    final password = passphrase.toCharArray();
    final sodium = this.sodium;
    return sodium.runIsolated(
      (_, _) => sodium.crypto.pwhash(
        outLen: 32,
        password: password,
        salt: salt,
        opsLimit: cost.operations,
        memLimit: cost.memoryBytes,
        alg: CryptoPwhashAlgorithm.argon2id13,
      ),
    );
  }

  /// Writes to a temporary file and renames it, so the slot file holds either
  /// the old or the new content, whenever the process ends.
  Future<void> _write(
    Slot slot,
    Map<String, Object> parameters,
    SecureKey vaultKey,
    SecureKey wrappingKey,
  ) async {
    final header = utf8.encode(
      '${jsonEncode({'format': 1, 'slot': slot.name, ...parameters})}\n',
    );
    final nonce = sodium.randombytes.buf(_aead.nonceBytes);
    final wrapped = vaultKey.runUnlockedSync(
      (bytes) => _aead.encrypt(
        message: bytes,
        nonce: nonce,
        key: wrappingKey,
        additionalData: header,
      ),
    );
    final temporary = _temporary(slot);
    await temporary.writeAsBytes([
      ...header,
      ...nonce,
      ...wrapped,
    ], flush: true);
    await temporary.rename(_file(slot).path);
  }

  Future<_SlotContent> _read(Slot slot) async {
    try {
      final bytes = await _file(slot).readAsBytes();
      final split = bytes.indexOf(0x0a) + 1;
      final headerBytes = Uint8List.sublistView(bytes, 0, split);
      final header =
          jsonDecode(utf8.decode(headerBytes)) as Map<String, dynamic>;
      if (header['format'] != 1 || header['slot'] != slot.name) {
        throw const FormatException();
      }
      return _SlotContent(
        header,
        headerBytes,
        Uint8List.sublistView(bytes, split, split + _aead.nonceBytes),
        Uint8List.sublistView(bytes, split + _aead.nonceBytes),
      );
    } on PathNotFoundException {
      throw SlotNotOpened(slot, 'not set up');
    } on Object {
      throw SlotNotOpened(slot, 'damaged');
    }
  }

  SecureKey _unwrap(Slot slot, _SlotContent content, SecureKey wrappingKey) {
    final Uint8List bytes;
    try {
      bytes = _aead.decrypt(
        cipherText: content.wrapped,
        nonce: content.nonce,
        key: wrappingKey,
        additionalData: content.headerBytes,
      );
    } on Object {
      throw SlotNotOpened(slot, 'wrong secret or damaged');
    }
    final vaultKey = sodium.secureCopy(bytes);
    bytes.fillRange(0, bytes.length, 0);
    return vaultKey;
  }
}

class _SlotContent {
  const _SlotContent(this.header, this.headerBytes, this.nonce, this.wrapped);
  final Map<String, dynamic> header;
  final Uint8List headerBytes;
  final Uint8List nonce;
  final Uint8List wrapped;
}
