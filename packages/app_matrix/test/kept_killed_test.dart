// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Kills a real process while a workplace device deletes, and starts again. Once
// as the app does it, and at fewer points with databases that are not encrypted,
// so that every byte of their pages and journals can be looked at.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/file_store.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/disk_search.dart';
import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/kept_vault.dart';
import 'support/storage.dart';

const _bob = '@bob:example.test';
const _dan = '@dan-marmot:example.test';
const _other = '!marmot:example.test';

/// In everything that has to go, and in what stays.
const _gone = 'marmot';
const _left = 'badger';

void main() {
  late final Directory build;
  late FakeServer server;
  late Storage storage;
  late DateTime now;
  MatrixAccount? account;

  setUpAll(() async {
    await loadLibrary();
    build = Directory.systemTemp.createTempSync('killed-sweep-');
    final dart = '${Platform.environment['FLUTTER_ROOT']}/bin/dart';
    final result = await Process.run(dart, [
      'build', 'cli', '-t', 'test/support/killed_sweep.dart', //
      '-o', build.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
  tearDownAll(() => build.deleteSync(recursive: true));

  Future<void> open(Storage at, {Set<String>? chosen}) async =>
      account = await at.openAccount(
        profile: const WorkplaceProfile(KeptDays.seven),
        chosenChats: chosen,
        httpClient: server,
        now: () => now,
      );
  Future<void> close() async {
    await account?.close();
    account = null;
  }

  /// Two chats. In both somebody has written five days ago and today, with
  /// files and a draft.
  Future<void> fill({required bool isPlain}) async {
    server = FakeServer();
    storage = await Storage.temporary(isPlain: isPlain);
    now = DateTime.now();
    await open(storage, chosen: {roomId, _other});
    await account!.signInTo(server);
    Map<String, Object?> sent(Map<String, Object?> event, int days) => {
      ...event,
      'origin_server_ts': now
          .subtract(Duration(days: days))
          .millisecondsSinceEpoch,
    };
    final files = <(String, String), String>{};
    for (final (chat, word, people) in [
      (roomId, _left, [_bob]),
      (_other, _gone, [_bob, _dan]),
    ]) {
      final session = FakeDevice(
        people.last,
        'PHONE',
      ).shareSession(server, chat: chat);
      final events = [
        for (var i = 0; i < 20; i++)
          sent(session.message('$_gone old $i', sender: people.last), 5),
        for (var i = 0; i < 20; i++)
          sent(session.message('$word new $i', sender: people.last), 0),
      ];
      files[(chat, '${events.first['event_id']}')] = '$_gone old picture';
      files[(chat, '${events.last['event_id']}')] = '$word picture';
      server.pushOther('join', chat, {
        'state': {
          'events': [
            event('m.room.create', {}, stateKey: ''),
            for (final id in [userId, ...people]) member(id),
            encryption(),
          ],
        },
        'timeline': {
          'events': events,
          'limited': false,
          'prev_batch': 'before',
        },
      });
      await account!.saveDraft(chat, Draft('$word draft'));
    }
    await settle(server, account!.sdkClient! as MatrixClient);
    final store = await FileStore.open(
      await storage.open('matrix_files'),
      budget: FileStore.smallBudget,
    );
    store.accountOf = () => userId;
    for (final MapEntry(key: (chat, id), value: text) in files.entries) {
      await store.add((
        chatId: chat,
        messageId: id,
        part: AttachmentPart.full,
      ), Stream.value(utf8.encode(text * 1000)));
    }
    await store.close();
    await storage.isIndexed(account!);
    await close();
    // A third one that others have ended.
    await storage.inspect(
      'matrix_work',
      (db) => db.insert('ended_chats', {
        'chat_id': '!ended:example.test',
        'kind': 'removed',
        'name': '$_gone choir',
        'by_id': '@eve:example.test',
        'by_name': '$_gone eve',
        'reason': '$_gone reason',
        'time': now.millisecondsSinceEpoch,
      }),
    );
  }

  tearDown(() async {
    await close();
    storage.delete();
  });

  Future<Process> start(Storage at, String task, int point) =>
      Process.start('${build.path}/bundle/bin/killed_sweep', [
        Directory.current.path,
        at.directory.path,
        base64Encode(at.key.extractBytes()),
        task,
        '${now.millisecondsSinceEpoch}',
        '$point',
        if (at.isPlain) 'plain' else 'encrypted',
      ]);

  /// Once nobody has it open, the bytes of the files have none of [words]:
  /// neither rows nor what is left of them in pages and journals.
  void expectNone(Storage left, List<String> words, String when) {
    if (!left.isPlain) return;
    final marks = [for (final word in words) Mark(word, word)];
    expect(findOnDisk(left.directory, marks), isEmpty, reason: when);
  }

  /// Kills [task] at many points, and at some moments that are no point, and
  /// has [check] look at what is left each time.
  ///
  /// How many points there are differs from run to run: the search index works
  /// in a loop of its own, and does a step or not before the deletion stops it.
  /// So the first run does not say where the others end; each says it itself.
  Future<void> kill(
    String task,
    Future<void> Function(Storage left, String when) check,
  ) async {
    /// Null if it was killed, otherwise how many points it had.
    Future<int?> run(int point, String when, {int? moment}) async {
      final copy = storage.snapshot();
      final process = await start(copy, task, point);
      final said = process.stdout.transform(utf8.decoder).join();
      final errors = process.stderr.transform(utf8.decoder).join();
      if (moment != null) {
        await Future<void>.delayed(Duration(milliseconds: moment));
        process.kill(ProcessSignal.sigkill);
      }
      final code = await process.exitCode;
      expect(code, anyOf(0, -9), reason: '$when: ${await errors}');
      await check(copy, when);
      await close();
      copy.delete();
      return code == 0 ? int.parse(await said) : null;
    }

    final watch = Stopwatch()..start();
    var most = (await run(1 << 30, 'not killed'))!;
    final time = watch.elapsedMilliseconds;
    expect(most, greaterThan(15));

    final (at, between) = storage.isPlain ? (12, 5) : (40, 15);
    final step = max(1, most ~/ at);
    // Until a run has come to its end by itself and none had more points.
    for (var point = 0, isOver = false; !isOver || point < most;) {
      int? had;
      // A point that only some runs have is worth another try.
      for (var tries = 0; tries < 5; tries++) {
        had = await run(point, 'point $point');
        if (had == null) break;
        expect(had, lessThanOrEqualTo(point), reason: 'it was not killed');
        most = max(most, had);
      }
      isOver = had != null;
      point += step;
    }
    final random = Random(1);
    for (var i = 0; i < between; i++) {
      final moment = time ~/ 4 + random.nextInt(time * 3 ~/ 4);
      await run(1 << 30, '$moment ms', moment: moment);
    }
  }

  for (final isPlain in [false, true]) {
    group(isPlain ? 'in the bytes, killed' : 'killed', () {
      test('in the middle of what is too old', () async {
        await fill(isPlain: isPlain);
        now = now.add(const Duration(days: 3));
        server.isOnline = false;
        Map<String, int>? expected;
        await kill('sweep', (left, when) async {
          await open(left);
          expect(await left.traces('$_gone old'), isEmpty, reason: when);
          expect(
            await left.traces(_left),
            expected ??= await left.traces(_left),
          );
          expect(
            {for (final chat in account!.chats) chat.id},
            {roomId, _other},
          );
          expect(account!.draftOf(roomId)!.text, '$_left draft', reason: when);
          await account!.close();
          expectNone(left, ['$_gone old'], when);
        });
        expect(expected!.keys, containsAll(['box_events', 'pieces', 'shared']));
      });

      test('in the middle of taking a chat out', () async {
        await fill(isPlain: isPlain);
        // Without notes about states, which every start clears away.
        Future<Map<String, int>> all(Storage left) async =>
            (await left.traces(_gone))..remove('kept_events');
        final before = await all(storage);
        final stays = await storage.traces(_left);
        server.isOnline = false;
        var gone = 0;
        await kill(_other, (left, when) async {
          await open(left);
          if (account!.keptChats!.chosen.contains(_other)) {
            // Nothing of it goes before it is written down that it has to.
            expect(await all(left), before, reason: when);
          } else {
            gone++;
            expect(account!.keptChats!.chosen, {roomId});
            expect(await left.traces(_other), isEmpty, reason: when);
            expect(await left.traces(_dan), isEmpty, reason: when);
            expect(await left.traces('$_gone new'), isEmpty, reason: when);
            expect(await left.traces('$_gone draft'), isEmpty, reason: when);
          }
          expect(await left.traces(_left), stays, reason: when);
          expect(account!.draftOf(roomId)!.text, '$_left draft', reason: when);
          final isGone = !account!.keptChats!.chosen.contains(_other);
          await account!.close();
          if (isGone) {
            expectNone(left, [
              _other, _dan, '$_gone new', '$_gone draft', //
            ], when);
          }
        });
        expect(gone, greaterThan(isPlain ? 6 : 20));
      });

      test('in the middle of the end of a session', () async {
        await fill(isPlain: isPlain);
        var ended = 0;
        await kill('end', (left, when) async {
          server.isOnline = false;
          await open(left);
          if (account!.state == AccountState.signedOut) {
            ended++;
            for (final word in [_gone, _left, roomId, userId]) {
              expect(await left.traces(word), isEmpty, reason: '$when: $word');
            }
          } else {
            // The server had not said it yet. It says it again.
            expect(await left.traces(_left), isNotEmpty, reason: when);
            server.isOnline = true;
            server.validToken = null;
            await account!.reaches(AccountState.ended);
            expect(await left.traces(_left), isEmpty, reason: when);
          }
          await account!.close();
          expectNone(left, [_gone, _left, roomId, userId, _bob], when);
        });
        expect(ended, greaterThan(isPlain ? 3 : 10));
      });
    });
  }
}
