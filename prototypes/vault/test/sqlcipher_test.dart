// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Prototype 1. Needs tool/synapse.sh start and tool/build.sh before.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import 'package:vault_prototype/child_process.dart';
import 'package:vault_prototype/encrypted_database.dart';
import 'package:vault_prototype/marker_scan.dart';

/// Bytes 0 to 31: a fixed test key, so the scan can look for it.
final key = Uint8List.fromList(List.generate(32, (i) => i * 7 + 3));
const password = 'invented-password';
const databases = ['alice', 'bob'];

final start = DateTime.now();

late Directory directory;
var _run = DateTime.now().millisecondsSinceEpoch;

/// Signs in two devices, chats, and returns the job for the next process
/// together with everything that must not be found in the files.
Future<(Map<String, Object?>, Map<String, List<int>>)> chat({
  required bool encrypted,
  required String journalMode,
}) async {
  final id = '${_run++}';
  await registerUser('alice$id', password);
  await registerUser('bob$id', password);
  final job = <String, Object?>{
    'directory': directory.path,
    'key': encrypted ? base64.encode(key) : null,
    'journalMode': journalMode,
    'marker': 'MARKER-$id-quartz-lantern',
    'alice': 'alice$id',
    'bob': 'bob$id',
    'password': password,
  };
  final result = await runPrototype('chat', job, databases: databases);
  expect(result['encryptedOnServer'], isTrue);
  expect(result['file'], 'file ${job['marker']}');
  final secrets = (result['secrets'] as List).cast<String>();
  return (
    {...job, 'room': result['room'], 'device': result['device']},
    {
      'marker': utf8.encode(job['marker'] as String),
      'token of alice': utf8.encode(secrets[0]),
      'token of bob': utf8.encode(secrets[1]),
      'room id': utf8.encode(result['room'] as String),
      'user id': utf8.encode('alice$id'),
      'password': utf8.encode(password),
      'key': key,
    },
  );
}

void expectNothingFound(Map<String, List<int>> needles) =>
    expect(scan(directory, needles), isEmpty);

Database unlock(File file) => sqlite3.open(file.path)
  ..execute(
    'PRAGMA key = "x\'${[for (final b in key) b.toRadixString(16).padLeft(2, '0')].join()}\'"',
  );

void main() {
  setUpAll(() => start);
  setUp(() => directory = Directory.systemTemp.createTempSync('vault-'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('the bundled library is SQLCipher', () {
    final db = unlock(File('${directory.path}/version.db'));
    String pragma(String name) =>
        '${db.select('PRAGMA $name').single.values.single}';
    expect(pragma('cipher_version'), isNotEmpty);
    print(
      'SQLCipher ${pragma('cipher_version')}, SQLite ${sqlite3.version.libVersion}, '
      '${pragma('cipher_provider')} ${pragma('cipher_provider_version')}, '
      '${pragma('cipher_page_size')} byte pages, ${pragma('cipher_hmac_algorithm')}',
    );
    db.close();
  });

  test('control: the scan finds the marker in an unencrypted run', () async {
    final (_, needles) = await chat(encrypted: false, journalMode: 'WAL');
    final hits = scan(directory, needles).join('\n');
    for (final name in needles.keys.toSet().difference({'password', 'key'})) {
      expect(hits, contains(name));
    }
  });

  for (final mode in ['WAL', 'DELETE']) {
    test('$mode: chat, restart and forced kills leave no plain text', () async {
      final (job, needles) = await chat(encrypted: true, journalMode: mode);
      expectNothingFound(needles);

      final result = await runPrototype('restart', job, databases: databases);
      expect(result['device'], job['device'], reason: 'no new sign-in');
      expect(result['stored'], contains('to bob ${job['marker']}'));
      expectNothingFound(needles);

      final journal = mode == 'WAL' ? '-wal' : '-journal';
      var journalsSeen = 0;
      for (var round = 0; round < 10; round++) {
        final process = await startPrototype(
          'write',
          job,
          databases: databases,
        );
        await process.stdout.transform(utf8.decoder).first;
        await Future<void>.delayed(Duration(milliseconds: 40 * round));
        // Wait for an open transaction, so the kill hits a journal in use.
        final file = File('${directory.path}/alice.db$journal');
        final patience = Stopwatch()..start();
        while (patience.elapsed < const Duration(seconds: 5)) {
          if (file.existsSync() && file.statSync().size > 0) break;
        }
        process.kill(ProcessSignal.sigkill);
        expect(await process.exitCode, isNot(0));
        if (file.existsSync() && file.lengthSync() > 0) journalsSeen++;
        expectNothingFound(needles);

        final db = unlock(File('${directory.path}/alice.db'));
        expect(db.select('PRAGMA cipher_integrity_check'), isEmpty);
        expect(db.select('PRAGMA integrity_check').single.values, ['ok']);
        db.close();
      }
      print('$mode: a journal with content survived $journalsSeen of 10 kills');
      expect(journalsSeen, greaterThan(0));

      final after = await runPrototype('restart', job, databases: databases);
      expect(after['device'], job['device']);
      expectNothingFound(needles);
    });
  }

  test('no process tried to write any other file', () async {
    // A forbidden write by touch proves that such attempts reach the log.
    await Process.run('/usr/bin/sandbox-exec', [
      '-p',
      '(version 1)(allow default)(deny file-write*)',
      ...['/usr/bin/touch', '${directory.path}/control'],
    ]);
    final denied = await deniedWrites(start);
    expect(denied.where((line) => line.contains('touch')), isNotEmpty);
    expect(denied.where((line) => line.contains('prototype')), isEmpty);
  });

  group('the database does not open', () {
    late String path;
    setUp(() async {
      path = '${directory.path}/locked.db';
      final db = await openDatabaseFile(path, key: key);
      await db.execute('CREATE TABLE t (x)');
      await db.close();
    });

    test('with a wrong key, and says nothing about the key', () async {
      final wrong = Uint8List.fromList(key)..[31] ^= 1;
      await expectLater(
        openDatabaseFile(path, key: wrong),
        throwsA(
          isA<DatabaseLocked>().having(
            (e) => '$e',
            'text',
            isNot(contains('PRAGMA')),
          ),
        ),
      );
      final again = await openDatabaseFile(path, key: key);
      expect(await again.query('t'), isEmpty);
      await again.close();
    });

    test('without a key', () {
      final db = sqlite3.open(path);
      expect(
        () => db.select('SELECT * FROM t'),
        throwsA(isA<SqliteException>()),
      );
      db.close();
    });

    test("with the system's sqlite3", () async {
      final result = await Process.run('/usr/bin/sqlite3', [path, '.schema']);
      expect('${result.stdout}', isEmpty);
      expect(result.exitCode, isNot(0));
    });
  });
}
