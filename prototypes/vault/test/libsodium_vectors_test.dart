// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Known answers, so that a wrong binding or build is noticed.
import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';
import 'package:test/test.dart';

String hex(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

Uint8List range(int first, int count) =>
    Uint8List.fromList(List.generate(count, (i) => first + i));

void main() {
  late final SodiumSumo sodium;
  setUpAll(() async => sodium = await SodiumSumoInit.init());

  test('XChaCha20-Poly1305 matches draft-irtf-cfrg-xchacha-03, A.3.1', () {
    final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
    final additionalData = Uint8List.fromList([
      ...range(0x50, 4),
      ...range(0xc0, 8),
    ]);
    final key = sodium.secureCopy(range(0x80, 32));
    final message = utf8.encode(
      "Ladies and Gentlemen of the class of '99: If I could offer you only "
      'one tip for the future, sunscreen would be it.',
    );
    final encrypted = aead.encrypt(
      message: message,
      nonce: range(0x40, 24),
      key: key,
      additionalData: additionalData,
    );
    expect(hex(encrypted.sublist(0, 16)), 'bd6d179d3e83d43b9576579493c0e939');
    expect(
      hex(encrypted.sublist(message.length)),
      'c0875924c1c7987947deafd8780acf49',
    );
  });

  test('Argon2id matches the reference implementation', () {
    // argon2-cffi 25.1.0, which bundles the reference C code:
    // hash_secret_raw(b'correct horse', bytes(range(16)), 4, 262144, 1, 32,
    //                 Type.ID)
    final key = sodium.crypto.pwhash(
      outLen: 32,
      password: 'correct horse'.toCharArray(),
      salt: range(0, 16),
      opsLimit: 4,
      memLimit: 256 * 1024 * 1024,
      alg: CryptoPwhashAlgorithm.argon2id13,
    );
    expect(
      hex(key.extractBytes()),
      '4860bf22ee3f4550a81b7ba9306fde9813d42bff675f728c882edef5144abe44',
    );
  });
}
