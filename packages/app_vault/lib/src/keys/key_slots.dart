// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'device_key_holder.dart';
import 'recovery_key.dart';
import 'slot.dart';
import 'slot_store.dart';

/// The vault key, wrapped once per slot.
///
/// Content of a slot: one line of JSON, a nonce, and the vault key encrypted
/// with libsodium's XChaCha20-Poly1305. The JSON line is the additional data,
/// so a change to any byte is detected.
final class KeySlots {
  KeySlots(this._sodium, this._store);

  static const _format = 1;
  static const _vaultKeyBytes = 32;

  final SodiumSumo _sodium;
  final SlotStore _store;

  Aead get _aead => _sodium.crypto.aeadXChaCha20Poly1305IETF;

  SecureKey createVaultKey() => _sodium.secureRandom(_vaultKeyBytes);

  Future<bool> has(Slot slot) async => await _store.read(slot) != null;

  Future<void> remove(Slot slot) => _store.delete(slot);

  /// Wraps [vaultKey] with a new random key that [holder] keeps.
  ///
  /// The new key replaces the old one only after the system has released it
  /// once, and the old one is deleted last. An interruption at any point
  /// leaves a slot that opens. [vaultKey] is not used after the first wait,
  /// because the prompt of the system can stay open for long.
  Future<void> writeDeviceSlot(
    SecureKey vaultKey,
    DeviceKeyHolder holder,
  ) async {
    final id = base64Url.encode(_sodium.randombytes.buf(16));
    final key = _aead.keygen();
    try {
      final content = _wrap(Slot.device, {'keyId': id}, vaultKey, key);
      await holder.store(id, key);
      final released = await holder.release(id);
      final opens = released == key;
      released?.dispose();
      if (!opens) {
        // The new key stays behind. It opens nothing, and the next
        // replacement deletes it.
        throw const SlotNotOpened(Slot.device, SlotFailure.unavailable);
      }
      await _store.write(Slot.device, content);
      await holder.keepOnly(id);
    } finally {
      key.dispose();
    }
  }

  Future<SecureKey> openDeviceSlot(DeviceKeyHolder holder) async {
    final content = await _read(Slot.device);
    final id = content.header['keyId'];
    if (id is! String) {
      throw const SlotNotOpened(Slot.device, SlotFailure.damaged);
    }
    final key = await holder.release(id);
    if (key == null) {
      throw const SlotNotOpened(Slot.device, SlotFailure.unavailable);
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
    final salt = _sodium.randombytes.buf(_sodium.crypto.pwhash.saltBytes);
    final key = await _derive(passphrase, salt, cost);
    try {
      await _store.write(
        Slot.passphrase,
        _wrap(
          Slot.passphrase,
          {
            'salt': base64.encode(salt),
            'operations': cost.operations,
            'memoryBytes': cost.memoryBytes,
          },
          vaultKey,
          key,
        ),
      );
    } finally {
      key.dispose();
    }
  }

  Future<SecureKey> openPassphraseSlot(String passphrase) async {
    const damaged = SlotNotOpened(Slot.passphrase, SlotFailure.damaged);
    final content = await _read(Slot.passphrase);
    final (salt, cost) = switch (content.header) {
      {
        'salt': final String salt,
        'operations': final int operations,
        'memoryBytes': final int memoryBytes,
      } =>
        (_tryBase64(salt), PassphraseCost(operations, memoryBytes)),
      _ => throw damaged,
    };
    if (salt == null ||
        salt.length != _sodium.crypto.pwhash.saltBytes ||
        !cost.isAllowed) {
      throw damaged;
    }
    final key = await _derive(passphrase, salt, cost);
    try {
      return _unwrap(Slot.passphrase, content, key);
    } finally {
      key.dispose();
    }
  }

  /// A new random recovery key in written form. Show it and have it confirmed
  /// before [writeRecoverySlot] replaces the old one.
  String createRecoveryKey() {
    final key = _aead.keygen();
    try {
      return key.runUnlockedSync(RecoveryKeyText.encode);
    } finally {
      key.dispose();
    }
  }

  Future<void> writeRecoverySlot(SecureKey vaultKey, String recoveryKey) async {
    final key = _parseRecoveryKey(recoveryKey);
    try {
      await _store.write(
        Slot.recovery,
        _wrap(Slot.recovery, const {}, vaultKey, key),
      );
    } finally {
      key.dispose();
    }
  }

  Future<SecureKey> openRecoverySlot(String recoveryKey) async {
    final content = await _read(Slot.recovery);
    final key = _parseRecoveryKey(recoveryKey);
    try {
      return _unwrap(Slot.recovery, content, key);
    } finally {
      key.dispose();
    }
  }

  SecureKey _parseRecoveryKey(String text) {
    final bytes = RecoveryKeyText.tryDecode(text);
    if (bytes == null) {
      throw const SlotNotOpened(Slot.recovery, SlotFailure.rejected);
    }
    return _moveToSecureMemory(bytes);
  }

  SecureKey _moveToSecureMemory(Uint8List bytes) {
    final key = _sodium.secureCopy(bytes);
    bytes.fillRange(0, bytes.length, 0);
    return key;
  }

  /// Argon2id on another isolate, because it takes about half a second.
  Future<SecureKey> _derive(
    String passphrase,
    Uint8List salt,
    PassphraseCost cost,
  ) {
    // The same letter can be typed as different characters: "ü" is one or two.
    final password = unorm.nfkc(passphrase);
    final sodium = _sodium;
    return sodium.runIsolated(
      (_, _) => sodium.crypto.pwhash.callStr(
        outLen: _vaultKeyBytes,
        password: password,
        salt: salt,
        opsLimit: cost.operations,
        memLimit: cost.memoryBytes,
        alg: CryptoPwhashAlgorithm.argon2id13,
      ),
    );
  }

  Uint8List _wrap(
    Slot slot,
    Map<String, Object> parameters,
    SecureKey vaultKey,
    SecureKey wrappingKey,
  ) {
    final header = utf8.encode(
      '${jsonEncode({'format': _format, 'slot': slot.name, ...parameters})}\n',
    );
    final nonce = _sodium.randombytes.buf(_aead.nonceBytes);
    final wrapped = vaultKey.runUnlockedSync(
      (bytes) => _aead.encrypt(
        message: bytes,
        nonce: nonce,
        key: wrappingKey,
        additionalData: header,
      ),
    );
    return (BytesBuilder(copy: false)
          ..add(header)
          ..add(nonce)
          ..add(wrapped))
        .takeBytes();
  }

  Future<_SlotContent> _read(Slot slot) async {
    final bytes = await _store.read(slot);
    if (bytes == null) throw SlotNotOpened(slot, SlotFailure.missing);
    final split = bytes.indexOf(0x0a) + 1;
    final header = _tryHeader(Uint8List.sublistView(bytes, 0, split));
    final wrappedAt = split + _aead.nonceBytes;
    if (header == null ||
        header['format'] != _format ||
        header['slot'] != slot.name ||
        bytes.length != wrappedAt + _vaultKeyBytes + _aead.aBytes) {
      throw SlotNotOpened(slot, SlotFailure.damaged);
    }
    return _SlotContent(
      header,
      Uint8List.sublistView(bytes, 0, split),
      Uint8List.sublistView(bytes, split, wrappedAt),
      Uint8List.sublistView(bytes, wrappedAt),
    );
  }

  SecureKey _unwrap(Slot slot, _SlotContent content, SecureKey wrappingKey) {
    try {
      return _moveToSecureMemory(
        _aead.decrypt(
          cipherText: content.wrapped,
          nonce: content.nonce,
          key: wrappingKey,
          additionalData: content.headerBytes,
        ),
      );
    } on SodiumException {
      throw SlotNotOpened(slot, SlotFailure.rejected);
    }
  }
}

Uint8List? _tryBase64(String text) {
  try {
    return base64.decode(text);
  } on FormatException {
    return null;
  }
}

Map<String, dynamic>? _tryHeader(Uint8List bytes) {
  try {
    final value = jsonDecode(utf8.decode(bytes));
    return value is Map<String, dynamic> ? value : null;
  } on FormatException {
    return null;
  }
}

final class _SlotContent {
  const _SlotContent(this.header, this.headerBytes, this.nonce, this.wrapped);

  final Map<String, dynamic> header;
  final Uint8List headerBytes;
  final Uint8List nonce;
  final Uint8List wrapped;
}
