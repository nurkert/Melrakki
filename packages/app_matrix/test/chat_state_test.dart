// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

/// How far everybody has read, who is writing, drafts and what the list shows.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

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

  Future<MatrixAccount> open() async =>
      account = await storage.openAccount(httpClient: server);

  Future<MatrixAccount> restart() async {
    await account!.close();
    return open();
  }

  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
  }) async {
    final account = await open();
    await account.signInTo(server);
    await account.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        ...state,
      ],
    );
    return account.openTimeline(roomId);
  }

  Future<Chat> listed(bool Function(Chat chat) test) async => (await until(
    account!.chatUpdates,
    () => account!.chats,
    (chats) => chats.length == 1 && test(chats.single),
  )).single;

  Future<void> eventually(bool Function() test) => until<void>(
    Stream<void>.periodic(const Duration(milliseconds: 10)),
    () {},
    (_) => test(),
  );

  Map<String, Object?> receipt(
    Object? target,
    String user, {
    int time = 1000,
    String type = 'm.read',
    String? thread,
  }) => {
    target! as String: {
      type: {
        user: {'ts': time, 'thread_id': ?thread},
      },
    },
  };

  group('receipts of others', () {
    test('stand at the last message they have seen', () async {
      final first = text('first');
      final second = text('second');
      final timeline = await chat([
        first,
        second,
        reaction(second['event_id'], '👍', sender: carol),
        edit(first['event_id'], 'changed'),
      ]);
      final last = edit(first['event_id'], 'changed again');
      server
        ..pushRoom(timeline: [last])
        ..pushEphemeral('m.receipt', {
          ...receipt(first['event_id'], bob),
          // Not a message, so it stands at the one before.
          ...receipt(last['event_id'], carol, time: 2000),
        });
      var state = await timeline.shows(
        (s) => s.messages.every(
          (m) => m.readBy.any((r) => r.person.name != 'bob'),
        ),
      );
      expect(state.messages.map((m) => m.readBy.single.person.name), [
        'Carol',
        'Bob',
      ]);
      expect(
        state.messages.first.readBy.single.time,
        DateTime.fromMillisecondsSinceEpoch(2000),
      );

      server.pushEphemeral(
        'm.receipt',
        receipt(second['event_id'], bob, time: 3000),
      );
      state = await timeline.shows((s) => s.messages.last.readBy.isEmpty);
      expect(state.messages.first.readBy.map((r) => r.person.name), [
        'Carol',
        'Bob',
      ]);
    });

    test('move on with what somebody writes', () async {
      final mine = text('mine');
      final timeline = await chat([mine]);
      server.pushEphemeral('m.receipt', receipt(mine['event_id'], bob));
      await timeline.shows((s) => s.messages.single.readBy.isNotEmpty);
      final answer = text('answer', sender: bob);
      server.pushRoom(
        timeline: [
          text('two'),
          answer,
          text('three'),
          // Of whom nothing is known: their app does not want it told.
          text('from Carol', sender: carol),
        ],
      );
      await timeline.message('from Carol');
      expect(
        {
          for (final m in timeline.state.messages)
            (m.content as TextContent).text: [
              for (final r in m.readBy) r.person.name,
            ],
        },
        {
          'mine': <String>[],
          'two': <String>[],
          'answer': ['Bob'],
          'three': <String>[],
          'from Carol': <String>[],
        },
      );
    });
  });

  group('reading', () {
    test('is told to the others only by choice', () async {
      final first = text('first', sender: bob);
      final last = text('last', sender: bob);
      final timeline = await chat([first, last]);
      await account!.markRead(
        roomId,
        messageId: first['event_id']! as String,
        tellOthers: false,
      );
      await timeline.shows((s) => s.readUpTo == first['event_id']);
      await eventually(() => server.calls.last.path.isNotEmpty);
      await eventually(
        () => server.calls.any((c) => c.path.endsWith('/read_markers')),
      );
      expect(
        server.calls.firstWhere((c) => c.path.endsWith('/read_markers')).body,
        {
          'm.fully_read': first['event_id'],
          'm.read.private': first['event_id'],
        },
      );
      await account!.markRead(roomId, tellOthers: true);
      await timeline.shows((s) => s.readUpTo == last['event_id']);
      await eventually(
        () =>
            server.calls.where((c) => c.path.endsWith('/read_markers')).length >
            1,
      );
      expect(
        server.calls.lastWhere((c) => c.path.endsWith('/read_markers')).body,
        {
          'm.fully_read': last['event_id'],
          'm.read.private': last['event_id'],
          'm.read': last['event_id'],
        },
      );
      // Back to an older one does nothing.
      final count = server.calls.length;
      await account!.markRead(
        roomId,
        messageId: first['event_id']! as String,
        tellOthers: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        server.calls.skip(count).where((c) => c.path.contains('read_markers')),
        isEmpty,
      );
      expect(timeline.state.readUpTo, last['event_id']);
    });

    test('counts messages, not edits, and who is named', () async {
      final first = text('first', sender: bob);
      await chat([first]);
      await account!.markRead(roomId, tellOthers: false);
      final named = event('m.room.message', {
        'msgtype': 'm.text',
        'body': 'Alice!',
        'm.mentions': {
          'user_ids': [userId],
        },
      }, sender: bob);
      server.pushRoom(
        unread: 5,
        highlights: 3,
        timeline: [
          text('two', sender: bob),
          named,
          edit(first['event_id'], 'changed', sender: bob),
          reaction(first['event_id'], '👍', sender: bob),
          // Everybody, without the right to call them.
          event('m.room.message', {
            'msgtype': 'm.text',
            'body': 'all!',
            'm.mentions': {'room': true},
          }, sender: carol),
        ],
      );
      var chat_ = await listed((c) => c.unread > 0);
      expect((chat_.unread, chat_.mentions), (3, 3));
      server.goOffline();
      await account!.markRead(roomId, tellOthers: false);
      chat_ = await listed((c) => c.unread == 0);
      expect(chat_.mentions, 0);
      // Stays read although the server still says otherwise.
      await restart();
      chat_ = await listed((c) => c.unread == 0);
      server.isOnline = true;
      await eventually(
        () => server.calls
            .where((c) => c.path.endsWith('/read_markers'))
            .length
            .isEven,
      );
    });

    test('never moves back, however old the message is', () async {
      final events = [for (var i = 0; i < 150; i++) text('$i', sender: bob)];
      final timeline = await chat(events);
      while (timeline.state.messages.length < events.length) {
        await timeline.loadOlder();
      }
      server.goOffline();
      await account!.markRead(roomId, tellOthers: true);
      final newest = events.last['event_id'];
      await timeline.shows((s) => s.readUpTo == newest);
      Future<void> readOldest() => account!.markRead(
        roomId,
        messageId: events.first['event_id']! as String,
        tellOthers: true,
      );
      await readOldest();
      // With the mark only the mark goes.
      await account!.markUnread(roomId);
      await listed((c) => c.isMarkedUnread);
      await readOldest();
      await listed((c) => !c.isMarkedUnread);
      expect(timeline.state.readUpTo, newest);
      server.isOnline = true;
      Iterable<Object?> told() => server.calls
          .where((c) => c.path.endsWith('/read_markers'))
          .map((c) => c.body['m.read']);
      await eventually(() => told().nonNulls.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(told().nonNulls, [newest]);
      expect(
        server.calls
            .where((c) => c.path.endsWith('/read_markers'))
            .map((c) => c.body['m.fully_read']),
        everyElement(newest),
      );
    });

    test('is told to the others although more was read since', () async {
      final first = text('first', sender: bob);
      final last = text('last', sender: bob);
      await chat([first, last]);
      server.goOffline();
      await account!.markRead(
        roomId,
        messageId: first['event_id']! as String,
        tellOthers: true,
      );
      await account!.markRead(roomId, tellOthers: false);
      server.isOnline = true;
      Iterable<Object?> told(String what) => server.calls
          .where((c) => c.path.endsWith('/read_markers'))
          .map((c) => c.body[what]);
      await eventually(() => told('m.fully_read').length == 2);
      expect(told('m.fully_read'), [first['event_id'], last['event_id']]);
      expect(told('m.read').nonNulls, [first['event_id']]);
    });

    for (final type in [
      'm.sticker',
      'm.poll.start',
      'org.matrix.msc3381.poll.start',
      'm.poll.end',
      'm.call.invite',
      'org.matrix.msc4075.rtc.notification',
    ]) {
      test('misses no $type', () async {
        // The only one of them that needs no more than a body.
        final content = type == 'm.sticker'
            ? isA<StickerContent>()
            : isA<UnsupportedContent>();
        final timeline = await chat([text('first', sender: bob)]);
        await account!.markRead(roomId, tellOthers: false);
        await timeline.shows((s) => s.readUpTo != null);
        server.pushRoom(
          unread: 1,
          timeline: [
            event(type, {'body': 'from another app'}, sender: bob),
          ],
        );
        // The count can be there a moment before the message.
        final chat_ = await listed(
          (c) => c.unread == 1 && c.lastMessage?.content is! TextContent,
        );
        expect(chat_.lastMessage!.content, content);
        final state = await timeline.shows((s) => s.messages.length == 2);
        expect(state.messages.first.content, content);
        expect(state.canEdit(state.messages.first), isFalse);
      });
    }

    test('shows the last message behind what is none', () async {
      await chat([text('first', sender: bob)]);
      server.pushRoom(timeline: [event('m.call.hangup', {}, sender: bob)]);
      server.pushRoom(
        state: [
          event('m.room.name', {'name': 'New'}, stateKey: ''),
        ],
      );
      final chat_ = await listed((c) => c.name == 'New');
      expect(chat_.lastMessage?.content, const TextContent('first'));
    });

    test('in an encrypted chat finds the mentions itself', () async {
      final timeline = await chat(
        [text('first', sender: bob)],
        state: [encryption()],
      );
      await account!.markRead(roomId, tellOthers: false);
      await timeline.shows((s) => s.readUpTo != null);
      server.pushRoom(
        unread: 2,
        timeline: [
          text('two', sender: bob),
          event('m.room.message', {
            'msgtype': 'm.text',
            'body': 'Alice!',
            'm.mentions': {
              'user_ids': [userId],
            },
          }, sender: bob),
        ],
      );
      final chat_ = await listed((c) => c.unread == 2);
      expect(chat_.mentions, 1);
      expect(chat_.lastMessage!.mentionsMe, isTrue);
    });

    test('can be undone, also offline and after a restart', () async {
      await chat([text('first', sender: bob)]);
      server.goOffline();
      await account!.markUnread(roomId);
      await listed((c) => c.isMarkedUnread);
      await restart();
      await listed((c) => c.isMarkedUnread);
      server.isOnline = true;
      await eventually(
        () => server.calls.any((c) => c.path.endsWith('/m.marked_unread')),
      );
      expect(
        server.calls
            .firstWhere((c) => c.path.endsWith('/m.marked_unread'))
            .body,
        {'unread': true},
      );
      await account!.markRead(roomId, tellOthers: false);
      await listed((c) => !c.isMarkedUnread);
      await eventually(
        () => server.calls.any(
          (c) =>
              c.path.endsWith('/m.marked_unread') && c.body['unread'] == false,
        ),
      );
      // Another device.
      server.pushAccountData('m.marked_unread', {'unread': true});
      await listed((c) => c.isMarkedUnread);
    });

    test('that the server refuses is not tried for ever', () async {
      await chat([text('first', sender: bob)]);
      server.overrides['/rooms/'] = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      await account!.markRead(roomId, tellOthers: false);
      await eventually(
        () => server.calls.any((c) => c.path.endsWith('/read_markers')),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(
        server.calls.where((c) => c.path.endsWith('/read_markers')),
        hasLength(1),
      );
      await expectLater(
        account!.markRead('!unknown:example.test', tellOthers: false),
        failsWith(AccountFailure.refused),
      );
    });
  });

  group('writing', () {
    test('of others is shown', () async {
      final timeline = await chat([text('first')]);
      server.pushEphemeral('m.typing', {
        'user_ids': [bob, userId, 5, 'nobody', bob],
      });
      final state = await timeline.shows(
        (s) => s.typing.any((p) => p.name == 'Bob'),
      );
      expect(state.typing.single.id, bob);
      expect(state.changes, isEmpty);
      server.pushEphemeral('m.typing', {'user_ids': 'odd'});
      await timeline.shows((s) => s.typing.isEmpty);
    });

    test('of others is over when the connection is', () async {
      final timeline = await chat([text('first')]);
      server.pushEphemeral('m.typing', {
        'user_ids': [bob],
      });
      await timeline.shows((s) => s.typing.isNotEmpty);
      server.goOffline();
      await timeline
          .shows((s) => s.typing.isEmpty)
          .timeout(const Duration(seconds: 10));
    });

    test('is told once and ends with the message', () async {
      final timeline = await chat([text('first')]);
      Iterable<Object?> told() => server.calls
          .where((c) => c.path.contains('/typing/'))
          .map((c) => c.body['typing']);
      for (var i = 0; i < 5; i++) {
        await timeline.setTyping(true);
      }
      await timeline.send('done');
      await timeline.message('done', Delivery.sent);
      await eventually(() => told().length == 2);
      expect(told(), [true, false]);
      server.goOffline();
      await timeline.setTyping(true); // is lost
      await timeline.setTyping(false);
    });
  });

  group('drafts', () {
    test('survive a restart and stay on this device', () async {
      await chat([text('first')]);
      for (var i = 0; i < 50; i++) {
        unawaited(account!.saveDraft(roomId, Draft('secret draft $i')));
      }
      const last = Draft('secret draft', replyTo: r'$x');
      await account!.saveDraft(roomId, last);
      expect(account!.draftOf(roomId), last);
      await restart();
      expect(account!.draftOf(roomId), last);
      expect(account!.draftOf('!other:example.test'), isNull);
      expect('${server.calls}', isNot(contains('secret draft')));

      await account!.saveDraft(roomId, const Draft(''));
      expect(account!.draftOf(roomId), isNull);
      await restart();
      expect(account!.draftOf(roomId), isNull);
      await account!.close();
      account = null;
      expect(await storage.dump(), isNot(contains('secret draft')));
    });

    test('keep their thread and the text behind an edit', () async {
      await chat([text('first')]);
      const answer = Draft('half', replyTo: r'$x', threadId: r'$root');
      const edit = Draft('new words', editOf: r'$y', behind: answer);
      await account!.saveDraft(roomId, answer);
      await restart();
      expect(account!.draftOf(roomId), answer);
      await account!.saveDraft(roomId, edit);
      expect(account!.drafts, {roomId: edit});
      // Killed, so nothing was written while closing.
      final killed = storage.snapshot();
      addTearDown(killed.delete);
      final again = await killed.openAccount(httpClient: server);
      expect(again.draftOf(roomId), edit);
      await again.close();
    });

    test('are written while closing, without waiting for the pause', () async {
      await chat([text('first')]);
      account!.saveDraft(roomId, const Draft('the last words')).ignore();
      await restart();
      expect(account!.draftOf(roomId), const Draft('the last words'));
    });

    test('go with a message that was stored just before closing', () async {
      final timeline = await chat([text('first')]);
      await account!.saveDraft(roomId, const Draft('only once'));
      await timeline.send('only once');
      // The field hears of it when the account is closing already.
      final closing = account!.close();
      expect(account!.draftOf(roomId), const Draft('only once'));
      account!.saveDraft(roomId, null).ignore();
      await closing;
      await open();
      expect(account!.draftOf(roomId), isNull);
      final again = await account!.openTimeline(roomId);
      expect(again.state.messages, hasLength(2));
    });

    test('go with a message, however late during the closing', () async {
      await chat([text('first')]);
      await account!.saveDraft(roomId, const Draft('only once'));
      final closing = account!.close();
      // By now what was unsaved at the beginning is written.
      for (var i = 0; i < 3; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await account!.saveDraft(roomId, null);
      await closing;
      await open();
      expect(account!.draftOf(roomId), isNull);
    });

    test('that were sent do not come back after a crash', () async {
      final timeline = await chat([text('first')]);
      await account!.saveDraft(roomId, const Draft('only once'));
      await timeline.send('only once');
      await account!.saveDraft(roomId, null, isUrgent: true);
      final killed = storage.snapshot();
      addTearDown(killed.delete);
      final again = await killed.openAccount(httpClient: server);
      expect(again.draftOf(roomId), isNull);
      final reopened = await again.openTimeline(roomId);
      expect(reopened.state.messages, hasLength(2));
      await again.close();
    });

    test('of another account change nothing here', () async {
      await chat([text('first')]);
      await account!.close();
      await storage.inspect(
        'matrix_work',
        (db) => db.insert('shared', {
          'account_id': bob,
          'kind': 'drafts',
          'key': roomId,
          'value': '{"text":"of Bob"}',
          'version': 1,
          'changed_at': 1000,
          'device_id': 'TV',
          'is_deleted': 0,
        }),
      );
      await open();
      expect(account!.drafts, isEmpty);
      final told = <String>[];
      final watch = account!.draftChanges.listen(told.add);
      server.pushLeave();
      await until<List<Chat>>(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.isEmpty,
      );
      await account!.close();
      account = null;
      await watch.cancel();
      expect(told, isEmpty);
      expect(await storage.dump(), isNot(contains('of Bob')));
    });

    test('go also if the program was stopped while signing out', () async {
      await chat([text('first')]);
      await account!.saveDraft(roomId, const Draft('secret draft'));
      // Stopped when all but the drafts was deleted.
      final before = storage.snapshot();
      addTearDown(before.delete);
      await account!.signOut();
      await account!.close();
      account = null;
      for (final end in ['', '-wal', '-shm']) {
        final file = File('${storage.directory.path}/matrix_work.db$end');
        if (file.existsSync()) file.deleteSync();
        final old = File('${before.directory.path}/matrix_work.db$end');
        if (old.existsSync()) old.copySync(file.path);
      }
      expect(await storage.dump(), contains('secret draft'));
      expect((await open()).state, AccountState.signedOut);
      await account!.close();
      account = null;
      expect(await storage.dump(), isNot(contains('secret draft')));
    });

    test('are still there after the server has ended the session', () async {
      await chat([text('first')]);
      const draft = Draft('secret draft');
      account!.saveDraft(roomId, draft).ignore();
      server.endSession(soft: false);
      await account!.reaches(AccountState.ended);
      for (var i = 0; i < 2; i++) {
        expect(account!.draftOf(roomId), isNull);
        await expectLater(
          account!.saveDraft(roomId, null),
          failsWith(AccountFailure.wrongState),
        );
        expect(account!.drafts, {roomId: draft});
        await restart();
      }
      await account!.deleteEndedData();
      expect(account!.drafts, isEmpty);
      await account!.close();
      account = null;
      expect(await storage.dump(), isNot(contains('secret')));
    });

    test('and open work go when the account signs out', () async {
      final timeline = await chat([text('first', sender: bob)]);
      await account!.saveDraft(roomId, const Draft('secret draft'));
      server.overrides['/rooms/'] = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      await timeline.delete(
        timeline.state.messages.single.id,
        reason: 'secret reason',
      );
      await timeline.shows((s) => s.messages.single.pending.isNotEmpty);
      server.overrides.clear();
      await account!.signOut();
      expect(account!.draftOf(roomId), isNull);
      await account!.close();
      account = null;
      final left = await storage.dump();
      expect(left, isNot(contains('secret')));
    });

    test('of a newer version are not touched', () async {
      await (await open()).close();
      account = null;
      await storage.inspect(
        'matrix_work',
        (Database db) => db.execute('PRAGMA user_version = 99'),
      );
      await expectLater(open(), failsWith(AccountFailure.startFailed));
    });
  });
}
