// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 15))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/identity_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/sharing.dart';
import '../support/storage.dart';

const _chat = '!first:example.org';
const _text = 'Grüße aus Köln – „später“ 🦊';

/// How often two devices write at once. The proof was 1,000 rounds.
final _rounds = int.parse(Platform.environment['SHARING_ROUNDS'] ?? '40');

/// With the pause of 1 to 5 seconds that the app is to use.
final _isSlow = Platform.environment['SHARING_PAUSE'] == 'real';

/// State that the devices of an account share, against a real server:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  setUpAll(loadLibrary);

  Future<OpenSSSS> unlock(Client client, String recoveryKey) async {
    await eventually(
      'the recovery key',
      () async => client.encryption!.ssss.defaultKeyId == null ? null : true,
    );
    return SharingKey.unlock(client, recoveryKey);
  }

  Future<SharingKey> readKey(Client client, String recoveryKey) async {
    await eventually(
      'the entry of the key',
      () async => client.accountData[sharedKeyType] == null ? null : true,
    );
    return (await SharingKey.read(client, await unlock(client, recoveryKey)))!;
  }

  SharingDevice sharing(
    Client client,
    SharingKey key, {
    DateTime Function() now = DateTime.now,
    bool readsFirst = true,
    bool isLean = false,
  }) {
    final device = SharingDevice(
      client,
      key,
      readsFirst: readsFirst,
      isLean: isLean,
      now: now,
      shortest: _isSlow
          ? const Duration(seconds: 1)
          : const Duration(milliseconds: 20),
      longest: _isSlow
          ? const Duration(seconds: 5)
          : const Duration(milliseconds: 100),
    );
    addTearDown(device.close);
    return device;
  }

  Future<Client> stock(String user) async {
    final client = await otherDevice(user);
    addTearDown(client.dispose);
    return client;
  }

  test('a second key of the secret storage works for a type of ours', () async {
    final name = await register('alice');
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    var alice = await storage.openAccount();
    addTearDown(() => alice.close());
    await alice.signInAs(name);
    await alice.reaches(AccountState.online);
    final recovery = await alice.createIdentity();

    final client = alice.sdkClient!;
    final secrets = client.encryption!.ssss;
    final defaultKey = secrets.defaultKeyId;
    final made = await SharingKey.create(
      client,
      await unlock(client, recovery),
    );
    // The recovery key stays the one that other apps ask for.
    expect(secrets.defaultKeyId, defaultKey);
    expect(made.id, isNot(defaultKey));
    final first = sharing(client, made)..change(_chat, _text);
    await first.exchange();
    expect(first.fault, isNull);

    // The server has it, and cannot read it.
    final raw = await client.getAccountData(client.userID!, first.type);
    expect(raw.keys, ['encrypted']);
    expect('$raw', isNot(contains('example.org')));

    // Read by a second device of ours, and by the unchanged SDK.
    final tablet = await signedIn(name);
    final phone = await stock(name);
    for (final other in [tablet.sdkClient!, phone]) {
      final key = await readKey(other, recovery);
      expect(key.id, made.id);
      expect((await sharing(other, key).readServer()).records[_chat]!.value, {
        'text': _text,
      });
    }

    // After a restart without the recovery key.
    await first.close();
    await alice.close();
    alice = await storage.openAccount();
    await alice.reaches(AccountState.online);
    final again = alice.sdkClient!;
    final kept = await SharingKey.kept(again);
    expect(kept!.bytes, made.bytes);
    final second = sharing(again, kept);
    await second.exchange();
    expect(second.texts, {_chat: _text});
    second.change(_chat, '$_text!');
    await second.exchange();
    final there = await readKey(tablet.sdkClient!, recovery);
    expect(
      (await sharing(
        tablet.sdkClient!,
        there,
      ).readServer()).records[_chat]!.value,
      {'text': '$_text!'},
    );
  });

  test('an old sharing key that the server brings back', () async {
    final name = await register('alice');
    final alice = await signedIn(name);
    final recovery = await alice.createIdentity();
    final client = alice.sdkClient!;
    final entry =
        '/user/${Uri.encodeComponent(client.userID!)}/account_data/'
        '$sharedKeyType';
    final server = RawUser.of(client);

    /// The entry as it was before another one replaced it.
    Future<void> bringBack(Object old) => server.call('PUT', entry, old);

    final unlocked = await unlock(client, recovery);
    final lost = await SharingKey.create(client, unlocked);
    final old = await server.call('GET', entry);

    // A new sharing key for the same recovery key.
    final next = await SharingKey.create(client, unlocked);
    expect(next.id, isNot(lost.id));
    expect((await SharingKey.kept(client))!.id, next.id);
    await bringBack(old);
    // The SDK drops what it kept as soon as the entry is another one.
    await eventually(
      'the end of the kept key',
      () async => await SharingKey.kept(client) == null ? true : null,
    );
    // A new device takes the old key and writes with it, and nothing tells it.
    // So this protects nobody; docs/prototypes/12 says what does.
    final tablet = (await signedIn(name)).sdkClient!;
    final taken = await readKey(tablet, recovery);
    expect(taken.bytes, lost.bytes);
    final device = sharing(tablet, taken)..change(_chat, _text);
    await device.exchange();
    expect(device.fault, isNull);
    final written = await client.getAccountData(client.userID!, device.type);
    expect((await lost.open(device.type, written)).records[_chat]!.value, {
      'text': _text,
    });

    // With a new recovery key too, the old entry opens for nobody who has only
    // the new one.
    final permit = IdentityPermit.identity(replaces: null, mayReplace: false);
    final newRecovery = await permit.run(
      () => client.encryption!.ssss.createKey(),
    );
    permit.end();
    final last = await SharingKey.create(client, newRecovery);
    final phone = (await signedIn(name)).sdkClient!;
    final opened = await eventually(
      'the new recovery key',
      () async => phone.encryption!.ssss.isKeyValid(newRecovery.keyId)
          ? phone.encryption!.ssss.open(newRecovery.keyId)
          : null,
    );
    await opened.unlock(
      recoveryKey: newRecovery.recoveryKey,
      postUnlock: false,
    );
    expect((await SharingKey.read(phone, opened))!.bytes, last.bytes);
    await bringBack(old);
    await eventually(
      'the old entry',
      () async =>
          jsonEncode(phone.accountData[sharedKeyType]?.content) ==
              jsonEncode(old)
          ? true
          : null,
    );
    expect(await SharingKey.read(phone, opened), isNull);
  });

  test('the key reaches a full device and never another', () async {
    final name = await register('alice');
    final alice = await signedIn(name);
    final recovery = await alice.createIdentity();
    final client = alice.sdkClient!;
    final key = await SharingKey.create(client, await unlock(client, recovery));

    // A program that does what it wants, with a database that can be searched.
    final folder = Directory.systemTemp.createTempSync('matrix-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final database = await databaseFactoryFfi.openDatabase(
      '${folder.path}/work.db',
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final work = await otherDevice(name, database: database);
    addTearDown(work.dispose);
    work.verificationMethods = {KeyVerificationMethod.emoji};
    final received = <String>[];
    final answered = <Object?>[];
    work.onToDeviceEvent.stream.listen((e) {
      received.add(e.type);
      if (e.type == EventTypes.SecretSend) {
        answered.add(e.content['request_id']);
      }
    });
    final comparison = await compare(alice, work);
    expect(comparison.asksOwner, isTrue);

    Future<Set<String>> found() async {
      await database.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      // Nothing is written meanwhile, so that no journal comes or goes.
      final parts = await database.transaction(
        (t) async => [
          for (final file in folder.listSync().whereType<File>())
            latin1.decode(file.readAsBytesSync()),
          for (final table in await t.query(
            'sqlite_master',
            where: "type = 'table'",
          ))
            for (final row in await t.query('"${table['name']}"'))
              for (final value in row.values)
                value is Uint8List ? latin1.decode(value) : '$value',
        ],
      );
      final texts = parts.join('\n');
      return spellings(key.bytes).where(texts.contains).toSet();
    }

    /// The ID of the request, once the other device has it.
    Future<Object?> ask() async {
      final seen = client.onToDeviceEvent.stream.firstWhere(
        (e) =>
            e.type == EventTypes.SecretRequest &&
            e.content['name'] == sharedKeyType,
      );
      final mine =
          work.userDeviceKeys[work.userID]!.deviceKeys[client.deviceID]!;
      await SharingKey.request(work, [mine]);
      return (await seen.timeout(const Duration(seconds: 30)))
          .content['request_id'];
    }

    /// An answer would leave before a message that is sent now.
    Future<void> nothingComes() async {
      received.clear();
      await ask();
      await client.sendToDeviceEncrypted(
        [client.userDeviceKeys[client.userID]!.deviceKeys[work.deviceID]!],
        'org.example.app.last',
        {},
      );
      await eventually(
        'the last message',
        () async => received.contains('org.example.app.last') ? true : null,
      );
      expect(received, isNot(contains(EventTypes.SecretSend)));
      expect(await SharingKey.kept(work), isNull);
      expect(await found(), isEmpty);
    }

    await nothingComes();
    await comparison.setOwner(isMine: false);
    await nothingComes();

    // Control: the same request and the same search after a yes.
    await alice.ownIdentity.setOwner(work.deviceID!, isMine: true);
    await ask();
    await eventually('the key', () => SharingKey.kept(work));
    expect(await found(), isNotEmpty);

    // Taken back: nothing more is sent. Answers to earlier requests, also those
    // the SDK makes by itself, can still be on their way.
    await alice.ownIdentity.setOwner(work.deviceID!, isMine: false);
    received.clear();
    final refused = await ask();
    expect(refused, isNotNull);
    await client.sendToDeviceEncrypted(
      [client.userDeviceKeys[client.userID]!.deviceKeys[work.deviceID]!],
      'org.example.app.last',
      {},
    );
    await eventually(
      'the last message',
      () async => received.contains('org.example.app.last') ? true : null,
    );
    expect(answered, isNot(contains(refused)));
  });

  test('a compared device gets the key and takes no other', () async {
    final name = await register('alice');
    final alice = await signedIn(name);
    final recovery = await alice.createIdentity();
    final client = alice.sdkClient!;
    final key = await SharingKey.create(client, await unlock(client, recovery));
    final tablet = await signedIn(name);
    await tablet.ownIdentity.shows(
      (s) => s.state == IdentityState.unconfirmed && s.hasOtherDevices,
    );
    final asked = alice.ownIdentity.requests.first;
    final started = await tablet.ownIdentity.compareDevice();
    final request = await asked;
    await request.accept();
    await started.reaches(ComparisonState.comparing);
    await request.reaches(ComparisonState.comparing);
    await started.answer(isSame: true);
    await request.answer(isSame: true);
    await request.reaches(ComparisonState.confirmed);
    await request.setOwner(isMine: true);
    await tablet.ownIdentity.shows((s) => s.isComplete);

    final there = tablet.sdkClient!;
    final mine =
        there.userDeviceKeys[there.userID]!.deviceKeys[client.deviceID]!;
    await eventually(
      'the entry of the key',
      () async => there.accountData[sharedKeyType] == null ? null : true,
    );

    // Made by the server and a device together: a key it knows, described as
    // ours. The description alone would let it pass.
    final foreign = Uint8List.fromList(List.filled(32, 7));
    final described = await SSSS.encryptAes(zeroStr, foreign, '');
    await RawUser.of(client).call(
      'PUT',
      '/user/${Uri.encodeComponent(client.userID!)}/account_data/'
          'm.secret_storage.key.forged',
      {
        'algorithm': 'm.secret_storage.v1.aes-hmac-sha2',
        'name': '$typePrefix.shared',
        'iv': described.iv,
        'mac': described.mac,
      },
    );
    await eventually(
      'the forged description',
      () => SharingKey.find(there, base64.encode(foreign)),
    );
    // Nobody was asked, so it counts for nothing.
    final arrived = there.onToDeviceEvent.stream.firstWhere(
      (e) => e.type == EventTypes.SecretSend,
    );
    await client.sendToDeviceEncrypted(
      [client.userDeviceKeys[client.userID]!.deviceKeys[there.deviceID]!],
      EventTypes.SecretSend,
      {'request_id': 'invented', 'secret': base64.encode(foreign)},
    );
    await arrived.timeout(const Duration(seconds: 30));
    expect(await SharingKey.kept(there), isNull);

    // A device that is confirmed but not a full one is never asked: together
    // with the server it could give us a key that both know.
    final work = await stock(name);
    work.verificationMethods = {KeyVerificationMethod.emoji};
    final received = <String>[];
    work.onToDeviceEvent.stream.listen((e) => received.add(e.type));
    await compare(alice, work);
    final other = await eventually('the third device', () async {
      final device =
          there.userDeviceKeys[there.userID]!.deviceKeys[work.deviceID];
      return device != null && device.verified ? device : null;
    });

    final watch = Stopwatch()..start();
    await SharingKey.request(there, [other, mine]);
    final got = await eventually('the key', () => SharingKey.kept(there));
    // What docs/prototypes/12 says.
    // ignore: avoid_print
    print('the key came after ${watch.elapsedMilliseconds} ms');
    expect(got.bytes, key.bytes);
    await there.sendToDeviceEncrypted([other], 'org.example.app.last', {});
    await eventually(
      'the last message',
      () async => received.contains('org.example.app.last') ? true : null,
    );
    expect(received, isNot(contains(EventTypes.SecretRequest)));
  });

  test(
    'waiting for an entry has an end, whatever another device does',
    () async {
      final name = await register('alice');
      final alice = await signedIn(name);
      final recovery = await alice.createIdentity();
      final client = alice.sdkClient!;
      final key = await SharingKey.create(
        client,
        await unlock(client, recovery),
      );
      final phone = await stock(name);
      await eventually(
        'the key at the phone',
        () async => phone.encryption!.ssss.isKeyValid(key.id) ? true : null,
      );
      final handle = phone.encryption!.ssss.open(key.id);
      await handle.setPrivateKey(key.bytes);

      // As soon as the entry has come back, there is that of another device.
      const type = '$typePrefix.shared.test';
      BasicEvent? mine;
      late final StreamSubscription<void> news;
      news = phone.onSync.stream
          .expand((sync) => sync.accountData ?? const <BasicEvent>[])
          .where((e) => e.type == type)
          .listen((e) {
            if (mine != null) return;
            mine = e;
            scheduleMicrotask(
              () => phone.accountData[type] = BasicEvent(
                type: type,
                content: const {'encrypted': <String, Object?>{}},
              ),
            );
          });
      addTearDown(news.cancel);
      var isOver = false;
      final stored = handle
          .store(type, 'text')
          .whenComplete(() => isOver = true);
      await eventually('the entry', () async => mine);
      await Future<void>.delayed(const Duration(seconds: 5));
      // If this fails after an update of the SDK, the fault is repaired there.
      expect(isOver, isFalse, reason: 'the loop of the SDK has an end now');
      // Only so that the test can end. The loop looks again after a sync, and
      // without news the server answers one only after half a minute.
      phone.accountData[type] = mine!;
      await client.setAccountData(client.userID!, '$typePrefix.wake', {});
      await stored.timeout(const Duration(seconds: 40));

      // Ours does not wait for the sync at all.
      final device = sharing(client, key)..change(_chat, 'text');
      final other = sharing(phone, key)..change('!second:example.org', 'other');
      await Future.wait([device.exchange(), other.exchange()])
          .timeout(const Duration(seconds: 10));
    },
  );

  for (final readsFirst in [true, false]) {
    test('two devices that write at once end equal, '
        '${readsFirst ? 'after reading' : 'without reading'}', () async {
      final name = await register('alice');
      final alice = await signedIn(name);
      final recovery = await alice.createIdentity();
      final tablet = await signedIn(name);
      final client = alice.sdkClient!;
      final key = await SharingKey.create(
        client,
        await unlock(client, recovery),
      );
      // Both clocks go on by three minutes with every round. That of the second
      // device is a minute behind for eight rounds, and then a minute ahead.
      final start = DateTime.now();
      var round = 0;
      final a = sharing(
        client,
        key,
        now: () => start.add(Duration(minutes: 3 * round)),
        readsFirst: readsFirst,
        isLean: !readsFirst,
      );
      final b = sharing(
        tablet.sdkClient!,
        await readKey(tablet.sdkClient!, recovery),
        now: () => start.add(
          Duration(minutes: 3 * round + ((round ~/ 8).isEven ? -1 : 1)),
        ),
        readsFirst: readsFirst,
        isLean: !readsFirst,
      );
      final devices = [a, b];

      String of(Iterable<SharedRecord> records) {
        final list = [for (final record in records) jsonEncode(record.toJson())]
          ..sort();
        return list.join('\n');
      }

      Future<bool> isSettled() async {
        if (!devices.every((d) => d.isAtRest)) return false;
        final all = [
          for (final device in devices)
            of(device.rows.values.map((r) => r.record)),
          of((await a.readServer()).records.values),
        ];
        return all.toSet().length == 1 && devices.every((d) => d.isAtRest);
      }

      final counts = <int, int>{};
      var kept = 0;
      final winners = <String, int>{};
      final watch = Stopwatch()..start();
      for (; round < _rounds; round++) {
        final before = a.writes + b.writes;
        final isForced = round.isEven;
        final chat = '!chat${round ~/ 8 % 10}:example.org';
        final own = '!own${round ~/ 8 % 10}:example.org';
        final kind = round ~/ 2 % 4;
        final [textA, textB] = ['Käthe $round', 'Jörg $round'];
        switch (kind) {
          case 0: // different drafts
            a.change(chat, textA);
            b.change(own, textB);
          case 1: // the same
            a.change(chat, textA);
            b.change(chat, textB);
          case 2: // one is sent while the other goes on writing
            a.change(chat, null);
            b.change(chat, textB);
          case 3: // several
            for (var i = 0; i < 3; i++) {
              a.change('!a$i:example.org', '$textA $i');
              b.change('!b$i:example.org', '$textB $i');
            }
        }
        if (isForced) {
          // Both have read before either writes.
          var waiting = 2;
          final go = Completer<void>();
          for (final device in devices) {
            device.beforeWrite = () {
              device.beforeWrite = null;
              if (--waiting == 0) go.complete();
              return go.future;
            };
          }
        }
        await Future.wait([a.exchange(), b.exchange()]);
        final end = DateTime.now().add(const Duration(seconds: 30));
        while (!await isSettled()) {
          if (DateTime.now().isAfter(end)) {
            fail(
              'round $round of kind $kind did not settle: ${a.fault} ${b.fault}',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect([a.fault, b.fault], [null, null]);

        switch (kind) {
          case 0:
            expect(a.texts[chat], textA);
            expect(a.texts[own], textB);
          case 1 || 2:
            final winner = a.texts[chat];
            final lost = {
              for (final device in devices)
                for (final other in device.rows[chat]?.others ?? const [])
                  other.value!['text'],
            };
            // The later clock wins, also over a deletion.
            final isFirst = (round ~/ 8).isEven;
            expect(winner, isFirst ? (kind == 1 ? textA : null) : textB);
            winners.update(
              kind == 1
                  ? 'the ${isFirst ? 'first' : 'second'} device'
                  : (isFirst ? 'the deletion' : 'the text'),
              (n) => n + 1,
              ifAbsent: () => 1,
            );
            for (final text in [if (kind == 1) textA, textB]) {
              if (text == winner) continue;
              expect(lost, contains(text), reason: 'round $round');
              kept++;
            }
          case 3:
            for (var i = 0; i < 3; i++) {
              expect(a.texts['!a$i:example.org'], '$textA $i');
              expect(a.texts['!b$i:example.org'], '$textB $i');
            }
        }
        for (final device in devices) {
          for (final row in device.rows.values.toList()) {
            for (final other in row.others) {
              device.rows[row.record.key] = device.rows[row.record.key]!
                  .without(other);
            }
          }
        }
        counts.update(
          a.writes + b.writes - before,
          (n) => n + 1,
          ifAbsent: () => 1,
        );
      }
      watch.stop();
      final before = a.writes + b.writes;
      await Future<void>.delayed(const Duration(seconds: 10));
      expect(a.writes + b.writes, before);
      expect(await isSettled(), isTrue);
      final sorted = counts.keys.toList()..sort();
      // What docs/prototypes/12 says.
      // ignore: avoid_print
      print(
        '$_rounds rounds in ${watch.elapsed.inSeconds} s, writes: '
        '${[for (final n in sorted) '$n in ${counts[n]}'].join(', ')}, '
        'losing drafts kept: $kept, won: $winners',
      );
      expect(winners.length, 4);
      // Both write once; in a collision whoever was written over writes again.
      expect(sorted.last, lessThanOrEqualTo(6));
    });
  }

  // The form of the build plan, first in the list, needs more than 5 MB; see
  // docs/prototypes/12. It is measured with the 1,000 rounds. What has to stay
  // small is the last one.
  for (final (readsFirst, isLean, isFull) in [
    if (_rounds >= 1000) ...[
      (true, false, false),
      (false, false, false),
      (true, true, false),
    ],
    (false, true, false),
    (false, true, true),
  ]) {
    test('a day of drafts, reads first: $readsFirst, lean: $isLean, '
        'full: $isFull', () async {
      final name = await register('alice');
      final lines = [await _Line.open(), await _Line.open()];
      final alice = await signedIn(name, server: lines[0].address);
      final recovery = await alice.createIdentity();
      final tablet = await signedIn(name, server: lines[1].address);
      final client = alice.sdkClient!;
      final key = await SharingKey.create(
        client,
        await unlock(client, recovery),
      );
      final a = sharing(client, key, readsFirst: readsFirst, isLean: isLean);
      final b = sharing(
        tablet.sdkClient!,
        await readKey(tablet.sdkClient!, recovery),
        readsFirst: readsFirst,
        isLean: isLean,
      );

      const words =
          'Schöne Grüße, ich schreibe dir später noch ausführlicher. ';
      final text = (words * 6).substring(0, 300);
      String chat(int i) => '!${'$i'.padLeft(18, 'x')}:example.org';

      Future<void> write(String id, String? text) async {
        a.change(id, text);
        await a.exchange();
        await eventually(
          'the draft there',
          () async =>
              b.isAtRest && b.rows[id]?.record.stamp == a.rows[id]!.record.stamp
              ? true
              : null,
        );
      }

      /// Writes [drafts] that are begun, continued once and sent.
      Future<void> day(String what, int first, int drafts) async {
        final start = [for (final line in lines) line.bytes];
        final writes = a.writes + b.writes;
        for (var i = first; i < first + drafts; i++) {
          await write(chat(i), text.substring(0, 150));
          await write(chat(i), text);
          await write(chat(i), null);
        }
        expect([a.fault, b.fault], [null, null]);
        final used = [
          for (final (i, line) in lines.indexed) line.bytes - start[i],
        ];
        // What docs/prototypes/12 says.
        // ignore: avoid_print
        print(
          '$what: ${a.writes + b.writes - writes} writes, bytes here ${used[0]}, '
          'there ${used[1]}, state '
          '${utf8.encode(fill(await a.readServer())).length}',
        );
        if (first == 100 && isLean && !readsFirst) {
          expect(used, everyElement(lessThan(5000000)));
        }
      }

      for (var i = 0; i < 10; i++) {
        a.change(chat(i), text);
      }
      await a.exchange();
      int size() => utf8
          .encode(
            jsonEncode(
              SharedState(
                records: {
                  for (final row in a.rows.values) row.record.key: row.record,
                },
              ).toJson(),
            ),
          )
          .length;
      if (isFull) {
        // Sent drafts are listed for 90 days, so that other devices hear of
        // them. With so many the state has 12 KiB for the whole day.
        var next = 600;
        Future<void> sendUntil(int bytes) async {
          for (; size() < bytes; next++) {
            for (final value in [text, null]) {
              a.change(chat(next), value);
              await a.exchange();
            }
          }
        }

        await sendUntil(8300);
        expect(utf8.encode(fill(await a.readServer())).length, 12288);
        await day('ordinary day with a state of 12 KiB', 100, 40);
        expect(utf8.encode(fill(await a.readServer())).length, 12288);
        await sendUntil(12288);
        // What docs/prototypes/12 says.
        // ignore: avoid_print
        print('12 KiB hold 10 drafts and ${a.rows.length - 11} sent ones');
        return;
      }
      await day('ordinary day', 100, 40);
      if (_rounds < 1000) return;
      await day('heaviest day', 200, 80);
      for (var i = 300; i < 420; i++) {
        a.change(chat(i), text);
      }
      await a.exchange();
      for (var i = 300; i < 420; i++) {
        a.change(chat(i), null);
      }
      await a.exchange();
      await day('ordinary day after 240 sent drafts', 500, 40);
    });
  }
}

/// A line to the server that counts what goes through, in both directions.
final class _Line {
  _Line._(this._server);

  static Future<_Line> open() async {
    // Below the ports that the system gives away by itself.
    for (var port = 28330; ; port++) {
      try {
        final server = await ServerSocket.bind('127.0.0.1', port);
        final line = _Line._(server);
        addTearDown(server.close);
        server.listen(line._join);
        return line;
      } on SocketException {
        if (port == 28350) rethrow;
      }
    }
  }

  final ServerSocket _server;
  var bytes = 0;
  String get address => 'http://127.0.0.1:${_server.port}';

  Future<void> _join(Socket here) async {
    final to = Uri.parse(homeserver!);
    final there = await Socket.connect(to.host, to.port);
    void pass(Socket from, Socket to) {
      to.done.ignore();
      from.listen(
        (data) {
          bytes += data.length;
          to.add(data);
        },
        onError: (_) => to.destroy(),
        onDone: to.destroy,
      );
    }

    pass(here, there);
    pass(there, here);
  }
}
