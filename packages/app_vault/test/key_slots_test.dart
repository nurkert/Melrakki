// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';

import 'support.dart';

void main() {
  /// The cheapest cost the code accepts, to keep repeated tests short.
  const cheap = PassphraseCost.minimum;
  const passphrase = 'invented passphrase with \u00fcmlaut';

  late final SodiumSumo sodium;
  late Directory directory;
  late FakeDeviceKeyHolder holder;
  late FileSlotStore store;
  late KeySlots slots;
  late SecureKey vaultKey;
  late String recoveryKey;

  setUpAll(() async => sodium = await SodiumSumoInit.init());
  setUp(() async {
    directory = Directory.systemTemp.createTempSync('slots-');
    holder = FakeDeviceKeyHolder();
    store = FileSlotStore(directory);
    slots = KeySlots(sodium, store);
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
  Matcher failsToOpen(Slot slot, [SlotFailure? failure]) => throwsA(
    isA<SlotNotOpened>()
        .having((e) => e.slot, 'slot', slot)
        .having((e) => e.failure, 'failure', failure ?? anything),
  );
  File file(Slot slot) => File('${directory.path}/${slot.name}.slot');

  test('the vault key is random and has 256 bits', () {
    expect(vaultKey.length, 32);
    expect(slots.createVaultKey() == vaultKey, isFalse);
  });

  for (final slot in Slot.values) {
    final others = Slot.values.where((other) => other != slot);

    test('${slot.name} opens alone', () async {
      for (final other in others) {
        await slots.remove(other);
        expect(await slots.has(other), isFalse);
      }
      expect(await slots.has(slot), isTrue);
      expect(await open(slot) == vaultKey, isTrue);
    });

    test('removing ${slot.name} leaves the others and no remains', () async {
      final leftover = file(slot).copySync('${file(slot).path}.new');
      await slots.remove(slot);
      expect(leftover.existsSync(), isFalse);
      await expectLater(open(slot), failsToOpen(slot, SlotFailure.missing));
      for (final other in others) {
        expect(await open(other) == vaultKey, isTrue);
      }
    });

    test('every changed byte of ${slot.name} is detected', () async {
      final original = file(slot).readAsBytesSync();
      for (var i = 0; i < original.length; i++) {
        // All eight bits where opening is fast, one where it needs Argon2id.
        for (final bit
            in slot == Slot.passphrase ? [i % 8] : [0, 1, 2, 3, 4, 5, 6, 7]) {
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
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('every shortened ${slot.name} is detected', () async {
      final original = file(slot).readAsBytesSync();
      for (var length = 0; length < original.length; length++) {
        file(slot).writeAsBytesSync(original.sublist(0, length));
        await expectLater(open(slot), failsToOpen(slot, SlotFailure.damaged));
      }
      file(slot).writeAsBytesSync([...original, 0]);
      await expectLater(open(slot), failsToOpen(slot, SlotFailure.damaged));
    });
  }

  test('the header is bound to the wrapped key, not only parsed', () async {
    // A harmless extra field passes the parser, so only the authentication can notice it.
    final bytes = file(Slot.recovery).readAsBytesSync();
    final split = bytes.indexOf(0x0a);
    final header = jsonDecode(
      utf8.decode(bytes.sublist(0, split)),
    ) as Map<String, dynamic>;
    file(Slot.recovery).writeAsBytesSync([
      ...utf8.encode(jsonEncode({...header, 'extra': 1})),
      ...bytes.sublist(split),
    ]);
    await expectLater(
      open(Slot.recovery),
      failsToOpen(Slot.recovery, SlotFailure.rejected),
    );
  });

  test('a cost outside the limits is refused before it is used', () async {
    for (final cost in const [
      PassphraseCost(1, 8192),
      PassphraseCost(4, 1 << 40),
      PassphraseCost(1 << 20, 256 << 20),
    ]) {
      expect(
        () => slots.writePassphraseSlot(vaultKey, passphrase, cost: cost),
        throwsArgumentError,
      );
      final bytes = file(Slot.passphrase).readAsBytesSync();
      final split = bytes.indexOf(0x0a);
      final header = jsonDecode(
        utf8.decode(bytes.sublist(0, split)),
      ) as Map<String, dynamic>;
      final changed = {
        ...header,
        'operations': cost.operations,
        'memoryBytes': cost.memoryBytes,
      };
      final original = bytes;
      file(Slot.passphrase).writeAsBytesSync([
        ...utf8.encode(jsonEncode(changed)),
        ...bytes.sublist(split),
      ]);
      await expectLater(
        open(Slot.passphrase),
        failsToOpen(Slot.passphrase, SlotFailure.damaged),
      );
      file(Slot.passphrase).writeAsBytesSync(original);
    }
  });

  test('changing the passphrase replaces only that slot', () async {
    final before = {for (final s in Slot.values) s: file(s).readAsBytesSync()};
    await slots.writePassphraseSlot(vaultKey, 'another one', cost: cheap);
    await expectLater(
      open(Slot.passphrase),
      failsToOpen(Slot.passphrase, SlotFailure.rejected),
    );
    expect(await slots.openPassphraseSlot('another one') == vaultKey, isTrue);
    for (final other in [Slot.device, Slot.recovery]) {
      expect(file(other).readAsBytesSync(), before[other]);
    }
  });

  test(
    'the passphrase opens however the keyboard composes its letters',
    () async {
      final decomposed = passphrase.replaceAll('\u00fc', 'u\u0308');
      expect(decomposed, isNot(passphrase));
      expect(await slots.openPassphraseSlot(decomposed) == vaultKey, isTrue);
    },
  );

  test(
    'after changed biometrics the device slot can be created again',
    () async {
      holder.keys.clear();
      await expectLater(
        open(Slot.device),
        failsToOpen(Slot.device, SlotFailure.unavailable),
      );
      await slots.writeDeviceSlot(await open(Slot.recovery), holder);
      expect(await open(Slot.device) == vaultKey, isTrue);
      expect(holder.keys, hasLength(1));
    },
  );

  test('a device slot opens at every step of its replacement', () async {
    for (final step in ['store', 'write']) {
      holder.failAfter = step;
      await expectLater(
        slots.writeDeviceSlot(vaultKey, holder),
        throwsStateError,
      );
      expect(await open(Slot.device) == vaultKey, isTrue, reason: step);
    }
  });

  test('wrong secrets do not open a slot', () async {
    await expectLater(
      slots.openPassphraseSlot('$passphrase '),
      failsToOpen(Slot.passphrase, SlotFailure.rejected),
    );
    for (final wrong in [slots.createRecoveryKey(), 'not a key']) {
      await expectLater(
        slots.openRecoverySlot(wrong),
        failsToOpen(Slot.recovery, SlotFailure.rejected),
      );
    }
  });

  test('one slot does not pass as another', () async {
    file(Slot.recovery).copySync(file(Slot.device).path);
    await expectLater(
      open(Slot.device),
      failsToOpen(Slot.device, SlotFailure.damaged),
    );
  });

  test('the files contain neither the vault key nor a secret', () {
    final secrets = [
      vaultKey.extractBytes(),
      utf8.encode(passphrase),
      utf8.encode(recoveryKey),
      for (final key in holder.keys.values) key.extractBytes(),
    ].expand((s) => [latin1.decode(s), base64.encode(s)]);
    for (final slot in Slot.values) {
      final content = latin1.decode(file(slot).readAsBytesSync());
      for (final secret in secrets) {
        expect(content, isNot(contains(secret)));
      }
    }
  });

  test(
    'with a system key store a copied folder lacks the passphrase slot',
    () async {
      final files = Directory('${directory.path}/files')..createSync();
      final system = Directory('${directory.path}/system')..createSync();
      final split = KeySlots(
        sodium,
        SplitSlotStore(
          files: FileSlotStore(files),
          system: FileSlotStore(system),
        ),
      );
      await split.writePassphraseSlot(vaultKey, passphrase, cost: cheap);
      await split.writeRecoverySlot(vaultKey, recoveryKey);
      expect(files.listSync().map((f) => f.uri.pathSegments.last), [
        'recovery.slot',
      ]);
      expect(await split.openPassphraseSlot(passphrase) == vaultKey, isTrue);
      await split.remove(Slot.passphrase);
      expect(system.listSync(), isEmpty);
    },
  );

  test(
    'a passphrase slot from an unsigned Mac build opens and moves',
    () async {
      final files = FileSlotStore(
        Directory('${directory.path}/files')..createSync(),
      );
      final system = FileSlotStore(
        Directory('${directory.path}/system')..createSync(),
      );
      await KeySlots(
        sodium,
        files,
      ).writePassphraseSlot(vaultKey, passphrase, cost: cheap);
      final old = (await files.read(Slot.passphrase))!;
      final signed = KeySlots(
        sodium,
        SplitSlotStore(files: files, system: system),
      );
      expect(await signed.openPassphraseSlot(passphrase) == vaultKey, isTrue);
      await signed.writePassphraseSlot(
        vaultKey,
        'invented second',
        cost: cheap,
      );
      expect(await files.read(Slot.passphrase), isNull);

      // Interrupted before the old file was deleted: only the new one opens.
      await files.write(Slot.passphrase, old);
      expect(
        await signed.openPassphraseSlot('invented second') == vaultKey,
        isTrue,
      );
      expect(await files.read(Slot.passphrase), isNull);

      await files.write(Slot.passphrase, old);
      await signed.remove(Slot.passphrase);
      expect(await files.read(Slot.passphrase), isNull);
      expect(await system.read(Slot.passphrase), isNull);
    },
  );

  test('a failure says which slot and why, and nothing else', () {
    expect(
      '${const SlotNotOpened(Slot.recovery, SlotFailure.rejected)}',
      'SlotNotOpened(recovery, rejected)',
    );
  });
}
