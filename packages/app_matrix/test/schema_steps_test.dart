// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Brings databases of every former version forward, and kills a real process at
// every point on the way.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/schema_steps.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/former_databases.dart';
import 'support/killed_steps.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

typedef _Store = ({
  String name,
  String file,
  List<List<String>> former,
  List<SchemaStep> steps,
  Future<Object> Function(Database db) open,
  Future<void> Function(Object store, int version) check,

  /// Tables that a step empties on purpose or gives up for another one, with
  /// the version it makes. What came of them is for [check].
  Map<String, int> emptied,
});

/// Whether [store] knows what the database of [version] held.
Future<void> _checkWork(Object store, int version) async {
  store as WorkStore;
  const lane = LaneId(LaneKind.thread, '!a:example.test root');
  expect(await store.laneNotes('@anna:example.test', '!a:example.test'), [
    if (version > 3) const LaneNote(lane, column: 2, finishedAfter: 'last'),
  ]);
  if (version == 0) {
    expect(store.actions, isEmpty);
    return;
  }
  Draft? draft(String chat) =>
      store.draftOf('@anna:example.test', '!$chat:example.test');
  expect(draft('a')!.text, 'Half a sentence');
  expect(draft('a')!.replyTo, 'answered');
  expect(draft('b')!.text, 'A better one');
  expect(draft('b')!.editOf, 'edited');
  expect(draft('c'), isNull);
  // Each of them once, with its version and time.
  final rows = store.shared.of('@anna:example.test', SharedKind.drafts);
  expect(rows, hasLength(3));
  Stamp stamp(String chat) => rows['!$chat:example.test']!.record.stamp;
  expect(stamp('a'), const Stamp(1000, 'PHONE'));
  expect(stamp('b'), const Stamp(1001, 'PHONE'));
  expect(stamp('c'), const Stamp(1002, 'PHONE'));
  expect(draft('a')!.threadId, version < 2 ? null : 'root');
  expect(draft('b')!.behind?.text, version < 2 ? null : 'Behind it');
  final first = rows['!a:example.test']!;
  expect(first.others.map((o) => o.value!['text']), [
    if (version > 1) 'Another one',
  ]);
  if (version > 1) {
    expect(first.shared, const Stamp(800, 'MAC'));
    expect(first.record.seen, {'MAC': 900});
    expect(first.record.unknown, {'later': 2});
    expect(first.known, {'TABLET': 700});
  }
  expect(store.actions.map((a) => a.id), ['first', 'second']);
  expect(store.actions.first.value, 'by mistake');
  expect(store.actions.map((a) => a.hasFailed), [true, false]);
  // What was to be told before there were lanes is for all of them.
  expect(store.actions.map((a) => a.lane), [null, version < 3 ? null : 'root']);
  expect(store.asked, {'!d:example.test': 'Choir'});
  expect(store.endings['!e:example.test']!.reason, 'closed');
}

Future<void> _checkTrust(Object store, int version) async {
  store as TrustStore;
  final knows = version > 0;
  const bob = '@bob:example.test';
  expect(store.identityOf(bob), knows ? 'key of bob' : null);
  // Before, nobody was asked whose it is.
  final wasAsked = version > 3;
  expect(store.isFullDevice('PHONE', 'key of the phone'), wasAsked);
  expect(store.isComparedDevice('PHONE', 'key of the phone'), wasAsked);
  expect(store.isRefusedDevice('WORK', 'key of the computer'), wasAsked);
  expect(store.isEncryptedRoom('!a:example.test'), knows);
  expect(store.isConfirmedSender('!a:example.test', 'session', bob), knows);
  expect(store.ended?.identity.userId, knows ? '@anna:example.test' : null);
  expect(store.own(OwnNote.proven), version > 1 ? 'own key' : null);
  // Nothing was chosen before that was possible.
  final wasChosen = version > 4;
  expect(store.keptChats, {
    if (wasChosen) ...{'!a:example.test', '!b:example.test'},
  });
  expect(store.isFetched('!a:example.test'), wasChosen);
  expect(store.isFetched('!b:example.test'), isFalse);
  expect(store.lastTime?.time.millisecondsSinceEpoch, wasChosen ? 1002 : null);
  expect(store.lastTime?.uptime.inMilliseconds, wasChosen ? 1003 : null);
}

final _stores = <_Store>[
  (
    name: 'work',
    file: 'matrix_work',
    former: formerWork,
    steps: WorkStore.steps,
    open: WorkStore.open,
    check: _checkWork,
    emptied: {'drafts': 2},
  ),
  (
    name: 'trust',
    file: 'matrix_trust',
    former: formerTrust,
    steps: TrustStore.steps,
    open: TrustStore.open,
    check: _checkTrust,
    emptied: {'full_devices': 4},
  ),
];

/// What the steps of [store] have to keep of a database of [version].
Future<Map<String, List<Map<String, Object?>>>> _rowsToKeep(
  Database db,
  _Store store,
  int version,
) async => {
  for (final MapEntry(key: table, value: rows) in (await rowsOf(db)).entries)
    if (version >= (store.emptied[table] ?? 0)) table: rows,
};

/// Every row of [before] is there with all it held.
void _expectRowsKept(
  Map<String, List<Map<String, Object?>>> before,
  Map<String, List<Map<String, Object?>>> after,
) {
  for (final MapEntry(key: table, value: rows) in before.entries) {
    expect(
      [
        for (final row in after[table]!)
          {
            for (final column in rows.firstOrNull?.keys ?? row.keys)
              column: row[column],
          },
      ],
      rows,
      reason: table,
    );
  }
}

Map<String, List<int>> _bytes(Storage storage) => {
  for (final file in storage.directory.listSync().whereType<File>())
    file.uri.pathSegments.last: file.readAsBytesSync(),
};

void main() {
  late Storage storage;
  setUp(() async => storage = await Storage.temporary());
  tearDown(() => storage.delete());

  for (final store in _stores) {
    group('the store ${store.name}', () {
      test('has a former database for every step', () {
        expect(store.former, hasLength(store.steps.length + 1));
      });

      for (var version = 0; version < store.former.length; version++) {
        test('opens version $version without loss', () async {
          await storage.inspect(store.name, (db) async {
            await writeFormer(db, store.former, version);
            final before = await _rowsToKeep(db, store, version);
            await store.check(await store.open(db), version);
            expect(await versionOf(db), store.steps.length);
            _expectRowsKept(before, await rowsOf(db));
          });
          // As if it had never been an old one.
          final schema = await storage.inspect(store.name, schemaOf);
          await storage.inspect('newest', (db) async {
            await writeFormer(db, store.former, store.steps.length);
            expect(schema, await schemaOf(db));
          });
          // The second time nothing is left to do.
          final bytes = _bytes(storage);
          await storage.inspect(store.name, store.open);
          expect(_bytes(storage), bytes);
        });
      }

      for (final (name, version) in [
        ('newer', store.steps.length + 1),
        ('much newer', 99),
        ('negative', -1),
      ]) {
        test('refuses a $name version and leaves every byte', () async {
          await storage.inspect(store.name, (db) async {
            await writeFormer(db, store.former, store.steps.length);
            await db.execute('PRAGMA user_version = $version');
          });
          final before = _bytes(storage);
          expect(before.keys, ['${store.name}.db']);
          await storage.inspect(
            store.name,
            (db) => expectLater(
              store.open(db),
              failsWith(AccountFailure.startFailed),
            ),
          );
          expect(_bytes(storage), before);
        });
      }

      test('keeps the whole account from opening when it is newer', () async {
        await loadLibrary();
        await (await storage.openAccount()).close();
        await storage.inspect(
          store.file,
          (db) => db.execute('PRAGMA user_version = ${store.steps.length + 1}'),
        );
        final before = _bytes(storage);
        expect(before.keys, contains('${store.file}.db'));
        await expectLater(
          storage.openAccount(),
          failsWith(AccountFailure.startFailed),
        );
        expect(_bytes(storage), before);
      });

      test(
        'keeps what a newer app that was killed left in the journal',
        () async {
          await loadLibrary();
          await (await storage.openAccount()).close();
          final (left, copy) = await storage.inspect(store.file, (db) async {
            await db.transaction((t) async {
              await t.execute('CREATE TABLE later (value TEXT)');
              await t.insert('later', {'value': 'of the newer app'});
              await t.execute(
                'PRAGMA user_version = ${store.steps.length + 1}',
              );
            });
            return (storage.snapshot(), storage.snapshot());
          });
          addTearDown(left.delete);
          addTearDown(copy.delete);
          final before = _bytes(left);
          expect(before['${store.file}.db-wal'], isNotEmpty);
          await expectLater(
            left.openAccount(),
            failsWith(AccountFailure.startFailed),
          );
          // SQLite may have moved the journal into the file. All else is as it
          // was, and so is what the database holds.
          Map<String, List<int>> others(Map<String, List<int>> files) => {
            for (final MapEntry(:key, :value) in files.entries)
              if (!key.startsWith('${store.file}.db')) key: value,
          };
          expect(others(_bytes(left)), others(before));
          Future<Object> content(Storage at) => at.inspect(
            store.file,
            (db) async => [
              await versionOf(db),
              await schemaOf(db),
              await rowsOf(db),
            ],
          );
          final after = await content(left);
          expect(after, await content(copy));
          expect((after as List).first, store.steps.length + 1);
          expect((after.last as Map)['later'], [
            {'value': 'of the newer app'},
          ]);
        },
      );
    });
  }

  test('takes only the missing steps, in their order', () async {
    final taken = <int>[];
    SchemaStep step(int number) => (t) async {
      taken.add(number);
      await t.execute('CREATE TABLE step$number (value TEXT)');
    };
    await storage.inspect('sample', (db) async {
      await takeSteps(db, [step(1)]);
      await takeSteps(db, [step(1), step(2), step(3)]);
      await takeSteps(db, [step(1), step(2), step(3)]);
      expect(taken, [1, 2, 3]);
      expect(await versionOf(db), 3);
    });
  });

  test('a step that fails takes the ones before it back', () async {
    await storage.inspect('sample', (db) async {
      await expectLater(
        takeSteps(db, [
          (t) => t.execute('CREATE TABLE first (value TEXT)'),
          (t) async {
            await t.execute('CREATE TABLE second (value TEXT)');
            throw StateError('broken');
          },
        ]),
        throwsStateError,
      );
      expect(await schemaOf(db), isEmpty);
      expect(await versionOf(db), 0);
    });
  });

  group('killed', () {
    late final Directory build;
    setUpAll(() async {
      build = Directory.systemTemp.createTempSync('killed-steps-');
      final dart = '${Platform.environment['FLUTTER_ROOT']}/bin/dart';
      final result = await Process.run(dart, [
        'build', 'cli', '-t', 'test/support/killed_steps.dart', //
        '-o', build.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    });
    tearDownAll(() => build.deleteSync(recursive: true));

    Future<Process> start(Storage at, String store, int point) => Process.start(
      '${build.path}/bundle/bin/killed_steps',
      [at.directory.path, base64Encode(at.key.extractBytes()), store, '$point'],
    );

    /// Opens [store] in a process and kills it at [point]. False if it finished
    /// before.
    Future<bool> killedAt(Storage at, String store, int point) async {
      final process = await start(at, store, point);
      final errors = process.stderr.transform(utf8.decoder).join();
      process.stdout.drain<void>().ignore();
      final code = await process.exitCode;
      expect(code, anyOf(0, -9), reason: await errors);
      return code != 0;
    }

    for (final store in _stores) {
      for (var version = 0; version < store.steps.length; version++) {
        test('at every point between version $version and the newest of '
            '${store.name}, the database opens without loss', () async {
          final before = await storage.inspect(store.name, (db) async {
            await writeFormer(db, store.former, version);
            return (
              rows: await rowsOf(db),
              kept: await _rowsToKeep(db, store, version),
              schema: await schemaOf(db),
            );
          });
          for (var point = 0; ; point++) {
            final copy = storage.snapshot();
            try {
              final killed = await killedAt(copy, store.name, point);
              await copy.inspect(store.name, (db) async {
                if (killed) {
                  // Nothing of the steps is left.
                  expect(await versionOf(db), version);
                  expect(await schemaOf(db), before.schema);
                  expect(await rowsOf(db), before.rows);
                } else {
                  expect(await versionOf(db), store.steps.length);
                }
                await store.check(await store.open(db), version);
                expect(await versionOf(db), store.steps.length);
                _expectRowsKept(before.kept, await rowsOf(db));
              });
              if (killed) continue;
            } finally {
              copy.delete();
            }
            // Before each statement, the new version and the end.
            expect(
              point,
              greaterThanOrEqualTo(store.steps.length - version + 2),
            );
            break;
          }
        }, timeout: const Timeout(Duration(minutes: 3)));
      }
    }

    Future<void> writeSample() => storage.inspect('sample', (db) async {
      await db.execute('CREATE TABLE old (id INTEGER PRIMARY KEY, text TEXT)');
      await db.transaction((t) async {
        for (var id = 0; id < sampleRows; id++) {
          await t.insert('old', {'id': id, 'text': sampleText(id)});
        }
      });
    });

    /// All rows are there once, in the old or in the new table. True for the
    /// new one.
    Future<bool> isWhole(Database db) async {
      final version = await versionOf(db);
      final table = version == 0 ? 'old' : 'new';
      expect(version, anyOf(0, 2));
      expect((await schemaOf(db)).keys, [table]);
      final rows = await db.query(table, orderBy: 'id');
      expect(rows, hasLength(sampleRows));
      for (final (id, row) in rows.indexed) {
        expect(row['id'], id);
        expect(row['text'], sampleText(id));
        if (version == 2) expect(row['size'], sampleText(id).length);
      }
      return version == 2;
    }

    test('while many rows move, with half of them in the file', () async {
      await writeSample();
      var halfWritten = 0;
      for (var point = 0; ; point++) {
        final copy = storage.snapshot();
        try {
          final killed = await killedAt(copy, 'sample', point);
          final journal = File('${copy.directory.path}/sample.db-wal');
          if (killed && journal.lengthSync() > 100 * 1000) halfWritten++;
          await copy.inspect('sample', (db) async {
            expect(await isWhole(db), !killed);
            await takeSteps(db, sampleSteps);
            expect(await isWhole(db), isTrue);
          });
          if (killed) continue;
        } finally {
          copy.delete();
        }
        // Five statements, three, the new version and the end.
        expect(point, 10);
        break;
      }
      // Otherwise the kills would have come before anything was written.
      expect(halfWritten, greaterThan(5));
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('at any moment, also around the end of the transaction', () async {
      await writeSample();
      final since = Stopwatch();

      /// Kills it [after] it said [line]. Null if it finished before.
      Future<bool?> run(String line, Duration? after) async {
        final copy = storage.snapshot();
        try {
          final process = await start(copy, 'sample', 1 << 30);
          process.stderr.drain<void>().ignore();
          final lines = process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .asBroadcastStream();
          await lines.firstWhere((l) => l == line);
          since
            ..reset()
            ..start();
          if (after != null) {
            // A timer counts whole milliseconds, which is too coarse here.
            while (since.elapsed < after) {}
            process.kill(ProcessSignal.sigkill);
          }
          final code = await process.exitCode;
          since.stop();
          expect(code, anyOf(0, -9));
          final isNew = await copy.inspect('sample', isWhole);
          if (code == 0) expect(isNew, isTrue);
          return code == 0 ? null : isNew;
        } finally {
          copy.delete();
        }
      }

      await run('begins', null);
      final longest = since.elapsedMicroseconds;
      final random = Random(1);
      for (var i = 0; i < 20; i++) {
        await run('begins', Duration(microseconds: random.nextInt(longest)));
      }

      // Goes later while the old version is left and earlier otherwise, faster
      // as long as nothing changes. So it finds the moment that decides on any
      // machine, and most kills come close to it.
      const shortest = Duration(microseconds: 200);
      var after = Duration.zero;
      var stride = shortest;
      final results = <bool?>[];
      for (var i = 0; i < 40; i++) {
        final result = await run('ends', after);
        final isEarly = result == false;
        final wasEarly = results.isEmpty || results.last == false;
        stride = isEarly == wasEarly ? stride * 2 : shortest;
        after += isEarly ? stride : -stride;
        if (after < Duration.zero) after = Duration.zero;
        results.add(result);
      }
      // Kills on both sides of that moment.
      expect(results, containsAll([false, true]));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
