// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:matrix/matrix.dart';

/// Loads the encryption library where it is called. It has to be a static
/// function: every helper isolate loads it for itself.
typedef LoadLibrary = Future<void> Function();

/// Encrypts and opens files with the SDK's own functions, away from the
/// interface: 100 MB take about a tenth of a second each.
///
/// One after the other: the SDK takes and gives a file only as a whole, so it
/// is in memory about three times for a moment.
final class FileCrypto {
  FileCrypto(this._load);

  final LoadLibrary _load;
  Future<void> _turn = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() work) {
    final result = _turn.then((_) => work());
    _turn = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// With a new key each time, so that nobody can see that two files are the
  /// same.
  ///
  /// Takes the [pieces] of the file out of their list, so that they do not stay
  /// in memory meanwhile.
  Future<EncryptedFile> encrypt(List<Uint8List> pieces) {
    final load = _load;
    final sent = TransferableTypedData.fromList(pieces);
    pieces.clear();
    return _inTurn(() => _encrypt(load, sent));
  }

  /// Null if it is not the file that belongs to the [hash]. Takes the [pieces]
  /// as [encrypt] does.
  Future<Uint8List?> decrypt(
    List<Uint8List> pieces, {
    required String key,
    required String iv,
    required String hash,
  }) {
    final load = _load;
    final sent = TransferableTypedData.fromList(pieces);
    pieces.clear();
    return _inTurn(() => _decrypt(load, sent, key, iv, hash));
  }

  // Static, so that the closures for the helper isolate capture nothing else.
  static Future<EncryptedFile> _encrypt(
    LoadLibrary load,
    TransferableTypedData bytes,
  ) => Isolate.run(() async {
    await load();
    return encryptFile(bytes.materialize().asUint8List());
  });

  static Future<Uint8List?> _decrypt(
    LoadLibrary load,
    TransferableTypedData bytes,
    String key,
    String iv,
    String hash,
  ) => Isolate.run(() async {
    await load();
    final data = bytes.materialize().asUint8List();
    // The library takes these lengths only.
    if (_lengthOf(key) != 32 || _lengthOf(iv) != 16) return null;
    try {
      return await decryptFileImplementation(
        EncryptedFile(data: data, k: key, iv: iv, sha256: hash),
      );
    } on FormatException {
      return null;
    }
  });

  static int? _lengthOf(String text) {
    try {
      return base64.decode(base64.normalize(text)).length;
    } on FormatException {
      return null;
    }
  }
}

/// What the message says about an encrypted file, for those who may open it.
Map<String, Object?> describe(EncryptedFile file, Uri address) => {
  'url': '$address',
  'v': 'v2',
  'key': {
    'alg': 'A256CTR',
    'ext': true,
    'k': file.k,
    'key_ops': ['encrypt', 'decrypt'],
    'kty': 'oct',
  },
  'iv': file.iv,
  'hashes': {'sha256': file.sha256},
};
