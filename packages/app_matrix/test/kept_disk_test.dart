// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What a workplace device leaves on the disk while its server says everything
// about every chat, looked for in the bytes of the files. The databases are
// opened without encryption for that, so that every page and journal can be
// read as somebody with the key could. The same search has to find everything
// on a device of the user's own, or it proves nothing.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/disk_search.dart';
import 'support/fake_server.dart';
import 'support/kept_day.dart';
import 'support/storage.dart';

const _workplace = WorkplaceProfile(KeptDays.one);
const _personal = PersonalProfile();

/// What the program for the search has to find of each spelling.
Map<Spelling, List<List<int>>> _written(String text) => {
  Spelling.utf8: [utf8.encode(text), utf8.encode('x${text.toUpperCase()}y')],
  Spelling.utf16: [
    [
      for (final unit in text.codeUnits) ...[unit & 0xFF, unit >> 8],
    ],
    [
      for (final unit in text.codeUnits) ...[unit >> 8, unit & 0xFF],
    ],
  ],
  Spelling.base64: [
    for (final before in ['', '1', '12'])
      for (final codec in [base64, base64Url])
        ascii.encode(codec.encode(utf8.encode('$before$text!?'))),
  ],
  Spelling.escaped: [
    ascii.encode(utf8.encode(text).map((b) => '%${_hex(b)}').join()),
    ascii.encode(
      utf8.encode(text).map((b) => '%${_hex(b).toUpperCase()}').join(),
    ),
    ascii.encode(text.codeUnits.map((u) => '\\u${_hex(u, 4)}').join()),
    // Within JSON or an address once more.
    ascii.encode(text.codeUnits.map((u) => '\\\\u${_hex(u, 4)}').join()),
    ascii.encode(utf8.encode(text).map((b) => '%25${_hex(b)}').join()),
  ],
  Spelling.hex: [
    ascii.encode(utf8.encode(text).map(_hex).join()),
    ascii.encode(utf8.encode(text).map(_hex).join().toUpperCase()),
  ],
};

String _hex(int value, [int width = 2]) =>
    value.toRadixString(16).padLeft(width, '0');

void main() {
  setUpAll(loadLibrary);

  group('the search', () {
    test('finds every spelling of a word and of what begins with it', () {
      for (final word in Word.values) {
        for (final stem in [word.plain, word.other]) {
          final written = _written('${stem}text');
          expect(written.keys, Spelling.values);
          for (final MapEntry(key: spelling, value: ways) in written.entries) {
            for (final way in ways) {
              final hay = Haystack([0, 0xFF, ...way, 7]);
              for (final mark in [
                Mark('stem', stem),
                Mark('all', '${stem}text'),
              ]) {
                expect(
                  hay.spellingsOf(mark),
                  contains(spelling),
                  reason: '$stem ${latin1.decode(way)}',
                );
                expect(hay.has(mark), isTrue);
              }
              for (final other in Word.values.where((w) => w != word)) {
                expect(other.marks.where(hay.has), isEmpty);
              }
            }
          }
        }
      }
    });

    test('finds a key as it is, in base64 and in hex', () {
      final key = [for (var i = 0; i < 32; i++) 251 - i * 7];
      final mark = Mark.bytes('key', key);
      for (final (way, spelling) in [
        (key, Spelling.utf8),
        (ascii.encode(base64.encode(key)), Spelling.base64),
        (ascii.encode(base64Url.encode(key)), Spelling.base64),
        (ascii.encode(key.map((b) => _hex(b & 0xFF)).join()), Spelling.hex),
      ]) {
        expect(Haystack([1, ...way, 2]).spellingsOf(mark), {spelling});
      }
    });

    test('looks into every file and at its name', () {
      final folder = Directory.systemTemp.createTempSync('search-');
      addTearDown(() => folder.deleteSync(recursive: true));
      Directory('${folder.path}/deep').createSync();
      File('${folder.path}/deep/a').writeAsStringSync('some vnbadger here');
      File('${folder.path}/bfmarten.txt').writeAsStringSync('nothing');
      expect(
        findOnDisk(folder, [for (final word in Word.values) ...word.marks]),
        {
          'fresh plain': {'deep/a utf8'},
          'gone plain': {'the name of a file: utf8'},
        },
      );
      expect(missedOnDisk(folder, Word.fresh.marks), {'fresh'});
    });
  });

  test('the databases here are written as those of the app', () async {
    Future<Map<String, Object?>> settings({required bool isPlain}) async {
      final storage = await Storage.temporary(isPlain: isPlain);
      addTearDown(storage.delete);
      return storage.inspect('matrix', (db) async {
        return {
          for (final name in const [
            'journal_mode', 'secure_delete', 'temp_store', 'auto_vacuum', //
            'synchronous', 'page_size', 'encoding', 'wal_autocheckpoint',
            'journal_size_limit', 'cipher_status',
          ])
            name: (await db.rawQuery('PRAGMA $name')).single.values.single
                .toString(),
        };
      });
    }

    final ours = await settings(isPlain: false);
    expect(ours, containsPair('secure_delete', '1'));
    expect(ours, containsPair('cipher_status', '1'));
    expect(await settings(isPlain: true), ours);
  });

  /// A folder without what the test does not look at, once it is over.
  Future<KeptDay> begin(
    DeviceProfile profile, {
    bool isPlain = true,
    bool saysAll = true,
  }) async {
    final storage = await Storage.temporary(isPlain: isPlain);
    addTearDown(storage.delete);
    final day = KeptDay(storage, profile, saysAll: saysAll);
    addTearDown(day.close);
    await day.open();
    return day;
  }

  /// Lives the day of [day]. [look] is called at each moment, with the words
  /// that may be on the disk of a workplace device by then.
  Future<void> live(
    KeptDay day,
    void Function(String when, Set<Word> allowed) look,
  ) async {
    const all = {Word.out, Word.old, Word.fresh, Word.gone};
    await day.signIn();
    look('after the first answer', {});
    await day.choose();
    look('with two chats', {Word.out, Word.old, Word.fresh});
    await day.use();
    await day.regret(() => look('while it is used', all));
    look('after a day of use', all);
    await day.close();
    look('locked', {Word.out, Word.old, Word.fresh});
    await day.wakeUp();
    look('the next morning', {Word.out, Word.fresh});
    await day.takeOut();
    look('after a chat was taken out', {Word.fresh});
    await day.goOn();
    look('while the server goes on about it', {Word.fresh});
    await day.end();
    look('signed out from elsewhere', {});
    await day.close();
    look('locked after that', {});
  }

  test('a workplace device has no word that it should not', () async {
    final day = await begin(_workplace);
    final folder = day.storage.directory;
    await live(day, (when, allowed) {
      // What a kill at this moment would leave is what is there now.
      final found = findOnDisk(folder, [
        for (final word in Word.values)
          if (!allowed.contains(word)) ...word.marks,
        // No word: the key of messages in a chat that is not there.
        for (final marks in [
          day.said,
          if (!allowed.contains(Word.out)) day.saidOut,
        ])
          ...marks.values.where((mark) => mark.text == null),
        if (!allowed.contains(Word.fresh)) ...[
          Mark('the staying chat', roomId),
          Mark('the staying person', KeptDay.bob),
        ],
        if (when == 'signed out from elsewhere' || when.endsWith('that')) ...[
          Mark('the user', userId),
          Mark('the token', 'xinvented-token'),
          for (final id in day.ownIds) Mark('the session', id),
        ],
      ]);
      if (found.isEmpty) return;
      // Which one it is.
      final exactly = findOnDisk(folder, [
        ...day.said.values,
        ...day.saidOut.values,
      ]);
      fail('$when, a workplace device has $found\nwhich may be $exactly');
    });
  });

  test('a device of the user has all of it, so the search can find', () async {
    final day = await begin(_personal);
    final folder = day.storage.directory;
    await live(day, (when, allowed) {
      if (when.startsWith('locked after')) return;
      final isEnded = when.startsWith('signed out');
      expect(
        missedOnDisk(folder, [
          for (final word in Word.values)
            if (word != Word.gone || when == 'while it is used') ...word.marks,
          for (final MapEntry(:key, :value) in {
            ...day.said,
            ...day.saidOut,
          }.entries)
            // Asked for again after the next sign-in, so the SDK drops it.
            if (!isEnded || !_ofSession.contains(key.split(' ').last)) value,
        ]),
        isEmpty,
        reason: when,
      );
    });
    // Every kind of thing that a chat has, or the day proves little.
    expect(day.said.length, greaterThan(35));
    expect(day.saidOut.length, greaterThan(25));
  });

  test('nothing is kept for a chat that is not there', () async {
    final day = await begin(_workplace);
    await day.signIn();
    await day.choose();
    final account = day.account;
    const late = Draft('typed too late');
    // The field of a chat closes only after the chat is gone.
    await account.saveDraft(KeptDay.outRoom, const Draft('typed before'));
    account.saveDraft(KeptDay.outRoom, late).ignore();
    await account.keptChats!.remove(KeptDay.outRoom, loseUnsent: true);
    for (final chat in [KeptDay.outRoom, KeptDay.neverRoom]) {
      await expectLater(
        account.saveDraft(chat, late),
        throwsA(isA<AccountException>()),
      );
      expect(account.draftOf(chat), isNull);
      // Clearing the field is no text.
      await account.saveDraft(chat, null);
    }
    await account.moveDrafts({
      KeptDay.neverRoom: late,
      roomId: const Draft('taken over'),
    });
    expect(account.draftOf(roomId)?.text, 'taken over');
    await day.close();
    final marks = [
      Mark('late', 'typed too late'),
      Mark('before', 'typed before'),
      ...Word.never.marks,
      ...Word.out.marks,
    ];
    final folder = day.storage.directory;
    expect(findOnDisk(folder, marks), isEmpty);

    // An earlier version has let every note of other apps through, and all that
    // stands in one.
    await day.storage.inspect('matrix', (db) async {
      await db.insert('box_room_account_data', {
        'k': '$roomId|org.example.foreign',
        'v': '{"type":"org.example.foreign","content":{"a":"zqvintel"}}',
      });
      await db.update('box_room_account_data', {
        'v': '{"type":"m.tag","content":{"tags":{},"a":"жщвинтел"}}',
      }, where: "k = '$roomId|m.tag'");
    });
    expect(
      findOnDisk(folder, marks).keys,
      containsAll(['never plain', 'never']),
    );
    await day.open();
    expect(findOnDisk(folder, marks), isEmpty);
    expect(
      await day.storage.inspect(
        'matrix',
        (db) => db.query('box_room_account_data', columns: ['k']),
      ),
      [
        {'k': '$roomId|m.tag'},
      ],
    );
  });

  test('no table has a row more, whatever a server says', () async {
    Future<List<Map<String, int>>> rows({required bool saysAll}) async {
      final result = <Map<String, int>>[];
      final day = await begin(_workplace, saysAll: saysAll);
      Future<void> count() async {
        await day.close();
        // With the names of the files. Their sizes follow from the rows.
        final counts = <String, int>{
          for (final file in day.storage.directory.listSync())
            file.uri.pathSegments.last: 1,
        };
        for (final line in (await day.storage.dump()).split('\n')) {
          final table = line.split(' ').first;
          // In how many parts the search has written its words depends on how
          // much came at once. The texts themselves are counted.
          if (const {'texts_data', 'texts_idx'}.contains(table)) continue;
          counts[table] = (counts[table] ?? 0) + 1;
        }
        result.add(counts);
      }

      await day.signIn();
      await day.choose();
      await day.use();
      await count();
      await day.wakeUp();
      await day.takeOut();
      await count();
      return result;
    }

    final honest = await rows(saysAll: false);
    for (final counts in honest) {
      // Known, and in the threat model: whoever sends keys leaves the session
      // in which they came, with the public key of the device but no name.
      counts.update('box_olm_session', (count) => count + 1);
    }
    expect(await rows(saysAll: true), honest);
  });

  test('the files themselves say nothing, not even of what is kept', () async {
    final day = await begin(_workplace, isPlain: false);
    void look(String when) => expect(
      findOnDisk(day.storage.directory, [
        for (final word in Word.values) ...word.marks,
        Mark('the user', userId),
        Mark('the staying chat', roomId),
      ]),
      isEmpty,
      reason: when,
    );
    await day.signIn();
    await day.choose();
    await day.use();
    look('after a day of use');
    await day.close();
    look('locked');
  });
}

/// The last words of the names of what is not a message or a chat.
const _ofSession = {
  'receipt', 'tag', 'status', 'foreign', 'pattern', 'aside', 'beside', //
};
