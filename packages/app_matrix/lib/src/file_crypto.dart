// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:matrix/matrix.dart';

/// Loads the encryption library where it is called. It has to be a static
/// function: every helper isolate loads it for itself.
typedef LoadLibrary = Future<void> Function();

/// Encrypts and opens files with the SDK's own functions, in helper isolates.
///
/// The SDK takes and gives a file only as a whole, and its library copies it
/// three more times: 100 MB need 400 MB for a tenth of a second. So the pieces
/// go to the helper one after the other, never together through the interface,
/// and only one helper works at a time.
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
  Future<EncryptedFile> encrypt(Stream<Uint8List> pieces, int size) =>
      _run(pieces, size, encryptFile);

  /// Null if it is not the file that belongs to the [hash]. The [size] is only
  /// expected.
  Future<Uint8List?> decrypt(
    Stream<Uint8List> pieces,
    int size, {
    required String key,
    required String iv,
    required String hash,
  }) => _run(pieces, size, _opener(key, iv, hash));

  // Static, so that the function for the helper holds nothing else.
  static Future<Uint8List?> Function(Uint8List) _opener(
    String key,
    String iv,
    String hash,
  ) => (data) async {
    // The library takes these lengths only.
    if (_lengthOf(key) != 32 || _lengthOf(iv) != 16) return null;
    try {
      return await decryptFileImplementation(
        EncryptedFile(data: data, k: key, iv: iv, sha256: hash),
      );
    } on FormatException {
      return null;
    }
  };

  static int? _lengthOf(String text) {
    try {
      return base64.decode(base64.normalize(text)).length;
    } on FormatException {
      return null;
    }
  }

  Future<R> _run<R>(
    Stream<Uint8List> pieces,
    int size,
    Future<R> Function(Uint8List data) work,
  ) async {
    final port = ReceivePort();
    final answers = StreamIterator<Object?>(port);
    // Whatever goes wrong there comes as another answer than expected.
    Future<T> next<T>() async =>
        await answers.moveNext() && answers.current is T
        ? answers.current as T
        : throw StateError('The helper has ended');
    final helper = await Isolate.spawn(
      _help<R>,
      (port.sendPort, _load, size, work),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    try {
      final input = await next<SendPort>();
      await pieces.forEach(input.send);
      final (result,) = await _inTurn(() {
        input.send(null);
        return next<(R,)>();
      });
      return result;
    } finally {
      helper.kill();
      port.close();
    }
  }

  static Future<void> _help<R>(
    (SendPort, LoadLibrary, int, Future<R> Function(Uint8List)) job,
  ) async {
    final (answer, load, size, work) = job;
    final input = ReceivePort();
    answer.send(input.sendPort);
    var data = Uint8List(size);
    var length = 0;
    await for (final piece in input.cast<Uint8List?>()) {
      if (piece == null) break;
      final end = length + piece.length;
      if (end > data.length) {
        data = Uint8List(max(end, 2 * data.length))..setAll(0, data);
      }
      data.setAll(length, piece);
      length = end;
    }
    await load();
    final result = await work(
      length == data.length ? data : Uint8List.sublistView(data, 0, length),
    );
    Isolate.exit(answer, (result,));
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
