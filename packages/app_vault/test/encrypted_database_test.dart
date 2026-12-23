// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';

void main() {
  const marker = 'invented-marker-7Q2F';
  late final SodiumSumo sodium;
  late Directory directory;
  late String path;
  late SecureKey key;

  setUpAll(() async => sodium = await SodiumSumoInit.init());
  setUp(() {
    directory = Directory.systemTemp.createTempSync('database-');
    path = '${directory.path}/test.db';
    key = sodium.secureRandom(32);
  });
  tearDown(() => directory.deleteSync(recursive: true));

  Matcher failsWith(DatabaseFailure failure) => throwsA(
    isA<DatabaseNotOpened>().having((e) => e.failure, 'failure', failure),
  );

  test(
    'keeps content across a restart and leaves no plain text in any file',
    () async {
      final db = await EncryptedDatabase.open(path, key);
      await db.execute('CREATE TABLE notes (text TEXT)');
      await db.insert('notes', {'text': marker});
      void expectNoPlainText() {
        final files = directory.listSync().whereType<File>().toList();
        expect(files, isNotEmpty);
        for (final file in files) {
          final content = latin1.decode(file.readAsBytesSync());
          expect(content, isNot(contains(marker)), reason: file.path);
          expect(
            content,
            isNot(contains('SQLite format 3')),
            reason: file.path,
          );
        }
      }

      expect(
        directory.listSync().map((f) => f.path),
        contains(endsWith('-wal')),
      );
      expectNoPlainText();
      await db.close();
      expectNoPlainText();

      final again = await EncryptedDatabase.open(path, key);
      expect(await again.query('notes'), [
        {'text': marker},
      ]);
      await again.close();
    },
  );

  test('a wrong key is refused without naming a key', () async {
    await (await EncryptedDatabase.open(path, key)).close();
    final wrong = sodium.secureRandom(32);
    await expectLater(
      EncryptedDatabase.open(path, wrong),
      failsWith(DatabaseFailure.rejected),
    );
    try {
      await EncryptedDatabase.open(path, wrong);
    } on DatabaseNotOpened catch (e) {
      expect('$e', 'DatabaseNotOpened(rejected)');
    }
    // The failed attempts did not damage it.
    await (await EncryptedDatabase.open(path, key)).close();
  });

  test('a file that is not our database is refused', () async {
    File(path).writeAsBytesSync(Uint8List(8192)..fillRange(0, 8192, 7));
    await expectLater(
      EncryptedDatabase.open(path, key),
      failsWith(DatabaseFailure.rejected),
    );
  });

  test(
    'the driver prints nothing, since that could be SQL with a key',
    () async {
      File(path).writeAsBytesSync(Uint8List(8192)..fillRange(0, 8192, 7));
      final printed = <String>[];
      await runZoned(
        () => expectLater(
          EncryptedDatabase.open(path, key),
          failsWith(DatabaseFailure.rejected),
        ),
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) => printed.add(line),
        ),
      );
      expect(printed, isEmpty);
    },
  );

  test('a key of another length is refused', () {
    expect(
      () => EncryptedDatabase.open(path, sodium.secureRandom(16)),
      throwsArgumentError,
    );
  });

  test('the settings that keep plain text off the disk are on', () async {
    final db = await EncryptedDatabase.open(path, key);
    Future<Object?> setting(String name) async =>
        (await db.rawQuery('PRAGMA $name')).single.values.single;
    expect('${await setting('cipher_version')}', startsWith('4.'));
    expect(await setting('temp_store'), 2);
    expect(await setting('secure_delete'), 1);
    expect(await setting('journal_mode'), 'wal');
    await db.close();
  });
}
