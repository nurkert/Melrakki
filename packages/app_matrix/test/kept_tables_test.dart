// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Compares the databases of a workplace device with the list of what it may
// keep. Fails for whoever adds something, until they have said why it may stay.
library;

import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:app_matrix/src/workplace.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/kept_day.dart';
import 'support/kept_tables.dart';
import 'support/storage.dart';

void main() {
  late Storage storage;

  /// All that a day makes, so that nothing is missing that is only made then.
  setUpAll(() async {
    await loadLibrary();
    storage = await Storage.temporary();
    final day = KeptDay(storage, const WorkplaceProfile(KeptDays.one));
    await day.open();
    await day.signIn();
    await day.choose();
    await day.use();
    await day.close();
  });
  tearDownAll(() => storage.delete());

  Future<List<String>> values(String database, String sql) => storage.inspect(
    database,
    (db) async => [
      for (final row in await db.rawQuery(sql)) '${row.values.first}',
    ],
  );

  test('every table and column of every database has a reason', () async {
    final databases = {
      for (final file in storage.directory.listSync())
        file.uri.pathSegments.last.split('.db').first,
    };
    // That of the app itself is compared there.
    expect({...databases, 'app'}, keptTables.keys.toSet(), reason: howToList);
    final wrong = [
      for (final name in databases)
        ?await storage.inspect(name, (db) async {
          final tables = await db.query(
            'sqlite_master',
            columns: ['name'],
            where: "type IN ('table', 'view')",
          );
          return unlistedIn(name, {
            for (final table in tables)
              '${table['name']}': [
                for (final column in await db.rawQuery(
                  'PRAGMA table_info("${table['name']}")',
                ))
                  '${column['name']}',
              ],
          });
        }),
    ];
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('what is said to stay empty is empty', () async {
    final empty = [
      for (final MapEntry(key: database, value: tables) in keptTables.entries)
        for (final MapEntry(key: table, value: kept) in tables.entries)
          if (kept.goes == 'stays empty') (database, table),
    ];
    expect(empty, contains(('matrix', 'box_ssss_cache')));
    for (final (database, table) in empty) {
      expect(await values(database, 'SELECT count(*) FROM $table'), [
        '0',
      ], reason: table);
    }
  });

  test('every kind of account data has a reason', () async {
    expect(WorkplaceLimits.accountData, keptAccountData, reason: howToList);
    expect(
      WorkplaceLimits.chatAccountData,
      keptChatAccountData,
      reason: howToList,
    );
    final ofAll = await values('matrix', 'SELECT k FROM box_account_data');
    expect(ofAll, isNotEmpty);
    expect(keptAccountData, containsAll(ofAll), reason: howToList);
    final ofChats = await values(
      'matrix',
      'SELECT k FROM box_room_account_data',
    );
    expect(ofChats, isNotEmpty);
    expect(
      keptChatAccountData,
      containsAll({for (final k in ofChats) k.split('|')[1]}),
    );
  });

  test('every name of a value and every kind of row has a reason', () async {
    // What the code can write.
    final sdk = File(
      '../../third_party/matrix/lib/src/database/matrix_sdk_database.dart',
    ).readAsStringSync();
    final client = {
      for (final match in RegExp(
        r"_clientBox\s*\.put\(\s*'([^'$]+)'",
      ).allMatches(sdk))
        match[1]!,
    };
    expect(client.length, greaterThan(10), reason: 'the SDK is read');
    final cached = {
      for (final file in Directory(
        '../../third_party/matrix/lib/src',
      ).listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          for (final match in RegExp(
            r"cacheKey: '([^']+)'",
          ).allMatches(file.readAsStringSync()))
            'custom_cache_${match[1]}',
    };
    final wrong = [
      unlistedKinds('matrix.box_client', {...client, ...cached}),
      unlistedKinds('matrix_work.shared', SharedKind.values.map((k) => k.name)),
      unlistedKinds(
        'matrix_work.actions',
        ActionKind.values.map((kind) => kind.name),
      ),
      for (final table in ['lanes', 'lane_columns'])
        unlistedKinds(
          'matrix_work.$table',
          LaneKind.values.map((kind) => kind.name),
        ),
      unlistedKinds(
        'matrix_work.ended_chats',
        EndingKind.values.map((kind) => kind.name),
      ),
      unlistedKinds(
        'matrix_files.files',
        AttachmentPart.values.map((part) => part.name),
      ),
      unlistedKinds(
        'matrix_trust.own_identity',
        OwnNote.values.map((note) => note.name),
      ),
      // What a day has written.
      for (final (table, column) in const [
        ('matrix.box_client', 'k'),
        ('matrix.search_state', 'name'),
        ('matrix_search.meta', 'name'),
        ('matrix_trust.own_identity', 'name'),
        ('matrix_work.actions', 'kind'),
        ('matrix_work.shared', 'kind'),
        ('matrix_work.ended_chats', 'kind'),
        ('matrix_work.moved', 'name'),
        ('matrix_work.lanes', 'kind'),
        ('matrix_work.lane_columns', 'kind'),
        ('matrix_files.files', 'part'),
      ])
        if (table.split('.') case [final database, final name])
          unlistedKinds(
            table,
            await values(database, 'SELECT DISTINCT $column FROM $name'),
            isAll: const {
              'matrix.search_state',
              'matrix_search.meta',
            }.contains(table),
          ),
    ].nonNulls;
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('says what is wrong and what to do', () {
    final right = {
      for (final MapEntry(:key, :value) in keptTables['matrix_work']!.entries)
        key: value.columns.keys,
    };
    expect(unlistedIn('matrix_work', right), isNull);
    expect(
      unlistedIn('matrix_work', {
        ...right,
        'invented': ['a'],
        'moved': ['name', 'more'],
      }),
      allOf(
        contains('kept_tables.dart'),
        contains('table matrix_work.invented is not listed'),
        contains('column matrix_work.moved.more is not listed'),
      ),
    );
    expect(
      unlistedIn('matrix_work', {...right}..remove('moved')),
      contains('moved is listed, but not there'),
    );
    expect(unlistedKinds('matrix_work.moved', ['more']), contains('"more"'));
    for (final tables in keptTables.values) {
      for (final MapEntry(:key, :value) in tables.entries) {
        expect(value.why, isNotEmpty, reason: key);
        expect(value.goes, isNotEmpty, reason: key);
        expect(value.columns.values, isNot(contains('')), reason: key);
      }
    }
  });
}
