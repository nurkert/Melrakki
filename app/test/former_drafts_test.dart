// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The drafts of an earlier version move from one database file to another. A
// real process is killed at every point on the way.
import 'dart:convert';
import 'dart:io';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/former_drafts.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app_core/app_core.dart';
import 'package:app_vault/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart' hide anna;
import 'support/killed_move.dart';

/// As the version before has written them.
const former = {
  'draft:!a:example.test': 'Half a sentence',
  'draftFor:!a:example.test': r'reply $answered',
  'draft:!b:example.test': 'Old words, better',
  'draftFor:!b:example.test': r'edit $edited',
  'draftBehind:!b:example.test': 'A thought behind it',
  'draftBehindFor:!b:example.test': r'reply $behind',
  'draft:!c:example.test': 'Just a text\nof two lines',
  // Everything was deleted out of the field.
  'draftFor:!d:example.test': r'edit $emptied',
  'draftBehind:!d:example.test': 'It waits',
  // An answer that nobody has begun to write.
  'draftFor:!e:example.test': r'reply $answered',
};

const moved = {
  '!a:example.test': Draft('Half a sentence', replyTo: r'$answered'),
  '!b:example.test': Draft(
    'Old words, better',
    editOf: r'$edited',
    behind: Draft('A thought behind it', replyTo: r'$behind'),
  ),
  '!c:example.test': Draft('Just a text\nof two lines'),
  '!d:example.test': Draft('', editOf: r'$emptied', behind: Draft('It waits')),
  '!e:example.test': Draft('', replyTo: r'$answered'),
};

/// Not a text, and it stays. A recording is a draft for a person, too.
const others = {
  'account': anna,
  'open_chat': '!a:example.test',
  'voice:!a:example.test':
      '{"chat":"!a:example.test","ms":1200,"waveform":[1,2],"bytes":"AAEC"}',
  'voice:!c:example.test': '{"chat":"!c:example.test"}',
};

/// A draft in the table of the first version. The app never wrote there.
const inTable = Draft('From the table', replyTo: r'$x');
const tableChat = '!t:example.test';

void main() {
  late Directory folder;
  late SecureKey key;
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('former-');
    key = await testKey();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<T> within<T>(
    Directory at,
    Future<T> Function(Database main, Database work) work,
  ) async {
    final files = [
      for (final name in [mainFile, workFile])
        await EncryptedDatabase.open('${at.path}/$name.db', key),
    ];
    try {
      return await work(files.first, files.last);
    } finally {
      for (final file in files) {
        await file.close();
      }
    }
  }

  /// Both files as the version before has left them.
  Future<void> writeFormer() => within(folder, (main, work) async {
    await main.execute(
      'CREATE TABLE local '
      '(name TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL) WITHOUT ROWID',
    );
    for (final MapEntry(key: name, :value) in {...former, ...others}.entries) {
      await main.insert('local', {'name': name, 'value': value});
    }
    for (final statement in [
      'CREATE TABLE drafts ('
          'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
          'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
          'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
          'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
          'text TEXT NOT NULL, reply_to TEXT, edit_of TEXT, '
          'UNIQUE (account_id, chat_id))',
      'CREATE TABLE actions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
          'id TEXT NOT NULL UNIQUE, chat_id TEXT NOT NULL, '
          'kind TEXT NOT NULL, target TEXT NOT NULL, value TEXT, '
          'has_failed INTEGER NOT NULL)',
      'CREATE TABLE asked_chats (chat_id TEXT PRIMARY KEY, name TEXT)',
      'CREATE TABLE ended_chats (chat_id TEXT PRIMARY KEY, '
          'kind TEXT NOT NULL, name TEXT, by_id TEXT NOT NULL, '
          'by_name TEXT NOT NULL, reason TEXT, time INTEGER NOT NULL)',
      'INSERT INTO drafts (account_id, chat_id, version, changed_at, '
          "device_id, is_deleted, text, reply_to) VALUES ('$anna', "
          "'$tableChat', 1, 1000, 'PHONE', 0, '${inTable.text}', "
          "'${inTable.replyTo}')",
      'PRAGMA user_version = 1',
    ]) {
      await work.execute(statement);
    }
  });

  Future<Map<String, String>> valuesOf(Database main) async => {
    for (final row in await main.query('local'))
      row['name']! as String: row['value']! as String,
  };

  /// Every draft is there once, whatever happened before.
  Future<void> expectMoved(Database main, Database work) async {
    final (store, drafts) = await startWith(main, work);
    expect(drafts.draftsOf(anna), {...moved, tableChat: inTable});
    await store.close();
    await drafts.close();
    expect(await valuesOf(main), others);
    final rows = await work.query('shared');
    expect(rows, hasLength(moved.length + 1));
    for (final row in rows) {
      expect(row['version'], 1, reason: 'written once');
      expect(row['others'], isNull, reason: 'and not twice');
    }
  }

  test('they move with their answer, edit and the text behind', () async {
    await writeFormer();
    await within(folder, expectMoved);
    // A second start changes nothing.
    await within(folder, expectMoved);
  });

  test('what was written since is not lost to an older text', () async {
    await writeFormer();
    await within(folder, (main, work) async {
      final (store, drafts) = await startWith(main, work);
      await drafts.saveDraft(anna, '!a:example.test', const Draft('Newer'));
      await drafts.saveDraft(anna, '!c:example.test', null);
      await store.close();
      await drafts.close();
      // As if the first file could not be cleared.
      for (final MapEntry(key: name, :value) in former.entries) {
        await main.insert('local', {'name': name, 'value': value});
      }
    });
    await within(folder, (main, work) async {
      final (store, drafts) = await startWith(main, work);
      expect(drafts.draftOf(anna, '!a:example.test'), const Draft('Newer'));
      expect(drafts.draftOf(anna, '!c:example.test'), isNull);
      await store.close();
      await drafts.close();
      expect(await valuesOf(main), others);
    });
  });

  test('they stay where they are if they cannot be stored', () async {
    await writeFormer();
    await within(folder, (main, _) async {
      final store = await LocalStore.open(main);
      await expectLater(
        moveFormerDrafts(store, (_) => throw StateError('full')),
        throwsStateError,
      );
      await store.close();
      expect(await valuesOf(main), {...former, ...others});
    });
  });

  test('a text that waits behind nothing is not lost', () async {
    await within(folder, (main, _) async {
      final store = await LocalStore.open(main);
      store
        ..['draft:a'] = 'later'
        ..['draftFor:a'] = 'unknown thing of a newer version'
        ..['draftBehind:a'] = 'first'
        ..['draftBehindFor:a'] = 'reply x';
      late Map<String, Draft> all;
      await moveFormerDrafts(store, (drafts) async => all = drafts);
      expect(all, {'a': const Draft('first\nlater', replyTo: 'x')});
      await store.close();
    });
  });

  group('killed', () {
    late final Directory build;
    setUpAll(() async {
      build = Directory.systemTemp.createTempSync('killed-move-');
      final dart = '${Platform.environment['FLUTTER_ROOT']}/bin/dart';
      final result = await Process.run(dart, [
        'build', 'cli', '-t', 'test/support/killed_move.dart', //
        '-o', build.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    });
    tearDownAll(() => build.deleteSync(recursive: true));

    test('at every point of the move, every draft is there once', () async {
      await writeFormer();
      // In which file the drafts were when it was killed.
      var before = 0;
      var inBoth = 0;
      var after = 0;
      for (var point = 0; ; point++) {
        final copy = Directory.systemTemp.createTempSync('former-');
        try {
          for (final file in folder.listSync().whereType<File>()) {
            file.copySync('${copy.path}/${file.uri.pathSegments.last}');
          }
          final process = await Process.run(
            '${build.path}/bundle/bin/killed_move',
            [copy.path, base64Encode(key.extractBytes()), '$point'],
          );
          expect(
            process.exitCode,
            anyOf(0, -9),
            reason: '${process.stdout}${process.stderr}',
          );
          await within(copy, (main, work) async {
            final values = await valuesOf(main);
            final isLeft = values.keys.any(former.containsKey);
            if (isLeft) expect(values, {...former, ...others});
            final tables = await work.query(
              'sqlite_master',
              where: "name = 'moved'",
            );
            final isMoved =
                tables.isNotEmpty && (await work.query('moved')).isNotEmpty;
            expect(isLeft || isMoved, isTrue);
            if (!isMoved) before++;
            if (isMoved && isLeft) inBoth++;
            if (isMoved && !isLeft) after++;
            await expectMoved(main, work);
          });
          if (process.exitCode == 0) break;
        } finally {
          copy.deleteSync(recursive: true);
        }
      }
      // The steps of the table and one statement for each draft. Then one for
      // each value that goes.
      expect(before, greaterThan(moved.length + 5));
      expect(inBoth, greaterThan(former.length));
      expect(after, greaterThan(0));
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  testWidgets('the app opens with them in the field', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final answered = message('something');
    app.newAccount = () => FakeAccount(
      chats: [chat('a', name: 'Ben Brandt')],
      messages: {
        'a': [answered],
      },
    );
    await app.start();
    await app.unlock();
    (app.phase as Unlocked).content.read(localStoreProvider)
      ..['draft:a'] = 'half a thought'
      ..['draftFor:a'] = 'reply ${answered.id}'
      ..['open_chat'] = 'a';
    await app.lock();
    expect(app.account.calls, isNot(contains('moveDrafts')));
    await app.unlock();
    expect(find.text('half a thought'), findsOneWidget);
    final content = (app.phase as Unlocked).content;
    expect(content.read(draftsProvider).targetOf('a')?.messageId, answered.id);
    expect(content.read(localStoreProvider).namesWith('draft'), isEmpty);
    // The next start has nothing to do.
    await app.lock();
    await app.unlock();
    expect(app.account.calls, isNot(contains('moveDrafts')));
    expect(find.text('half a thought'), findsOneWidget);
  });

  testWidgets('those of another account are not taken over', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.newAccount = () => FakeAccount(chats: [chat('a', name: 'Ben Brandt')]);
    await app.start();
    await app.unlock();
    (app.phase as Unlocked).content.read(localStoreProvider)
      ..['draft:a'] = 'of somebody else'
      ..['account'] = '@other:example.test'
      ..['open_chat'] = 'a';
    await app.lock();
    await app.unlock();
    expect(app.account.calls, isNot(contains('moveDrafts')));
    expect(app.account.drafts, isEmpty);
    final store = (app.phase as Unlocked).content.read(localStoreProvider);
    expect(store.namesWith('draft'), isEmpty);
  });

  testWidgets('the app does not open without them', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    FakeAccount next({bool fails = false}) {
      final account = FakeAccount(chats: [chat('a', name: 'Ben Brandt')]);
      if (fails) account.failure = AccountFailure.unexpected;
      return account;
    }

    app.newAccount = next;
    await app.start();
    await app.unlock();
    (app.phase as Unlocked).content.read(localStoreProvider)
      ..['draft:a'] = 'half a thought'
      ..['open_chat'] = 'a';
    await app.lock();
    app.newAccount = () => next(fails: true);
    await app.unlock();
    expect(app.phase, isA<AccountNotOpened>());
    expect(app.account.isClosed, isTrue);
    app.newAccount = next;
    await app.press('Try again');
    await app.until(() => app.phase is Unlocked);
    expect(find.text('half a thought'), findsOneWidget);
    expect(find.byType(EditableText), findsWidgets);
  });
}
