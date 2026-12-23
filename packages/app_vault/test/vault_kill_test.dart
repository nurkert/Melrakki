// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Kills a real process at every step of creating, changing and erasing a vault.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';

import 'vault_child.dart';

void main() {
  late final SodiumSumo sodium;
  late final Directory build;
  late Directory root;

  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
    build = Directory.systemTemp.createTempSync('vault-child-');
    final dart = '${Platform.environment['FLUTTER_ROOT']}/bin/dart';
    final result = await Process.run(dart, [
      'build', 'cli', '-t', 'test/vault_child.dart', '-o', build.path, //
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
  tearDownAll(() => build.deleteSync(recursive: true));
  setUp(() => root = Directory.systemTemp.createTempSync('vault-kill-'));
  tearDown(() => root.deleteSync(recursive: true));

  Future<Process> start(String task, int step) => Process.start(
    '${build.path}/bundle/bin/vault_child',
    [root.path, task, '$step'],
  );

  /// Runs [task] and kills it at [step]. False if it finished before.
  Future<bool> killedAt(String task, int step) async {
    final process = await start(task, step);
    final errors = process.stderr.transform(utf8.decoder).join();
    process.stdout.drain<void>().ignore();
    final code = await process.exitCode;
    expect(code, anyOf(0, -9), reason: await errors);
    return code != 0;
  }

  Future<bool> opens(Future<VaultSession> Function(Vault vault) unlock) async {
    try {
      final session = await unlock(vaultIn(sodium, root));
      final db = await session.openDatabase(VaultSession.mainDatabase);
      await db.rawQuery('SELECT count(*) FROM sqlite_master');
      await session.lock();
      return true;
    } on SlotNotOpened {
      return false;
    }
  }

  Future<bool> opensWithRecovery(String key) =>
      opens((vault) => vault.unlockWithRecoveryKey(key));
  Future<bool> opensWithPassphrase(String passphrase) =>
      opens((vault) => vault.unlockWithPassphrase(passphrase));
  Future<bool> opensWithDevice() => opens((vault) => vault.unlockWithDevice());

  void startAgain() {
    for (final entry in root.listSync()) {
      entry.deleteSync(recursive: true);
    }
  }

  void expectNoRemains() {
    expect(
      root.listSync().map((e) => e.uri.pathSegments),
      isNot(contains('vault')),
    );
    expect(Directory('${root.path}/vault').existsSync(), isFalse);
    expect(File('${root.path}/vault.unfinished').existsSync(), isFalse);
    expect(keyStoreIn(root).files, isEmpty);
  }

  Future<void> expectNothingOrWholeVault() async {
    if (await vaultIn(sodium, root).isCreated()) {
      expect(await opensWithRecovery(oldRecoveryKey), isTrue);
      expect(await opensWithPassphrase(oldPassphrase), isTrue);
      expect(await opensWithDevice(), isTrue);
    } else {
      expectNoRemains();
    }
  }

  test(
    'creation: killed at any step there is no vault, or a whole one',
    () async {
      var step = 0;
      while (await killedAt('create', step)) {
        expect(
          await vaultIn(sodium, root).isCreated(),
          isFalse,
          reason: '$step',
        );
        expectNoRemains();
        step++;
      }
      expect(step, greaterThan(10));
      await expectNothingOrWholeVault();
      expect(await opensWithRecovery(oldRecoveryKey), isTrue);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'creation: killed at any moment there is no vault, or a whole one',
    () async {
      final random = Random(1);
      var killed = 0;
      for (var i = 0; i < 40; i++) {
        startAgain();
        final process = await start('create', 1 << 30);
        process.stderr.drain<void>().ignore();
        process.stdout.drain<void>().ignore();
        await Future<void>.delayed(Duration(milliseconds: random.nextInt(400)));
        process.kill(ProcessSignal.sigkill);
        if (await process.exitCode != 0) killed++;
        await expectNothingOrWholeVault();
      }
      expect(killed, greaterThan(0));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  /// Kills [task] at every step, each time on a fresh vault.
  Future<void> atEveryStep(
    String task,
    Future<void> Function(bool finished) check,
  ) async {
    for (var step = 0; ; step++) {
      startAgain();
      expect(await killedAt('create', 1 << 30), isFalse);
      final killed = await killedAt(task, step);
      await check(!killed);
      if (!killed) {
        expect(step, greaterThan(1));
        return;
      }
    }
  }

  test('a new passphrase: exactly the old or the new one opens', () async {
    await atEveryStep('passphrase', (finished) async {
      final withNew = await opensWithPassphrase(newPassphrase);
      expect(await opensWithPassphrase(oldPassphrase), !withNew);
      if (finished) expect(withNew, isTrue);
      expect(await opensWithRecovery(oldRecoveryKey), isTrue);
      expect(await opensWithDevice(), isTrue);
    });
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a new recovery key: exactly the old or the new one opens', () async {
    await atEveryStep('recovery', (finished) async {
      final withNew = await opensWithRecovery(newRecoveryKey);
      expect(await opensWithRecovery(oldRecoveryKey), !withNew);
      if (finished) expect(withNew, isTrue);
      expect(await opensWithPassphrase(oldPassphrase), isTrue);
    });
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a new device slot opens at every step of its replacement', () async {
    await atEveryStep('device', (finished) async {
      expect(await opensWithDevice(), isTrue);
      // One entry behind biometrics and one that remembers it.
      final entries = keyStoreIn(root).files
          .where((f) => f.startsWith('device'));
      if (finished) expect(entries, hasLength(2));
    });
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('erasing: once started, nothing opens and nothing remains', () async {
    await atEveryStep('erase', (finished) async {
      final vault = vaultIn(sodium, root);
      await expectLater(
        vault.unlockWithRecoveryKey(oldRecoveryKey),
        throwsA(isA<SlotNotOpened>()),
      );
      expect(await vault.isCreated(), isFalse);
      expectNoRemains();
    });
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('killed while writing, no file contains the text or a key', () async {
    expect(await killedAt('create', 1 << 30), isFalse);
    expect(await killedAt('write', 1 << 30), isTrue);
    final vault = Directory('${root.path}/vault');
    final files = vault.listSync().whereType<File>().toList();
    expect(files.map((f) => f.path), contains(endsWith('app.db-wal')));
    final secrets = [marker, oldPassphrase, oldRecoveryKey];
    for (final file in files) {
      final content = file.readAsBytesSync();
      for (final text in [latin1.decode(content), _utf16(content)]) {
        for (final secret in secrets) {
          expect(text, isNot(contains(secret)), reason: file.path);
        }
      }
    }
    // The text did arrive: it is there after opening the vault.
    final session = await vaultIn(
      sodium,
      root,
    ).unlockWithRecoveryKey(oldRecoveryKey);
    final db = await session.openDatabase(VaultSession.mainDatabase);
    expect((await db.query('notes', limit: 1)).single['text'], '$marker 0');
    await session.lock();
  });

  test(
    'only the flag for test builds allows the recovery slot alone',
    () async {
      Future<int> create(List<String> flags) async => (await Process.run(
        '${Platform.environment['FLUTTER_ROOT']}/bin/dart',
        [
          'run', ...flags, 'test/vault_child.dart', //
          root.path, 'create-recovery-only', '${1 << 30}',
        ],
      )).exitCode;
      expect(await create([]), isNot(0));
      expect(root.listSync(), isEmpty);
      expect(await create(['-DVAULT_RECOVERY_ONLY=true']), 0);
      expect(await opensWithRecovery(oldRecoveryKey), isTrue);
      expect(await opensWithDevice(), isFalse);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'a release build with the flag for test vaults does not compile',
    () async {
      final program = File('${root.path}/flag.dart')
        ..writeAsStringSync(
          '${File('lib/src/vault/recovery_only.dart').readAsStringSync()}'
          'void main() {}',
        );
      Future<ProcessResult> compile(String flag) =>
          Process.run('${Platform.environment['FLUTTER_ROOT']}/bin/dart', [
            'compile', 'kernel', '-Ddart.vm.product=true', flag, //
            program.path, '-o', '${root.path}/out.dill',
          ]);
      final refused = await compile('-DVAULT_RECOVERY_ONLY=true');
      expect(refused.exitCode, isNot(0));
      expect(
        '${refused.stdout}${refused.stderr}',
        contains('non-zero divisor'),
      );
      expect((await compile('-DVAULT_RECOVERY_ONLY=false')).exitCode, 0);
    },
  );
}

String _utf16(List<int> bytes) => String.fromCharCodes([
  for (var i = 0; i + 1 < bytes.length; i += 2) bytes[i] | bytes[i + 1] << 8,
]);
