// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/search_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;
import 'package:sqflite_common/sqlite_api.dart';

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const eve = '@eve:example.test';

/// An index that can be watched, held up and broken.
final class WatchedIndex implements SearchIndex {
  WatchedIndex(this._inner);

  final SearchIndex _inner;
  void Function()? beforeApply;
  void Function()? afterApply;

  /// What the next calls fail with.
  final failures = <SearchIndexFailure>[];
  int clears = 0;

  @override
  String get id => _inner.id;

  @override
  Future<void> apply(List<SearchDocument> put, List<SearchItem> removed) async {
    beforeApply?.call();
    if (failures.isNotEmpty) {
      throw SearchIndexException(failures.removeAt(0));
    }
    await _inner.apply(put, removed);
    afterApply?.call();
  }

  @override
  Future<void> tidy(
    List<SearchItem> removed,
    bool Function(String place) knows,
  ) => _inner.tidy(removed, knows);

  @override
  Future<bool> removeSome(String place) => _inner.removeSome(place);

  @override
  Future<List<SearchMatch>> find(
    SearchQuery query, {
    String? place,
    String? senderId,
    Set<String> withoutSenders = const {},
    int? before,
    required int limit,
  }) => _inner.find(
    query,
    place: place,
    senderId: senderId,
    withoutSenders: withoutSenders,
    before: before,
    limit: limit,
  );

  @override
  Future<void> clear() {
    clears++;
    return _inner.clear();
  }

  @override
  Future<void> close() => _inner.close();
}

void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;
  WatchedIndex? index;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open({
    Storage? from,
    void Function(WatchedIndex)? prepare,
  }) async => account = await (from ?? storage).openAccount(
    httpClient: server,
    openSearchIndex: (name) async {
      index = WatchedIndex(await (from ?? storage).openIndex(name));
      prepare?.call(index!);
      return index!;
    },
  );

  Future<void> close() async {
    await account?.close();
    account = null;
  }

  Future<void> chat(
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
  }) async {
    await open();
    await account!.signInTo(server);
    await account!.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        ...state,
      ],
    );
  }

  Future<List<String>> find(String text, {String? sender}) async => [
    for (final hit in (await account!.search.find(
      SearchQuery(text),
      senderId: sender,
    )).hits)
      hit.text,
  ];

  void ignore(List<String> people) => server.push({
    'account_data': {
      'events': [
        {
          'type': 'm.ignored_user_list',
          'content': {
            'ignored_users': {for (final id in people) id: <String, Object?>{}},
          },
        },
      ],
    },
  });

  /// What the index itself has, without the check of each hit.
  Future<int> inIndex(String text) async =>
      (await index!.find(SearchQuery(text), limit: 1000)).length;

  Future<void> eventually(
    FutureOr<Object?> Function() read,
    Object? wanted, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final matcher = wrapMatcher(wanted);
    final watch = Stopwatch()..start();
    Object? last;
    while (watch.elapsed < timeout) {
      last = await read();
      if (matcher.matches(last, {})) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(last, matcher);
  }

  Future<void> finds(String text, List<String> wanted) =>
      eventually(() => find(text), wanted);

  Future<void> settled([Storage? from]) =>
      (from ?? storage).isIndexed(account!);

  /// What is in the index, in a form that can be compared with another one.
  Future<List<String>> contentOf(Storage storage) =>
      storage.inspect('matrix_search', (db) async {
        final rows = await db.rawQuery(
          'SELECT places.place, items.item, words, parts FROM texts '
          'JOIN items ON items.id = texts.rowid '
          'JOIN places ON places.id = items.place',
        );
        return [for (final row in rows) row.values.join(' ')]..sort();
      });

  /// Ends the program and builds the index again from the messages alone.
  Future<void> expectSameAsNew([Storage? from]) async {
    final used = from ?? storage;
    await settled(used);
    await close();
    final before = await contentOf(used);
    for (final file in used.directory.listSync().whereType<File>()) {
      if (file.path.contains('matrix_search')) file.deleteSync();
    }
    await open(from: used);
    await settled(used);
    await close();
    expect(before, await contentOf(used));
  }

  test('finds what is written, with everything a row shows', () async {
    final first = text('Der Mietvertrag ist da', sender: bob);
    await chat(
      [
        first,
        text('ok, danke'),
        text('Noch ein Vertrag?', sender: eve)
          ..['origin_server_ts'] = (first['origin_server_ts']! as int) + 1000,
        // Nothing that is shown.
        event('m.room.message', {'msgtype': 'm.odd', 'body': 'vertrag.png'}),
        event('m.room.topic', {'topic': 'vertrag'}, stateKey: ''),
      ],
      state: [member(eve, name: 'Bob')],
    );
    await finds('vertrag', ['Noch ein Vertrag?', 'Der Mietvertrag ist da']);
    final page = await account!.search.find(SearchQuery('vertrag'));
    expect(page.next, isNull);
    final hit = page.hits.last;
    expect(
      (hit.chatId, hit.messageId, hit.senderId, hit.senderName),
      (roomId, first['event_id'], bob, 'Bob'),
    );
    expect((hit.isMine, hit.isNameShared), (false, true));
    expect(hit.time.millisecondsSinceEpoch, first['origin_server_ts']);
    expect(
      (await account!.search.find(SearchQuery('danke'))).hits.single.isMine,
      isTrue,
    );
    expect(await find('vertrag', sender: bob), ['Der Mietvertrag ist da']);
    expect(await find(''), isEmpty);
    expect(await find('" OR words:*'), isEmpty);
    expect(account!.search.status.readiness, SearchReadiness.ready);
  });

  test('attachments are found by their name and what was written', () async {
    Map<String, Object?> file(String name, String? caption) =>
        event('m.room.message', {
          'msgtype': 'm.file',
          'filename': name,
          'body': caption ?? name,
          'url': 'mxc://example.test/file',
          'info': {'mimetype': 'application/pdf', 'size': 3},
        }, sender: bob);
    final contract = file('contract.pdf', 'the signed one');
    await chat([contract, file('invoice.pdf', null)]);
    await finds('contract', ['contract.pdf\nthe signed one']);
    await finds('signed', ['contract.pdf\nthe signed one']);
    await finds('invoice', ['invoice.pdf']);
  });

  test('very long texts are found like short ones', () async {
    final long = '${'many other words ' * 1000}needle';
    await chat([text(long, sender: bob), text('a needle', sender: bob)]);
    await finds('needle', ['a needle', long.trim()]);
    // The words are there, but not in this order.
    expect(await find('"needle many"'), isEmpty);
  });

  test('page by page, and all in one chat', () async {
    await chat([for (var i = 0; i < 70; i++) text('word $i', sender: bob)]);
    await eventually(() => inIndex('word'), 70);
    final all = <String>[];
    SearchCursor? next;
    do {
      final page = await account!.search.find(
        SearchQuery('word'),
        chatId: roomId,
        after: next,
      );
      expect(page.hits.length, lessThanOrEqualTo(30));
      all.addAll([for (final hit in page.hits) hit.messageId]);
      next = page.next;
    } while (next != null);
    expect(all.toSet(), hasLength(70));
    final found = await account!.search.findIn(roomId, SearchQuery('word'));
    expect(found.messageIds, all);
    expect(found.hasMore, isFalse);
    expect(
      (await account!.search.findIn(
        '!no:example.test',
        SearchQuery('word'),
      )).messageIds,
      isEmpty,
    );
    expect(
      (await account!.search.findIn(roomId, SearchQuery(''))).messageIds,
      isEmpty,
    );
  });

  group('edits', () {
    test('only the words of now, also after a deleted edit', () async {
      final message = text('the first words', sender: bob);
      final change = edit(message['event_id'], 'the second words', sender: bob);
      await chat([message, text('other', sender: bob)]);
      await finds('first', ['the first words']);
      server.pushRoom(timeline: [change]);
      await finds('second', ['the second words']);
      expect(await find('first'), isEmpty);
      await settled();
      expect(await inIndex('first'), 0);
      server.pushRoom(timeline: [redaction(change['event_id'], sender: bob)]);
      await finds('first', ['the first words']);
      await eventually(() => inIndex('second'), 0);
      await expectSameAsNew();
    });

    test('an edit that comes before its message', () async {
      final message = text('the first words', sender: bob);
      await chat([edit(message['event_id'], 'the second words', sender: bob)]);
      await settled();
      server.pushRoom(timeline: [message]);
      await finds('second', ['the second words']);
      expect(await inIndex('first'), 0);
    });

    test('many that do not count bring back no old text', () async {
      Map<String, Object?> odd(Map<String, Object?> message) => {
        ...edit(message['event_id'], 'odd words', sender: bob),
        'type': 'm.sticker',
      };
      final message = text('oldtext', sender: bob);
      final flooded = text('drowned', sender: bob);
      await chat([
        message,
        edit(message['event_id'], 'newtext', sender: bob),
        for (var i = 0; i < 120; i++) odd(message),
      ]);
      await finds('newtext', ['newtext']);
      expect(await find('oldtext'), isEmpty);
      await settled();
      expect(await inIndex('oldtext'), 0);
      // Beyond what is read, the message is left out: what it says is not
      // known.
      server.pushRoom(
        timeline: [
          flooded,
          edit(flooded['event_id'], 'afloat', sender: bob),
          for (var i = 0; i < 1100; i++) odd(flooded),
          text('the end', sender: bob),
        ],
      );
      await eventually(() => find('end'), ['the end']);
      await settled();
      expect(await inIndex('drowned'), 0);
      expect(await find('drowned'), isEmpty);
    });

    test('nobody changes the words of somebody else', () async {
      final message = text('honest words', sender: bob);
      await chat([
        message,
        for (var i = 0; i < 60; i++)
          edit(message['event_id'], 'forged words', sender: eve),
        edit(message['event_id'], 'newer words', sender: bob),
        for (var i = 0; i < 60; i++)
          edit(message['event_id'], 'forged words', sender: eve),
      ]);
      await finds('words', ['newer words']);
      await settled();
      expect(await inIndex('forged'), 0);
    });

    test(
      'one that is less protected than the message counts for nothing',
      () async {
        final message = text('plain words', sender: bob);
        await chat([message]);
        final device = FakeDevice(bob, 'BOBS');
        final session = device.shareSession(server);
        final hidden = session.message('hidden words', sender: bob);
        server.pushRoom(
          state: [encryption()],
          timeline: [
            hidden,
            edit(hidden['event_id'], 'replaced words', sender: bob),
          ],
        );
        await finds('words', ['hidden words', 'plain words']);
        await settled();
        expect(await inIndex('replaced'), 0);
        // Looked at again after each start, in case it is trusted by then.
        await close();
        await open();
        await settled();
        expect(await find('words'), ['hidden words', 'plain words']);
      },
    );
  });

  group('deleted', () {
    test('by others: at once from the results, then from the file', () async {
      final message = text('xq7marker words', sender: bob);
      await chat([message, text('yq8marker', sender: bob)]);
      await finds('xq7marker', ['xq7marker words']);
      server.pushRoom(timeline: [redaction(message['event_id'], sender: bob)]);
      await eventually(() => inIndex('xq7marker'), 0);
      expect(await find('xq7marker'), isEmpty);
      await settled();
      await close();
      final left = await storage.dump();
      expect(left, contains('q8marker'));
      expect(left, isNot(contains('q7marker')));
    });

    test('a hit that is wrong by now is never shown', () async {
      final message = text('some words', sender: bob);
      await chat([message, text('other words', sender: bob)]);
      await finds('words', ['other words', 'some words']);
      // The index does not learn it.
      final gate = index!..failures.addAll([SearchIndexFailure.failed]);
      server.pushRoom(timeline: [redaction(message['event_id'], sender: bob)]);
      await finds('words', ['other words']);
      expect(await inIndex('words'), 2);
      expect(gate.failures, isEmpty);
      expect(
        (await account!.search.findIn(roomId, SearchQuery('words'))).messageIds,
        hasLength(1),
      );
    });

    test('one whose deletion is on its way is not found', () async {
      await chat(
        [text('own words')],
        state: [
          event('m.room.power_levels', {
            'users': {userId: 100},
          }, stateKey: ''),
        ],
      );
      await finds('own', ['own words']);
      final timeline = await account!.openTimeline(roomId);
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/redact/'] = (_) =>
          (500, <String, Object?>{});
      await timeline.delete(timeline.state.messages.single.id);
      expect(await find('own'), isEmpty);
    });
  });

  test('an own message is found under the ID of the server', () async {
    await chat([text('first')]);
    final timeline = await account!.openTimeline(roomId);
    await timeline.send('just written');
    await timeline.message('just written', Delivery.sent);
    await finds('written', ['just written']);
    final hit = (await account!.search.find(SearchQuery('written')))
        .hits
        .single;
    expect(hit.messageId, startsWith(r'$'));
    await settled();
    expect(await inIndex('written'), 1);
    // One that waits is not found.
    server.overrides['/rooms/${Uri.encodeComponent(roomId)}/send/'] = (_) =>
        (403, {'errcode': 'M_FORBIDDEN'});
    await timeline.send('never sent');
    await timeline.message('never sent', Delivery.failed);
    await settled();
    expect(await find('never'), isEmpty);
  });

  group('keys', () {
    test('that come late open what is stored, and nobody is asked', () async {
      final device = FakeDevice(bob, 'BOBS');
      final late = device.newSession();
      await chat([], state: [encryption()]);
      server.pushRoom(
        timeline: [
          for (var i = 0; i < 100; i++)
            late.message('late words $i', sender: bob),
        ],
      );
      await eventually(
        () async => (await account!.search.reachOf(roomId)).unreadable,
        100,
      );
      expect(await find('late'), isEmpty);
      // The SDK asks for what arrives, as without a search. The search reads
      // all of it again and asks for nothing.
      await close();
      for (final file in storage.directory.listSync().whereType<File>()) {
        if (file.path.contains('matrix_search')) file.deleteSync();
      }
      server.overrides['/room_keys/version'] = (_) =>
          (404, {'errcode': 'M_NOT_FOUND'});
      await open();
      await account!.reaches(AccountState.online);
      // It asks whether there is a backup, which is not the search.
      await account!.ownIdentity.reaches(IdentityState.missing);
      final before = server.calls.length;
      await settled();
      bool isRequest(Call call) =>
          call.path.startsWith('/sendToDevice/m.room_key_request') ||
          call.path.startsWith('/room_keys');
      expect(server.calls.skip(before).where(isRequest), isEmpty);

      device.share(late, server);
      await eventually(() => inIndex('late'), 100);
      expect(await find('"words 99"'), ['late words 99']);
      expect((await account!.search.reachOf(roomId)).unreadable, 0);
      expect(server.calls.skip(before).where(isRequest), isEmpty);
    });

    test('odd ones hold nobody up', () async {
      await chat(
        [
          for (final session in [null, 5, '', 'x' * 5000])
            event('m.room.encrypted', {
              'algorithm': 'm.megolm.v1.aes-sha2',
              'ciphertext': 'invented',
              'session_id': ?session,
            }, sender: bob),
          text('after them', sender: bob),
        ],
        state: [encryption()],
      );
      await finds('after', ['after them']);
      await settled();
    });
  });

  test('odd events hold nobody up', () async {
    await chat([
      event('m.room.message', {'body': 5}, sender: bob),
      text('\uD83D alone \uDE00', sender: bob),
      event('m.room.message', {'body': null, 'msgtype': 7}, sender: bob),
      event('m.room.message', {
        'body': 'x',
        'msgtype': 'm.text',
        'm.new_content': 5,
        'm.relates_to': 'odd',
      }, sender: bob),
      text('x${'\u0301' * 20000}', sender: bob),
      text('" OR 1=1; DROP TABLE words; --\u0000', sender: bob),
      text('${'y' * 60} ' * 900, sender: bob),
      text('after them', sender: bob),
    ]);
    await finds('after', ['after them']);
    await finds('drop table', ['" OR 1=1; DROP TABLE words; --\u0000']);
    await settled();
    expect(await inIndex('yyyy'), 1);
  });

  group('people and chats', () {
    test('nothing of an ignored person, and all of it later', () async {
      await chat([
        text('words of Bob', sender: bob),
        for (var i = 0; i < 40; i++) text('words of Eve', sender: eve),
      ]);
      await eventually(() => inIndex('words'), 41);
      ignore([eve]);
      await finds('words', ['words of Bob']);
      expect(
        (await account!.search.findIn(roomId, SearchQuery('words'))).messageIds,
        hasLength(1),
      );
      ignore([]);
      await eventually(() async => (await find('words')).length, 30);
    });

    test('what an ignored person changes is found as it is now', () async {
      final message = text('oldtext one', sender: eve);
      await chat([text('words of Bob', sender: bob)]);
      ignore([eve]);
      await eventually(() => account!.ignoredPeople, {eve});
      server
        ..pushRoom(timeline: [message])
        ..pushRoom(
          timeline: [edit(message['event_id'], 'newtext two', sender: eve)],
        )
        ..pushRoom(timeline: [text('the end', sender: bob)]);
      await finds('end', ['the end']);
      await settled();
      expect(await inIndex('oldtext'), 0);
      expect(await inIndex('newtext'), 1);
      expect(await find('newtext'), isEmpty);
      ignore([]);
      await finds('newtext', ['newtext two']);
      expect(await find('oldtext'), isEmpty);
    });

    test('many hits of an ignored person hide nobody else', () async {
      await chat([
        text('an honest word', sender: bob),
        for (var i = 0; i < 170; i++) text('word $i', sender: eve),
      ]);
      await eventually(() => inIndex('word'), 171);
      ignore([eve]);
      await eventually(() => account!.ignoredPeople, {eve});
      final page = await account!.search.find(SearchQuery('word'));
      expect([for (final hit in page.hits) hit.text], ['an honest word']);
      expect(page.next, isNull);
    });

    test('nothing of a chat that was left', () async {
      await chat([for (var i = 0; i < 50; i++) text('words $i', sender: bob)]);
      await eventually(() => inIndex('words'), 50);
      server.pushLeave();
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.isEmpty,
      );
      expect(await find('words'), isEmpty);
      await eventually(() => inIndex('words'), 0);
      await settled();
      await account!.receiveChat(server, [text('new words', sender: bob)]);
      await finds('words', ['new words']);
      await expectSameAsNew();
    });
  });

  group('history', () {
    const messages = '/rooms/!room%3Aexample.test/messages';
    Map<String, Object?> page(List<Map<String, Object?>> events, String? end) =>
        {'chunk': events, 'start': 'x', 'end': ?end};

    test('that is loaded backwards is found, and the reach grows', () async {
      await chat([text('newest', sender: bob)]);
      await finds('newest', ['newest']);
      var reach = await account!.search.reachOf(roomId);
      expect(
        (reach.isComplete, reach.hasGap, reach.since != null),
        (false, false, true),
      );
      final old = text('old words', sender: bob)
        ..['origin_server_ts'] = DateTime(2020).millisecondsSinceEpoch;
      server.overrides[messages] = (call) => (
        200,
        call.url.queryParameters['from'] == 'before'
            ? page([old], 'older')
            : page([], null),
      );
      final timeline = await account!.openTimeline(roomId);
      await timeline.loadOlder();
      if (timeline.state.messages.length == 1) await timeline.loadOlder();
      await finds('old', ['old words']);
      reach = await account!.search.reachOf(roomId);
      expect(reach.since, DateTime(2020));
      expect(reach.isComplete, isFalse);
      await timeline.loadOlder();
      await timeline.loadOlder();
      reach = await account!.search.reachOf(roomId);
      expect(reach.isComplete, isTrue);
      expect(
        await account!.search.reachOf('!no:example.test'),
        const ChatReach(isComplete: false),
      );
    });

    test('from before a gap is found, and the gap is told', () async {
      final old = text('old words', sender: bob);
      await chat([old]);
      await finds('old', ['old words']);
      server.pushRoom(
        timeline: [text('new words', sender: bob)],
        gapFrom: 'gap',
      );
      await finds('words', ['new words', 'old words']);
      expect((await account!.search.reachOf(roomId)).hasGap, isTrue);
      final timeline = await account!.openTimeline(roomId);
      expect(await timeline.loadUntil(old['event_id']! as String), isFalse);
    });
  });

  test('loads what is stored up to a hit, and shows it once', () async {
    final all = [for (var i = 0; i < 900; i++) text('m$i', sender: bob)];
    await chat(all);
    final timeline = await account!.openTimeline(roomId);
    final before = timeline.state.messages.length;
    expect(before, lessThan(100));
    var states = 0;
    final listening = timeline.states.listen((_) => states++);
    String id(int i) => all[i]['event_id']! as String;
    // Meanwhile somebody scrolls.
    final results = await Future.wait([
      timeline.loadUntil(id(300)),
      timeline.loadOlder().then((_) => true),
    ]);
    expect(results.first, isTrue);
    expect(timeline.state.messages.last.id, id(300));
    expect(timeline.state.messages, hasLength(600));
    await Future<void>.delayed(Duration.zero);
    expect(states, 1);
    expect(await timeline.loadUntil(id(500)), isTrue);
    expect(await timeline.loadUntil(r'$unknown'), isFalse);
    var asked = 0;
    expect(
      await timeline.loadUntil(id(0), isStopped: () => asked++ > 0),
      isFalse,
    );
    expect(timeline.state.messages, hasLength(800));
    expect(await timeline.loadUntil(id(0)), isTrue);
    expect(timeline.state.messages.map((m) => m.id), [
      for (final event in all.reversed) event['event_id'],
    ]);
    await listening.cancel();
    await timeline.close();
    expect(await timeline.loadUntil(r'$unknown'), isFalse);
  });

  test(
    'killed at any step, the index becomes true without a new one',
    () async {
      final kept = text('first words', sender: bob);
      final gone = text('gone words', sender: bob);
      await chat([kept, gone]);
      await finds('words', ['gone words', 'first words']);
      await settled();
      final id = index!.id;
      final copies = <Storage>[];
      addTearDown(() {
        for (final copy in copies) {
          copy.delete();
        }
      });
      void copy() => copies.add(storage.snapshot());
      index!
        ..beforeApply = copy
        ..afterApply = copy;
      server
        ..pushRoom(
          timeline: [edit(kept['event_id'], 'second words', sender: bob)],
        )
        ..pushRoom(timeline: [redaction(gone['event_id'], sender: bob)])
        ..pushRoom(timeline: [text('third words', sender: bob)]);
      await finds('words', ['third words', 'second words']);
      await settled();
      index!
        ..beforeApply = null
        ..afterApply = null;
      await close();
      expect(copies.length, greaterThanOrEqualTo(4));
      for (final copy in copies) {
        await open(from: copy);
        await settled(copy);
        expect(index!.id, id, reason: 'it was not built again');
        expect(index!.clears, 0);
        expect(await inIndex('words'), (await find('words')).length);
        await expectSameAsNew(copy);
      }
    },
  );

  test('killed while it is built, it goes on', () async {
    await chat([for (var i = 0; i < 200; i++) text('word $i', sender: bob)]);
    await settled();
    await close();
    for (final file in storage.directory.listSync().whereType<File>()) {
      if (file.path.contains('matrix_search')) file.deleteSync();
    }
    Storage? half;
    var steps = 0;
    await open(
      prepare: (index) => index.afterApply = () {
        if (++steps == 4) half = storage.snapshot();
      },
    );
    await settled();
    await close();
    addTearDown(() => half?.delete());
    await open(from: half);
    await settled(half);
    expect(index!.clears, 0);
    expect(await inIndex('word'), 200);
    expect(await contentOf(half!), await contentOf(storage));
  });

  group('failures', () {
    test('a damaged index is built again, once', () async {
      await chat([text('some words', sender: bob)]);
      await finds('some', ['some words']);
      final clears = index!.clears;
      index!.failures.add(SearchIndexFailure.damaged);
      server.pushRoom(timeline: [text('more words', sender: bob)]);
      await finds('words', ['more words', 'some words']);
      expect(index!.clears, clears + 1);
      index!.failures.add(SearchIndexFailure.damaged);
      server.pushRoom(timeline: [text('even more', sender: bob)]);
      await eventually(
        () => account!.search.status.readiness,
        SearchReadiness.unavailable,
      );
      expect(account!.state, AccountState.online);
    });

    test('a step that fails is said, and news try it again', () async {
      await chat([text('old words', sender: bob)]);
      await finds('words', ['old words']);
      await settled();
      final said = <SearchReadiness>[];
      final listening = account!.search.statuses.listen(
        (s) => said.add(s.readiness),
      );
      addTearDown(listening.cancel);
      index!.failures.add(SearchIndexFailure.failed);
      server.pushRoom(timeline: [text('later words', sender: bob)]);
      await eventually(
        () => account!.search.status.readiness,
        SearchReadiness.behind,
      );
      expect(await find('words'), ['old words']);
      server.pushRoom(timeline: [text('last words', sender: bob)]);
      await finds('words', ['last words', 'later words', 'old words']);
      await eventually(
        () => account!.search.status.readiness,
        SearchReadiness.ready,
      );
      expect(said.first, SearchReadiness.behind);
      expect(said.last, SearchReadiness.ready);
    });

    test('without an index the account works', () async {
      account = await storage.openAccount(
        httpClient: server,
        openSearchIndex: (_) =>
            throw const SearchIndexException(SearchIndexFailure.failed),
      );
      await account!.signInTo(server);
      await account!.receiveChat(server, [text('some words')]);
      await eventually(
        () => account!.search.status.readiness,
        SearchReadiness.unavailable,
      );
      expect(await find('some'), isEmpty);
      expect(
        (await account!.search.findIn(roomId, SearchQuery('some'))).messageIds,
        isEmpty,
      );
      expect(
        await account!.search.reachOf(roomId),
        const ChatReach(isComplete: false),
      );
      await close();
      // Later there is one.
      await open();
      await finds('some', ['some words']);
    });

    test('notes that are lost make a new index', () async {
      await chat([text('some words')]);
      await finds('some', ['some words']);
      await close();
      await storage.inspect('matrix', SearchNotes.remove);
      await open();
      await finds('some', ['some words']);
      expect(index!.clears, 1);
      await expectSameAsNew();
    });
  });

  test(
    'the next account in the same vault finds nothing of the last',
    () async {
      await chat([text('their words', sender: bob)]);
      await finds('words', ['their words']);
      await account!.signOut();
      await close();
      server = FakeServer()
        ..overrides['/login'] = (call) => call.method == 'GET'
            ? (
                200,
                {
                  'flows': [
                    {'type': 'm.login.password'},
                  ],
                },
              )
            : (
                200,
                {
                  'access_token': server.validToken = 'invented-token',
                  'user_id': '@anna:example.test',
                  'device_id': 'ANNASDEVICE',
                },
              );
      await chat([text('my words', sender: bob)]);
      expect(account!.identity!.userId, '@anna:example.test');
      await finds('words', ['my words']);
      expect(await inIndex('their'), 0);
    },
  );

  test('two accounts do not find each other', () async {
    final otherServer = FakeServer();
    final otherStorage = await Storage.temporary();
    final other = await otherStorage.openAccount(httpClient: otherServer);
    addTearDown(() async {
      await other.close();
      otherStorage.delete();
    });
    await other.signInTo(otherServer);
    await other.receiveChat(otherServer, [text('their words', sender: bob)]);
    await chat([text('my words', sender: bob)]);
    await finds('words', ['my words']);
    await eventually(
      () async => [
        for (final hit in (await other.search.find(SearchQuery('words'))).hits)
          hit.text,
      ],
      ['their words'],
    );
  });

  group('the end of a session', () {
    test('signing out deletes every word and every note', () async {
      await chat([
        for (var i = 0; i < 50; i++) text('xq7marker $i', sender: bob),
      ]);
      await eventually(() => inIndex('xq7marker'), 50);
      await account!.signOut();
      expect(await find('xq7marker'), isEmpty);
      expect(account!.search.status.readiness, SearchReadiness.unavailable);
      await close();
      expect(await storage.dump(), isNot(contains('q7marker')));
      await storage.inspect('matrix', (db) async {
        expect(
          await db.query('sqlite_master', where: "name LIKE 'search_%'"),
          isEmpty,
        );
      });
      // The next one begins with nothing and works.
      await chat([text('other words')]);
      await finds('words', ['other words']);
      expect(await find('xq7marker'), isEmpty);
    });

    test('ended by the server: the index goes, the messages wait', () async {
      await chat([text('xq7marker', sender: bob)]);
      await finds('xq7marker', ['xq7marker']);
      server.endSession(soft: false);
      await account!.reaches(AccountState.ended);
      expect(await find('xq7marker'), isEmpty);
      await close();
      final words = await storage.inspect(
        'matrix_search',
        (db) => db.query('texts'),
      );
      expect(words, isEmpty);
      expect(await storage.dump(), contains('xq7marker'));
    });
  });

  test('no file contains a word that can be found', () async {
    await chat([text('Zebrafink im Käfig', sender: bob)]);
    void expectNoPlainText() {
      for (final file in storage.directory.listSync().whereType<File>()) {
        final content = latin1.decode(file.readAsBytesSync()).toLowerCase();
        for (final word in ['zebrafink', 'brafink', 'kafig']) {
          expect(content, isNot(contains(word)), reason: file.path);
        }
      }
    }

    await finds('brafink', ['Zebrafink im Käfig']);
    expect(
      storage.directory.listSync().map((f) => f.uri.pathSegments.last),
      containsAll(const ['matrix_search.db', 'matrix_search.db-wal']),
    );
    expectNoPlainText();
    await close();
    expectNoPlainText();
  });

  test('the database notes every change by itself', () async {
    await chat([text('some words')]);
    await settled();
    await close();
    // Fails if an update of the SDK gives a table another name.
    await storage.inspect('matrix', (db) async {
      final triggers = await db.query(
        'sqlite_master',
        where: "type = 'trigger'",
      );
      expect(triggers.map((t) => t['name']), {
        'search_insert',
        'search_update',
        'search_delete',
        'search_key',
        'thread_insert',
        'thread_update',
        'thread_delete',
      });
      Future<List<Object?>> noted(Future<void> Function() change) async {
        await db.delete('search_changes');
        await change();
        return [for (final row in await db.query('search_changes')) row['k']];
      }

      Future<void> put(String table, String key, String value) => db.insert(
        table,
        {'k': key, 'v': value},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      expect(await noted(() => put('box_events', 'a', '1')), ['a']);
      expect(await noted(() => put('box_events', 'a', '2')), contains('a'));
      expect(
        await noted(
          () => db.update('box_events', {'v': '3'}, where: "k = 'a'"),
        ),
        ['a'],
      );
      expect(await noted(() => db.delete('box_events', where: "k = 'a'")), [
        'a',
      ]);
      const keys = 'box_inbound_group_session';
      await db.insert('search_locked', {'k': 'locked', 'session': 's'});
      expect(await noted(() => put(keys, 's', '{"pickle":"1"}')), ['locked']);
      expect(
        await noted(() => put(keys, 's', '{"pickle":"1","indexes":"x"}')),
        isEmpty,
      );
      expect(await noted(() => put(keys, 's', '{"pickle":"2"}')), ['locked']);
      expect(await noted(() => put(keys, 'other', '{"pickle":"1"}')), isEmpty);
    });
  });

  test('a chat with an odd ID does not pass for another', () async {
    await chat([text('honest words', sender: bob)]);
    const odd = '!room:example.test|\$x';
    server.pushOther('join', odd, {
      'state': {
        'events': [event('m.room.create', {}, stateKey: '')],
      },
      'timeline': {
        'events': [text('forged words', sender: eve)],
      },
    });
    await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) => chats.length == 2,
    );
    await settled();
    final hits = (await account!.search.find(SearchQuery('words'))).hits;
    expect(
      [
        for (final hit in hits)
          if (hit.chatId == roomId) hit.text,
      ],
      ['honest words'],
    );
    expect(account!.sdkClient!.getRoomById(const RoomId(odd)), isNotNull);
  });
}
