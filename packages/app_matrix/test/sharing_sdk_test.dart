// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';

import 'support/sharing.dart';
import 'support/storage.dart';

const _text = 'Grüße aus Köln – „später“ 🦊';

/// What the secret storage of the SDK does with our content.
void main() {
  setUpAll(loadLibrary);
  final key = Uint8List.fromList(List.generate(32, (i) => i));

  Future<String> through(String text) async =>
      SSSS.decryptAes(await SSSS.encryptAes(text, key, 'a'), key, 'a');

  test('the SDK breaks everything but ASCII', () async {
    // If this fails after an update of the SDK, the fault is repaired there.
    final broken = await through(_text);
    expect(broken, isNot(_text));
    expect(broken, latin1.decode(utf8.encode(_text)));
  });

  test('a packed state survives it, filled up to 4 KiB', () async {
    final state = const SharedState(
      records: {
        '!a:example.org': SharedRecord('!a:example.org', Stamp(5, 'A'), {
          'text': _text,
        }),
      },
    );
    final packed = packState(state);
    expect(packed.codeUnits.every((unit) => unit < 128), isTrue);
    expect(base64.decode(packed).length, 4096);
    expect(utf8.encode(fill(state)).length, 4096);
    for (final given in [
      await through(packed),
      await through(fill(state)),
      fill(state), // from an SDK without the fault
    ]) {
      final opened = unpackState(given);
      expect(opened.records.values.single.value, {'text': _text});
      expect(opened.unknown, isEmpty);
    }
  });

  test('an entry opens only under its own type and unchanged', () async {
    final sealed = await SSSS.encryptAes('text', key, 'a');
    await expectLater(SSSS.decryptAes(sealed, key, 'b'), throwsException);
    final bytes = base64.decode(sealed.ciphertext)..first ^= 1;
    final changed = EncryptedContent(
      iv: sealed.iv,
      ciphertext: base64.encode(bytes),
      mac: sealed.mac,
    );
    await expectLater(SSSS.decryptAes(changed, key, 'a'), throwsException);
  });

  test('only our reader refuses an entry with a changed IV', () async {
    const state = SharedState(
      records: {
        '!a:example.org': SharedRecord('!a:example.org', Stamp(5, 'A'), {
          'text': _text,
        }),
      },
    );
    for (final text in [packState(state), fill(state)]) {
      final sealed = await SSSS.encryptAes(text, key, 'a');
      for (var bit = 0; bit < 128; bit++) {
        final iv = base64.decode(sealed.iv)..[bit ~/ 8] ^= 1 << bit % 8;
        // The check value of the SDK covers the ciphertext alone. If this fails
        // after an update, it covers the IV too.
        final opened = await SSSS.decryptAes(
          EncryptedContent(
            iv: base64.encode(iv),
            ciphertext: sealed.ciphertext,
            mac: sealed.mac,
          ),
          key,
          'a',
        );
        expect(opened, isNot(text), reason: 'bit $bit');
        expect(
          () => unpackState(opened),
          throwsFormatException,
          reason: 'bit $bit',
        );
      }
    }
  });
}
