// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Prototype 2. The device slot uses a simulated key holder.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';
import 'package:test/test.dart';
import 'package:vault_prototype/device_keys.dart';
import 'package:vault_prototype/key_slots.dart';

/// The cheapest cost the code accepts, to keep repeated tests short.
const cheap = PassphraseCost(3, 64 * 1024 * 1024);
const passphrase = 'invented passphrase with ümlaut';

void main() {
  late final SodiumSumo sodium;
  late Directory directory;
  late SimulatedDeviceKeyHolder holder;
  late KeySlots slots;
  late SecureKey vaultKey;
  late String recoveryKey;

  setUpAll(() async => sodium = await SodiumSumoInit.init());

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('vault-slots-');
    holder = SimulatedDeviceKeyHolder();
    slots = KeySlots(sodium, directory);
    vaultKey = slots.createVaultKey();
    recoveryKey = slots.createRecoveryKey();
    await slots.writeDeviceSlot(vaultKey, holder);
    await slots.writePassphraseSlot(vaultKey, passphrase, cost: cheap);
    await slots.writeRecoverySlot(vaultKey, recoveryKey);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Future<SecureKey> open(Slot slot) => switch (slot) {
    Slot.device => slots.openDeviceSlot(holder),
    Slot.passphrase => slots.openPassphraseSlot(passphrase),
    Slot.recovery => slots.openRecoverySlot(recoveryKey),
  };
  Matcher failsToOpen(Slot slot) =>
      throwsA(isA<SlotNotOpened>().having((e) => e.slot, 'slot', slot));
  File file(Slot slot) => File('${directory.path}/${slot.name}.slot');

  test('the vault key is random and has 256 bits', () {
    expect(vaultKey.length, 32);
    expect(slots.createVaultKey() == vaultKey, isFalse);
  });

  for (final slot in Slot.values) {
    final others = Slot.values.where((s) => s != slot);

    test('${slot.name} opens alone, without the other files', () async {
      for (final other in others) {
        await slots.remove(other);
      }
      expect(await open(slot) == vaultKey, isTrue);
    });

    test('removing ${slot.name} leaves the others working', () async {
      // Left by an interrupted write; it must not outlive the slot.
      final leftover = file(slot).copySync('${file(slot).path}.new');
      await slots.remove(slot);
      expect(leftover.existsSync(), isFalse);
      await expectLater(open(slot), failsToOpen(slot));
      for (final other in others) {
        expect(await open(other) == vaultKey, isTrue);
      }
    });

    test('every changed byte of ${slot.name} is detected', () async {
      final original = file(slot).readAsBytesSync();
      for (var i = 0; i < original.length; i++) {
        // All eight bits where opening is fast, one where it needs Argon2id.
        final bits = slot == Slot.passphrase
            ? [i % 8]
            : List.generate(8, (b) => b);
        for (final bit in bits) {
          final changed = Uint8List.fromList(original);
          changed[i] ^= 1 << bit;
          file(slot).writeAsBytesSync(changed);
          await expectLater(
            open(slot),
            failsToOpen(slot),
            reason: 'byte $i, bit $bit',
          );
        }
      }
      for (final other in others) {
        expect(await open(other) == vaultKey, isTrue);
      }
      print('${slot.name}: ${original.length} bytes');
    });

    test('every truncation of ${slot.name} is detected', () async {
      final original = file(slot).readAsBytesSync();
      final step = slot == Slot.passphrase ? 7 : 1;
      for (var length = 0; length < original.length; length += step) {
        file(slot).writeAsBytesSync(original.sublist(0, length));
        await expectLater(open(slot), failsToOpen(slot));
      }
    });
  }

  // The tests above would pass without the additional data too, because most
  // changes to the header already break parsing or lead to another key.
  group('the header is authenticated', () {
    /// The key that wraps the vault key in [slot], found without the library.
    SecureKey wrappingKey(Slot slot, Map<String, dynamic> header) =>
        switch (slot) {
          Slot.device => holder.keys[header['keyId']]!.copy(),
          Slot.passphrase => sodium.crypto.pwhash(
            outLen: 32,
            password: passphrase.toCharArray(),
            salt: base64.decode(header['salt'] as String),
            opsLimit: header['operations'] as int,
            memLimit: header['memoryBytes'] as int,
            alg: CryptoPwhashAlgorithm.argon2id13,
          ),
          Slot.recovery => sodium.secureCopy(
            Uint8List.fromList([
              for (final byte in RegExp(
                '..',
              ).allMatches(recoveryKey.replaceAll(' ', '')))
                int.parse(byte[0]!, radix: 16),
            ]),
          ),
        };

    for (final slot in Slot.values) {
      test('${slot.name}: the AEAD refuses a changed header', () {
        final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
        final bytes = file(slot).readAsBytesSync();
        final split = bytes.indexOf(0x0a) + 1;
        final header = bytes.sublist(0, split);
        final key = wrappingKey(
          slot,
          jsonDecode(utf8.decode(header)) as Map<String, dynamic>,
        );
        addTearDown(key.dispose);
        Uint8List decrypt(Uint8List header) => aead.decrypt(
          cipherText: bytes.sublist(split + aead.nonceBytes),
          nonce: bytes.sublist(split, split + aead.nonceBytes),
          key: key,
          additionalData: header,
        );

        expect(decrypt(header), vaultKey.extractBytes());
        for (var i = 0; i < header.length; i++) {
          final changed = Uint8List.fromList(header)..[i] ^= 1;
          expect(
            () => decrypt(changed),
            throwsA(isA<SodiumException>()),
            reason: 'byte $i',
          );
        }
        expect(
          () => decrypt(Uint8List(0)),
          throwsA(isA<SodiumException>()),
          reason: 'no header',
        );
      });

      test(
        '${slot.name}: a header with the same meaning does not open',
        () async {
          final bytes = file(slot).readAsBytesSync();
          // A space after the brace: the same JSON, so the same key is used.
          file(slot).writeAsBytesSync([bytes[0], 0x20, ...bytes.skip(1)]);
          await expectLater(open(slot), failsToOpen(slot));
        },
      );
    }
  });

  test('changing the passphrase replaces only that slot', () async {
    final before = {for (final s in Slot.values) s: file(s).readAsBytesSync()};
    await slots.writePassphraseSlot(vaultKey, 'another one', cost: cheap);
    await expectLater(open(Slot.passphrase), failsToOpen(Slot.passphrase));
    expect(await slots.openPassphraseSlot('another one') == vaultKey, isTrue);
    for (final other in [Slot.device, Slot.recovery]) {
      expect(file(other).readAsBytesSync(), before[other]);
      expect(await open(other) == vaultKey, isTrue);
    }
  });

  test('changed biometrics close only the device slot, which can be '
      'created again', () async {
    holder.keys.clear();
    await expectLater(open(Slot.device), failsToOpen(Slot.device));
    final key = await open(Slot.recovery);
    await slots.writeDeviceSlot(key, holder);
    expect(await open(Slot.device) == vaultKey, isTrue);
    expect(holder.keys, hasLength(1));
  });

  test('wrong secrets do not open a slot', () async {
    await expectLater(
      slots.openPassphraseSlot('$passphrase '),
      failsToOpen(Slot.passphrase),
    );
    await expectLater(
      slots.openRecoverySlot(slots.createRecoveryKey()),
      failsToOpen(Slot.recovery),
    );
    await expectLater(
      slots.openRecoverySlot('not a key'),
      failsToOpen(Slot.recovery),
    );
  });

  test('a recovery slot file does not pass as device slot', () async {
    file(Slot.recovery).copySync(file(Slot.device).path);
    await expectLater(open(Slot.device), failsToOpen(Slot.device));
  });

  test('the files contain neither the vault key nor a secret', () {
    final secrets = [
      vaultKey.extractBytes(),
      utf8.encode(passphrase),
      utf8.encode(recoveryKey),
      for (final key in holder.keys.values) key.extractBytes(),
    ];
    for (final slot in Slot.values) {
      final content = latin1.decode(file(slot).readAsBytesSync());
      for (final secret in secrets) {
        expect(content.contains(latin1.decode(secret)), isFalse);
      }
    }
  });

  test('a device slot opens at every step of its replacement', () async {
    final interrupted = _InterruptedHolder(holder);
    for (final step in ['store', 'keepOnly']) {
      interrupted.failAt = step;
      await expectLater(
        slots.writeDeviceSlot(vaultKey, interrupted),
        throwsStateError,
      );
      expect(await open(Slot.device) == vaultKey, isTrue, reason: step);
    }
  });

  test('killed while writing, 100 times: nothing is lost', () async {
    const writer = 'build/slot_writer/bundle/bin/slot_writer';
    var current = recoveryKey;
    var writes = 0;
    var leftovers = 0;
    for (var round = 0; round < 100; round++) {
      final process = await Process.start(writer, [directory.path, current]);
      final printed = <String>[];
      final done = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach(printed.add);
      while (printed.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await Future<void>.delayed(Duration(microseconds: 137 * round));
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
      await done;
      writes += printed.length;
      if (File('${file(Slot.recovery).path}.new').existsSync()) leftovers++;

      // The file holds the last announced key or the one before it.
      final candidates = [current, ...printed.where((k) => k.length == 79)];
      final opened = <String>[];
      for (final candidate in candidates.reversed.take(2)) {
        try {
          final key = await slots.openRecoverySlot(candidate);
          if (key == vaultKey) opened.add(candidate);
        } on SlotNotOpened {
          continue;
        }
      }
      expect(opened, hasLength(1), reason: 'round $round');
      current = opened.single;
    }
    expect(await open(Slot.device) == vaultKey, isTrue);
    expect(await open(Slot.passphrase) == vaultKey, isTrue);
    print('$writes writes, $leftovers of 100 kills left a temporary file');
    expect(leftovers, greaterThan(0), reason: 'no kill hit a write');
  });
}

class _InterruptedHolder implements DeviceKeyHolder {
  _InterruptedHolder(this._inner);
  final DeviceKeyHolder _inner;
  String? failAt;

  @override
  Future<void> store(String id, SecureKey key) async {
    await _inner.store(id, key);
    if (failAt == 'store') throw StateError('interrupted');
  }

  @override
  Future<SecureKey?> release(String id) => _inner.release(id);

  @override
  Future<void> keepOnly(String id) async {
    if (failAt == 'keepOnly') throw StateError('interrupted');
    await _inner.keepOnly(id);
  }
}
