// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/thread_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

/// What an app writes for a message in the thread [root]. Without [answers] it
/// says nothing about another message at all.
Map<String, Object?> threadRelation(
  Object? root, {
  Object? answers,
  Object? isFallingBack,
}) => {
  'rel_type': 'm.thread',
  'event_id': root,
  'is_falling_back': ?isFallingBack,
  if (answers != null) 'm.in_reply_to': {'event_id': answers},
};

Map<String, Object?> inThread(
  Object? root,
  String body, {
  String sender = bob,
  Object? answers,
  Object? isFallingBack = true,
}) => event('m.room.message', {
  'msgtype': 'm.text',
  'body': body,
  'm.relates_to': threadRelation(
    root,
    answers: answers ?? root,
    isFallingBack: isFallingBack,
  ),
}, sender: sender);

String idOf(Map<String, Object?> event) => event['event_id']! as String;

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

  Future<void> close() async {
    await account!.close();
    account = null;
  }

  Future<ChatTimeline> open() async {
    account = await storage.openAccount(httpClient: server);
    return account!.openTimeline(roomId);
  }

  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
  }) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        event('m.room.power_levels', {
          'users': {userId: 100},
        }, stateKey: ''),
        ...state,
      ],
    );
    return account!.openTimeline(roomId);
  }

  Message find(ChatTimeline timeline, Object? id) =>
      timeline.state.messages.firstWhere((m) => m.id == id);

  Future<Message> arrives(ChatTimeline timeline, Object? id) async {
    await timeline.shows((s) => s.messages.any((m) => m.id == id));
    return find(timeline, id);
  }

  Future<Message> deleted(ChatTimeline timeline, Object? id) async {
    await timeline.shows(
      (s) => s.messages.any((m) => m.id == id && m.content is RedactedContent),
    );
    return find(timeline, id);
  }

  Iterable<Call> sent() => server.calls.where((c) => c.path.contains('/send/'));
  Object? relationIn(Call call) => call.body['m.relates_to'];

  /// The thread of every stored message.
  Future<Map<String, String>> notes([Storage? from]) =>
      (from ?? storage).inspect(
        'matrix',
        (db) async => {
          for (final row in await db.query('thread_events'))
            (row['k']! as String).split('|').last: row['root']! as String,
        },
      );

  group('sending', () {
    test('names the last message of the thread, or the one answered', () async {
      final root = text('root', sender: bob);
      final timeline = await chat([root, text('beside', sender: carol)]);
      final id = idOf(root);
      final target = SendTarget(threadId: id);

      // The first one, then one after it that the server has not sent back.
      await timeline.send('first', target: target);
      final first = await timeline.message('first', Delivery.sent);
      expect(first.threadId, id);
      expect(first.replyTo, isNull);
      await timeline.send('second', target: target);
      final second = await timeline.message('second', Delivery.sent);

      // Somebody else, whose edits and reactions are no messages.
      final other = inThread(id, 'other', answers: second.id);
      server.pushRoom(
        timeline: [
          other,
          edit(idOf(other), 'other, edited', sender: bob),
          reaction(idOf(other), '👍', sender: bob),
          text('in the main lane', sender: bob),
        ],
      );
      await arrives(timeline, idOf(other));
      await timeline.send('third', target: target);
      final third = await timeline.message('third', Delivery.sent);
      await timeline.send(
        'real',
        target: SendTarget(replyTo: idOf(other), threadId: id),
      );
      final real = await timeline.message('real', Delivery.sent);
      expect(real.replyTo!.id, idOf(other));
      expect(real.replyTo!.message!.threadId, id);
      // The first message can be answered in its thread too.
      await timeline.send(
        'to it',
        target: SendTarget(replyTo: id, threadId: id),
      );
      await timeline.message('to it', Delivery.sent);

      expect(sent().map(relationIn), [
        threadRelation(id, answers: id, isFallingBack: true),
        threadRelation(id, answers: first.id, isFallingBack: true),
        threadRelation(id, answers: idOf(other), isFallingBack: true),
        threadRelation(id, answers: idOf(other), isFallingBack: false),
        threadRelation(id, answers: id, isFallingBack: false),
      ]);
      // Only a real answer calls somebody.
      expect(sent().map((c) => c.body['m.mentions']), [
        for (var i = 0; i < 3; i++) <String, Object?>{},
        for (var i = 0; i < 2; i++)
          {
            'user_ids': [bob],
          },
      ]);
      expect(third.threadId, id);
      // The answered text is not copied, where it would outlive a deletion.
      expect(sent().every((c) => !'${c.body}'.contains('other')), isTrue);
    });

    test('passes over deleted messages of the thread', () async {
      final root = text('root', sender: bob);
      final [a, b] = [
        for (final body in ['a', 'b']) inThread(idOf(root), body),
      ];
      final timeline = await chat([root, a, b]);
      server.pushRoom(timeline: [redaction(idOf(b), sender: bob)]);
      await deleted(timeline, idOf(b));
      final target = SendTarget(threadId: idOf(root));
      await timeline.send('one', target: target);
      await timeline.message('one', Delivery.sent);
      expect(
        relationIn(sent().single),
        threadRelation(idOf(root), answers: idOf(a), isFallingBack: true),
      );
    });

    test('goes on when the first message is deleted', () async {
      final root = text('root', sender: bob);
      final timeline = await chat([root, inThread(idOf(root), 'a')]);
      server.pushRoom(timeline: [redaction(idOf(root), sender: bob)]);
      await deleted(timeline, idOf(root));
      await timeline.send('on', target: SendTarget(threadId: idOf(root)));
      expect(
        (await timeline.message('on', Delivery.sent)).threadId,
        idOf(root),
      );
    });

    test('keeps the order of what waited over a restart', () async {
      final timeline = await chat([text('before', sender: bob)]);
      server.goOffline();
      await timeline.send('root');
      final root = await timeline.message('root', Delivery.sending);
      final target = SendTarget(threadId: root.id);
      await timeline.send('first', target: target);
      await timeline.send('second', target: target);
      final waiting = await timeline.message('second', Delivery.sending);
      expect(waiting.threadId, root.id);
      expect(waiting.replyTo, isNull);
      await close();

      final again = await open();
      expect(
        (await again.message('first', Delivery.sending)).threadId,
        root.id,
      );
      server.isOnline = true;
      final sentRoot = await again.message('root', Delivery.sent);
      final first = await again.message('first', Delivery.sent);
      final second = await again.message('second', Delivery.sent);
      expect(sentRoot.id, isNot(root.id));
      expect([first.threadId, second.threadId], [sentRoot.id, sentRoot.id]);
      expect(
        [for (final c in sent()) c.body['body']],
        ['root', 'first', 'second'],
      );
      expect(sent().skip(1).map(relationIn), [
        threadRelation(sentRoot.id, answers: sentRoot.id, isFallingBack: true),
        threadRelation(sentRoot.id, answers: first.id, isFallingBack: true),
      ]);
    });

    test('falls back when the answered message is taken back', () async {
      final root = text('root', sender: bob);
      final other = inThread(idOf(root), 'other');
      final timeline = await chat([root, other]);
      final target = SendTarget(threadId: idOf(root));
      server.goOffline();
      await timeline.send('question', target: target);
      final question = await timeline.message('question', Delivery.sending);
      await timeline.send(
        'more',
        target: SendTarget(replyTo: question.id, threadId: idOf(root)),
      );
      await timeline.cancel(question.id);
      server.isOnline = true;
      await timeline.message('more', Delivery.sent);
      expect(
        relationIn(sent().single),
        threadRelation(idOf(root), answers: idOf(other), isFallingBack: true),
      );
    });

    test('marks what the server refuses, and never drops the thread', () async {
      final timeline = await chat([text('before', sender: bob)]);
      const target = SendTarget(threadId: r'$notloaded');
      var isRefused = true;
      final start = '/rooms/${Uri.encodeComponent(roomId)}/send/';
      server.overrides[start] = (call) => isRefused
          ? (400, {'errcode': 'M_UNKNOWN', 'error': 'invented'})
          : (200, {'event_id': r'$accepted'});
      await timeline.send('kept', target: target);
      final failed = await timeline.message('kept', Delivery.failed);
      expect(failed.threadId, target.threadId);
      await close();
      final again = await open();
      expect(
        (await again.message('kept', Delivery.failed)).threadId,
        target.threadId,
      );
      await again.retry(failed.id);
      while (sent().length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await again.message('kept', Delivery.failed);
      // With other words it still says where it belongs.
      isRefused = false;
      await again.edit(failed.id, 'other words');
      final message = await again.message('other words', Delivery.sent);
      expect(message.threadId, target.threadId);
      expect(sent(), hasLength(3));
      expect(
        sent().map(relationIn),
        everyElement(
          threadRelation(
            target.threadId,
            answers: target.threadId,
            isFallingBack: true,
          ),
        ),
      );
    });

    test('is refused where it would stand in the wrong place', () async {
      final root = text('root', sender: bob);
      final id = idOf(root);
      final answer = inThread(id, 'answer');
      final beside = text('beside', sender: bob);
      final change = edit(id, 'new root', sender: bob);
      final liked = reaction(id, '👍', sender: bob);
      final timeline = await chat([root, answer, beside, change, liked]);
      for (final target in [
        // An answer to another lane, in both directions.
        SendTarget(replyTo: idOf(beside), threadId: id),
        SendTarget(replyTo: idOf(answer), threadId: idOf(beside)),
        // No thread can begin there.
        SendTarget(threadId: idOf(answer)),
        SendTarget(threadId: idOf(change)),
        SendTarget(threadId: idOf(liked)),
        const SendTarget(threadId: ''),
        const SendTarget(threadId: 'nothing'),
      ]) {
        await expectLater(
          timeline.send('x', target: target),
          failsWith(AccountFailure.refused),
          reason: '${target.replyTo} ${target.threadId}',
        );
      }
      expect(timeline.state.messages, hasLength(3));
      expect(sent(), isEmpty);
    });

    test('a poll stands in a thread and can begin one, its end and its votes '
        'cannot', () async {
      const poll = 'org.matrix.msc3381.poll';
      Map<String, Object?> start(String question, [Object? root]) => event(
        '$poll.start',
        {
          '$poll.start': {
            'question': {'org.matrix.msc1767.text': question},
            'answers': [
              {'id': 'a', 'org.matrix.msc1767.text': 'Yes'},
              {'id': 'b', 'org.matrix.msc1767.text': 'No'},
            ],
          },
          if (root != null) 'm.relates_to': threadRelation(root, answers: root),
        },
        sender: bob,
      );
      Map<String, Object?> about(Object? id, String kind) =>
          event('$poll.$kind', {
            'm.relates_to': {'rel_type': 'm.reference', 'event_id': id},
            '$poll.$kind': kind == 'end'
                ? <String, Object?>{}
                : {
                    'answers': ['a'],
                  },
          }, sender: bob);
      final first = start('Which day?');
      final root = text('root', sender: bob);
      final inside = start('Which hut?', idOf(root));
      final vote = about(idOf(first), 'response');
      final end = about(idOf(first), 'end');
      final timeline = await chat([first, root, inside, vote, end]);
      expect(find(timeline, idOf(first)).threadId, isNull);
      final other = await arrives(timeline, idOf(inside));
      expect(other.content, isA<PollContent>());
      expect(other.threadId, idOf(root));
      for (final wrong in [vote, end, inside]) {
        await expectLater(
          timeline.send('x', target: SendTarget(threadId: idOf(wrong))),
          failsWith(AccountFailure.refused),
        );
      }
      expect(sent(), isEmpty);
      await timeline.send('in it', target: SendTarget(threadId: idOf(first)));
      await timeline.shows((s) => s.messages.first.delivery == Delivery.sent);
      expect(
        relationIn(sent().single),
        allOf(
          containsPair('rel_type', 'm.thread'),
          containsPair('event_id', idOf(first)),
        ),
      );
    });

    test('puts all files of one step into the thread', () async {
      final root = text('root', sender: bob);
      final other = inThread(idOf(root), 'other');
      final timeline = await chat([root, other]);
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 4, 5, 6, 7]);
      await timeline.attachments.send([
        for (final name in ['1.jpg', '2.jpg'])
          NewAttachment(
            kind: AttachmentKind.picture,
            name: name,
            bytes: Stream.value(jpeg),
          ),
      ], target: SendTarget(replyTo: idOf(other), threadId: idOf(root)));
      final state = await timeline.shows(
        (s) => s.messages.where((m) => m.delivery == Delivery.sent).length == 2,
      );
      final [second, first] = state.messages.take(2).toList();
      expect([first.threadId, second.threadId], [idOf(root), idOf(root)]);
      expect(sent().map(relationIn), [
        threadRelation(idOf(root), answers: idOf(other), isFallingBack: false),
        threadRelation(idOf(root), answers: first.id, isFallingBack: true),
      ]);
    });
  });

  group('a first message that is an own one', () {
    final start = '/rooms/${Uri.encodeComponent(roomId)}/send/';

    test('has its new ID in answers that still wait', () async {
      final timeline = await chat([text('before', sender: bob)]);
      server.goOffline();
      await timeline.send('root');
      final root = await timeline.message('root', Delivery.sending);
      await timeline.send('answer', target: SendTarget(threadId: root.id));
      expect(
        (await timeline.message('answer', Delivery.sending)).threadId,
        root.id,
      );
      server.overrides[start] = (call) => call.body['body'] == 'root'
          ? (200, {'event_id': r'$accepted'})
          : (502, 'no');
      server.isOnline = true;
      await timeline.message('root', Delivery.sent);
      await timeline.shows(
        (s) => s.messages.any(
          (m) =>
              m.content == const TextContent('answer') &&
              m.threadId == r'$accepted',
        ),
      );
      expect(
        (await timeline.message('answer', Delivery.sending)).threadId,
        r'$accepted',
      );
    });

    test('and its answer can be answered before they come back', () async {
      final timeline = await chat(
        [text('before', sender: bob)],
        state: [encryption()],
      );
      server.goOffline();
      await timeline.send('root');
      final root = await timeline.message('root', Delivery.sending);
      await timeline.send('answer', target: SendTarget(threadId: root.id));
      await timeline.message('answer', Delivery.sending);
      server.isOnline = true;
      final sentRoot = await timeline.message('root', Delivery.sent);
      final answer = await timeline.message('answer', Delivery.sent);
      await timeline.send(
        'real',
        target: SendTarget(replyTo: answer.id, threadId: sentRoot.id),
      );
      final real = await timeline.message('real', Delivery.sent);
      expect((real.threadId, real.replyTo?.id), (sentRoot.id, answer.id));
      expect(
        relationIn(sent().last),
        threadRelation(sentRoot.id, answers: answer.id, isFallingBack: false),
      );
    });

    for (final isEdited in [false, true]) {
      test('takes its answers along when it is sent again'
          '${isEdited ? ' with other words' : ''}', () async {
        final timeline = await chat([text('before', sender: bob)]);
        var isRefused = true;
        var count = 0;
        server.overrides[start] = (call) => isRefused
            ? (400, {'errcode': 'M_UNKNOWN', 'error': 'invented'})
            : (200, {'event_id': '\$accepted${count++}'});
        server.goOffline();
        await timeline.send('root');
        final root = await timeline.message('root', Delivery.sending);
        final target = SendTarget(threadId: root.id);
        await timeline.send('first', target: target);
        await timeline.send('second', target: target);
        server.isOnline = true;
        for (final body in ['root', 'first', 'second']) {
          await timeline.message(body, Delivery.failed);
        }
        // Without its first message no answer leaves.
        expect({for (final call in sent()) call.body['body']}, {'root'});
        server.calls.clear();
        isRefused = false;
        isEdited
            ? await timeline.edit(root.id, 'root, changed')
            : await timeline.retry(root.id);
        await timeline.message('second', Delivery.sent);
        expect(
          [for (final call in sent()) call.body['body']],
          [isEdited ? 'root, changed' : 'root', 'first', 'second'],
        );
        expect(sent().skip(1).map(relationIn), [
          for (final last in [r'$accepted0', r'$accepted1'])
            threadRelation(r'$accepted0', answers: last, isFallingBack: true),
        ]);
      });
    }

    test('is known by its first ID when it is far up', () async {
      final timeline = await chat([text('before', sender: bob)]);
      server.goOffline();
      await timeline.send('root');
      final first = await timeline.message('root', Delivery.sending);
      server.isOnline = true;
      final root = await timeline.message('root', Delivery.sent);
      expect(root.id, isNot(first.id));
      final last = text('last', sender: bob);
      server.pushRoom(
        timeline: [
          for (var i = 0; i < 45; i++) text('$i', sender: bob),
          last,
        ],
      );
      await arrives(timeline, idOf(last));
      await close();
      final again = await open();
      expect(again.state.messages.any((m) => m.id == root.id), isFalse);
      // As from a draft that was written while it waited.
      await again.send('late', target: SendTarget(threadId: first.id));
      expect((await again.message('late', Delivery.sent)).threadId, root.id);
      expect(
        relationIn(sent().last),
        threadRelation(root.id, answers: root.id, isFallingBack: true),
      );
    });
  });

  group('in a chat that is bridged', () {
    Map<String, Object?> features(Object? content) => event(
      'com.beeper.room_features',
      {'thread': ?content},
      stateKey: 'invented://chat',
    );

    for (final type in ['m.bridge', 'uk.half-shot.bridge']) {
      test('threads need its word: $type', () async {
        final root = text('root', sender: bob);
        final answer = inThread(idOf(root), 'answer');
        final timeline = await chat(
          [root, answer],
          state: [
            event(type, {'protocol': <String, Object?>{}}, stateKey: 'x'),
          ],
        );
        Future<void> says(Object? content, {required bool isThere}) async {
          final marker = text('says $content', sender: bob);
          server.pushRoom(timeline: [features(content), marker]);
          await arrives(timeline, idOf(marker));
          final rights = timeline.state.rights;
          expect(rights.canSend, isTrue);
          expect(
            (rights.canStartThread, rights.sendsThreads),
            (isThere, isThere),
            reason: '$content',
          );
        }

        expect(timeline.state.rights.sendsThreads, isFalse);
        for (final odd in [null, 0, -2, '1', true]) {
          await says(odd, isThere: false);
        }
        // The thread is there all the same, and an answer goes out plain.
        expect(find(timeline, idOf(answer)).threadId, idOf(root));
        await expectLater(
          timeline.send('x', target: SendTarget(threadId: idOf(root))),
          failsBecause(RefusalReason.notAllowed),
        );
        await timeline.send('plain', target: SendTarget(replyTo: idOf(answer)));
        await timeline.message('plain', Delivery.sent);
        expect(relationIn(sent().single), {
          'm.in_reply_to': {'event_id': idOf(answer)},
        });
        await says(1, isThere: true);
        await says(2, isThere: true);
        await says(null, isThere: false);
        // A mark that was taken off.
        final last = text('no bridge', sender: bob);
        server.pushRoom(
          timeline: [
            event(type, {}, stateKey: 'x'),
            last,
          ],
        );
        await arrives(timeline, idOf(last));
        expect(timeline.state.rights.canStartThread, isTrue);
      });
    }

    test('nobody who may not write starts a thread', () async {
      final timeline = await chat(
        [text('root', sender: bob)],
        state: [
          event('m.room.power_levels', {
            'users': {userId: 0},
            'events_default': 50,
          }, stateKey: ''),
        ],
      );
      expect(timeline.state.rights.canStartThread, isFalse);
      expect(timeline.state.rights.sendsThreads, isFalse);
    });
  });

  group('reading', () {
    test('answers with, without and with an unclear fallback', () async {
      final root = text('root', sender: bob);
      final id = idOf(root);
      final first = inThread(id, 'first');
      Map<String, Object?> says(String body, Map<String, Object?> relation) =>
          event('m.room.message', {
            'msgtype': 'm.text',
            'body': body,
            'm.relates_to': relation,
          }, sender: carol);
      // Apps that send no fallback, and some that do not say that it is one.
      final bare = says('bare', threadRelation(id));
      final unsaid = says('unsaid', threadRelation(id, answers: idOf(first)));
      final odd = says(
        'odd',
        threadRelation(id, answers: idOf(first), isFallingBack: 'true'),
      );
      final real = says(
        'real',
        threadRelation(id, answers: idOf(first), isFallingBack: false),
      );
      final plain = reply(idOf(first), 'plain', sender: carol);
      final timeline = await chat([
        root,
        first,
        bare,
        unsaid,
        odd,
        real,
        plain,
      ]);
      final seen = {
        for (final m in timeline.state.messages)
          (m.content as TextContent).text: (m.threadId, m.replyTo?.id),
      };
      expect(seen, {
        'root': (null, null),
        'first': (id, null),
        'bare': (id, null),
        // By the specification an answer is a real one unless it says not.
        'unsaid': (id, idOf(first)),
        'odd': (id, idOf(first)),
        'real': (id, idOf(first)),
        // A plain answer never opens a lane.
        'plain': (null, idOf(first)),
      });
    });

    test('edits and reactions are where their message is', () async {
      final root = text('root', sender: bob);
      final other = text('other', sender: bob);
      final answer = inThread(idOf(root), 'answer');
      final change = edit(idOf(answer), 'changed', sender: bob);
      // It names another thread within its new content.
      change['content'] = {
        ...change['content']! as Map<String, Object?>,
        'm.new_content': {
          'msgtype': 'm.text',
          'body': 'changed',
          'm.relates_to': threadRelation(idOf(other)),
        },
      };
      final timeline = await chat([
        root,
        other,
        answer,
        change,
        edit(idOf(other), 'other, changed', sender: bob),
        reaction(idOf(answer), '👍', sender: carol),
      ]);
      expect(timeline.state.messages, hasLength(3));
      final shown = find(timeline, idOf(answer));
      expect(shown.content, const TextContent('changed'));
      expect(shown.threadId, idOf(root));
      expect(shown.reactions.single.symbol, '👍');
      expect(find(timeline, idOf(other)).threadId, isNull);
      // And in what the search and the chat list are made of.
      expect(await notes(), {idOf(answer): idOf(root)});
    });

    test('an edited first message is still the first one', () async {
      final root = text('root', sender: bob);
      final answer = inThread(idOf(root), 'answer');
      final timeline = await chat([root, answer]);
      server.pushRoom(timeline: [edit(idOf(root), 'new root', sender: bob)]);
      await timeline.shows(
        (s) => s.messages.last.content == const TextContent('new root'),
      );
      expect(find(timeline, idOf(answer)).threadId, idOf(root));
      expect(find(timeline, idOf(root)).threadId, isNull);
    });

    test('a first message that is not here changes nothing', () async {
      final answer = inThread(r'$faraway', 'answer');
      final real = inThread(
        r'$faraway',
        'real',
        answers: idOf(answer),
        isFallingBack: false,
      );
      final timeline = await chat([answer, real]);
      expect(find(timeline, idOf(answer)).threadId, r'$faraway');
      expect(find(timeline, idOf(answer)).replyTo, isNull);
      expect(find(timeline, idOf(real)).threadId, r'$faraway');
      // Nobody asks for it: the chat shows it as it always did.
      expect(server.calls.where((c) => c.path.contains('/event/')), isEmpty);
    });

    test('a quoted and a pinned message say their thread', () async {
      final root = text('root', sender: bob);
      final answer = inThread(idOf(root), 'answer');
      final far = {...inThread(idOf(root), 'far'), 'event_id': r'$far'};
      final gone = {...inThread(idOf(root), 'gone'), 'event_id': r'$gone'};
      for (final event in [far, gone]) {
        server.overrides['/rooms/${Uri.encodeComponent(roomId)}/event/'
            '${Uri.encodeComponent(idOf(event))}'] = (_) =>
            (200, event);
      }
      final quoting = reply(idOf(answer), 'quoting', sender: carol);
      final quotingFar = reply(r'$far', 'quoting far', sender: carol);
      final timeline = await chat([root, answer, quoting, quotingFar]);
      server.pushRoom(
        timeline: [
          event('m.room.pinned_events', {
            'pinned': [idOf(answer), r'$far', idOf(root)],
          }, stateKey: ''),
        ],
      );
      await timeline.shows((s) => s.pins.length == 3);
      await timeline.loadPins();
      final state = await timeline.shows(
        (s) => s.pins.every((p) => p.message.state == ReferenceState.found),
      );
      expect(
        [for (final pin in state.pins) pin.message.message!.threadId],
        [idOf(root), idOf(root), null],
      );
      expect(
        find(timeline, idOf(quoting)).replyTo!.message!.threadId,
        idOf(root),
      );
      expect(
        find(timeline, idOf(quotingFar)).replyTo!.message!.threadId,
        idOf(root),
      );
      expect(find(timeline, idOf(quoting)).threadId, isNull);
      // One that is answered in its thread though it is only pinned.
      await timeline.send(
        'to far',
        target: SendTarget(replyTo: r'$far', threadId: idOf(root)),
      );
      await timeline.message('to far', Delivery.sent);
      expect(
        relationIn(sent().single),
        threadRelation(idOf(root), answers: r'$far', isFallingBack: false),
      );
      // None can begin there, and that is known before the server says it.
      await expectLater(
        timeline.send('below', target: const SendTarget(threadId: r'$far')),
        failsWith(AccountFailure.refused),
      );
    });

    test('everything odd stands in the main lane', () async {
      final root = text('root', sender: bob);
      final inside = inThread(idOf(root), 'inside');
      final self = text('self', sender: bob);
      self['content'] = inThread(idOf(self), 'self')['content'];
      // Each says that it is in the thread of the other.
      final a = text('a', sender: bob);
      final b = inThread(idOf(a), 'b');
      a['content'] = inThread(idOf(b), 'a')['content'];
      Map<String, Object?> odd(Object? relation) => event('m.room.message', {
        'msgtype': 'm.text',
        'body': 'odd',
        'm.relates_to': relation,
      }, sender: bob);
      final strange = [
        odd('text'),
        odd([idOf(root)]),
        odd(threadRelation(5)),
        odd(threadRelation({'event_id': idOf(root)})),
        odd(threadRelation('')),
        odd(threadRelation(r'$')),
        odd(threadRelation('root')),
        odd(threadRelation('\$${'x' * 300}')),
        odd({...threadRelation(idOf(root)), 'rel_type': 'org.example.thread'}),
        odd({...threadRelation(idOf(root)), 'rel_type': 7}),
      ];
      final below = inThread(idOf(inside), 'below');
      final timeline = await chat([
        root,
        inside,
        self,
        a,
        b,
        ...strange,
        below,
      ]);
      for (final message in [root, self, ...strange]) {
        expect(find(timeline, idOf(message)).threadId, isNull);
      }
      expect(find(timeline, idOf(inside)).threadId, idOf(root));
      // No chain is followed, so a circle ends at once.
      expect(find(timeline, idOf(below)).threadId, idOf(inside));
      expect(find(timeline, idOf(a)).threadId, idOf(b));
      expect(find(timeline, idOf(b)).threadId, idOf(a));

      // Deleted, they say the same as before.
      server.pushRoom(
        timeline: [
          for (final message in [inside, self, a, ...strange, below])
            redaction(idOf(message), sender: bob),
        ],
      );
      await deleted(timeline, idOf(below));
      Map<String, String?> threads(ChatTimeline timeline) => {
        for (final m in timeline.state.messages) m.id: m.threadId,
      };
      final before = threads(timeline);
      expect(before[idOf(inside)], idOf(root));
      expect(before[idOf(self)], isNull);
      await close();
      expect(threads(await open()), before);
    });

    test('a thread of another chat shows nothing of that chat', () async {
      const other = '!other:example.test';
      final secret = text('secret of the other chat', sender: bob);
      final timeline = await chat([text('here', sender: bob)]);
      server.pushOther('join', other, {
        'timeline': {
          'events': [secret],
        },
      });
      final answer = inThread(
        idOf(secret),
        'answer',
        answers: idOf(secret),
        isFallingBack: false,
      );
      server.pushRoom(timeline: [answer]);
      await arrives(timeline, idOf(answer));
      await timeline.shows(
        (s) => s.messages.first.replyTo?.state == ReferenceState.missing,
      );
      expect('${find(timeline, idOf(answer)).replyTo!.message}', 'null');
    });
  });

  group('encrypted', () {
    test('only the relation outside counts', () async {
      final root = text('root', sender: bob);
      final other = text('other', sender: bob);
      final timeline = await chat([root, other]);
      final device = FakeDevice(bob, 'BOBS');
      final session = device.newSession();
      Map<String, Object?> says(
        String body, {
        Map<String, Object?>? inside,
        Map<String, Object?>? outside,
      }) => session.hide(
        'm.room.message',
        {'msgtype': 'm.text', 'body': body, 'm.relates_to': ?inside},
        sender: bob,
        relation: outside,
      );
      final here = threadRelation(idOf(root), isFallingBack: true);
      final there = threadRelation(idOf(other), isFallingBack: true);
      final messages = {
        'outside': says('outside', outside: here),
        'inside': says('inside', inside: here),
        'both': says('both', inside: there, outside: here),
        'neither': says('neither'),
        'answer inside': says(
          'answer inside',
          inside: {
            'm.in_reply_to': {'event_id': idOf(root)},
          },
        ),
      };
      server.pushRoom(state: [encryption()], timeline: [...messages.values]);
      await arrives(timeline, idOf(messages.values.last));
      Map<String, String?> threads(ChatTimeline timeline) => {
        for (final MapEntry(:key, value: event) in messages.entries)
          key: find(timeline, idOf(event)).threadId,
      };
      final expected = {
        'outside': idOf(root),
        'inside': null,
        'both': idOf(root),
        'neither': null,
        'answer inside': null,
      };
      // Before the key is there, and once it opens them.
      expect(
        find(timeline, idOf(messages['outside']!)).content,
        const TypeMatcher<UndecryptableContent>(),
      );
      expect(threads(timeline), expected);
      device.share(session, server);
      await timeline.shows(
        (s) => s.messages.take(5).every((m) => m.content is TextContent),
      );
      expect(threads(timeline), expected);
      expect(find(timeline, idOf(messages['answer inside']!)).replyTo, isNull);
      final noted = {
        idOf(messages['outside']!): idOf(root),
        idOf(messages['both']!): idOf(root),
      };
      expect(await notes(), noted);
      await close();
      expect(threads(await open()), expected);
      expect(await notes(), noted);
      await close();

      // An earlier version stored the inner relation with the opened message.
      final kept = {
        idOf(messages['inside']!): here,
        idOf(messages['answer inside']!): {
          'm.in_reply_to': {'event_id': idOf(root)},
        },
      };
      await storage.inspect('matrix', (db) async {
        await ThreadNotes.remove(db);
        for (final MapEntry(key: id, value: relation) in kept.entries) {
          final rows = await db.query('box_events', where: "k LIKE '%|$id'");
          final row = jsonDecode(rows.single['v']! as String) as Map;
          expect(row['original_source'], isNotNull);
          (row['content'] as Map)['m.relates_to'] = relation;
          await db.update('box_events', {
            'v': jsonEncode(row),
          }, where: "k LIKE '%|$id'");
        }
      });
      final old = await open();
      expect(threads(old), expected);
      expect(find(old, idOf(messages['answer inside']!)).replyTo, isNull);
      for (var i = 0; i < 500; i++) {
        if ((await notes()).length >= noted.length) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      // And when such a row is written again.
      await close();
      await storage.inspect(
        'matrix',
        (db) => db.execute('UPDATE box_events SET v = v'),
      );
      expect(await notes(), noted);
    });
  });

  group('a deleted message', () {
    test('stays in its thread, live and after a restart', () async {
      final root = text('root', sender: bob);
      final id = idOf(root);
      final [a, b, c] = [
        for (final body in ['a', 'b', 'c']) inThread(id, body),
      ];
      final timeline = await chat([root, a, b]);
      server.pushRoom(timeline: [redaction(idOf(a), sender: bob)]);
      expect((await deleted(timeline, idOf(a))).threadId, id);
      // Written and deleted within one answer of the server.
      server.pushRoom(
        timeline: [
          c,
          redaction(idOf(c), sender: bob),
        ],
      );
      expect((await deleted(timeline, idOf(c))).threadId, id);
      // By the user, while the server does not answer yet.
      server.goOffline();
      await timeline.delete(idOf(b));
      expect((await deleted(timeline, idOf(b))).threadId, id);
      server.isOnline = true;
      await timeline.shows((s) => s.messages.every((m) => m.pending.isEmpty));
      expect(find(timeline, idOf(b)).threadId, id);
      await close();

      // The control: no row tells it any more.
      final rows = await storage.inspect(
        'matrix',
        (db) => db.query('box_events', columns: ['v']),
      );
      expect(rows.where((row) => '${row['v']}'.contains('m.thread')), isEmpty);
      final again = await open();
      for (final message in [a, b, c]) {
        final shown = find(again, idOf(message));
        expect(shown.content, isA<RedactedContent>());
        expect(shown.threadId, id);
      }
      expect(find(again, id).threadId, isNull);
    });

    test('that comes deleted is in the thread it had here', () async {
      final root = text('root', sender: bob);
      final id = idOf(root);
      final a = inThread(id, 'a');
      final never = inThread(id, 'never seen');
      Map<String, Object?> pruned(Map<String, Object?> event) => {
        ...event,
        'content': <String, Object?>{},
        'unsigned': {'redacted_because': redaction(idOf(event), sender: bob)},
      };
      final timeline = await chat([root, a]);
      await close();
      server.pushRoom(
        timeline: [
          pruned(a),
          pruned(never),
          text('newest', sender: bob),
        ],
        gapFrom: 'gap',
      );
      account = await storage.openAccount(httpClient: server);
      final again = await account!.openTimeline(roomId);
      await again.message('newest');
      expect(timeline.state.messages, hasLength(2));
      expect((await deleted(again, idOf(a))).threadId, id);
      // Nobody can know that of one this device never saw whole.
      expect((await deleted(again, idOf(never))).threadId, isNull);
      await close();
      final last = await open();
      expect(find(last, idOf(a)).threadId, id);
      expect(find(last, idOf(never)).threadId, isNull);
    });

    test('is still in it as a quote', () async {
      final root = text('root', sender: bob);
      final a = inThread(idOf(root), 'a');
      final timeline = await chat([
        root,
        a,
        for (var i = 0; i < 40; i++) text('$i', sender: bob),
      ]);
      await timeline.loadUntil(idOf(a));
      server.pushRoom(timeline: [redaction(idOf(a), sender: bob)]);
      await deleted(timeline, idOf(a));
      await close();
      final again = await open();
      expect(again.state.messages.any((m) => m.id == idOf(a)), isFalse);
      final late = reply(idOf(a), 'late', sender: carol);
      server.pushRoom(timeline: [late]);
      await arrives(again, idOf(late));
      await again.shows(
        (s) => s.messages.first.replyTo?.state == ReferenceState.found,
      );
      final quoted = again.state.messages.first.replyTo!.message!;
      expect(quoted.content, isA<RedactedContent>());
      expect(quoted.threadId, idOf(root));
    });
  });

  group('the notes', () {
    test('outlast the end of a session, and go with the messages', () async {
      final root = text('root', sender: bob);
      final a = inThread(idOf(root), 'a');
      final timeline = await chat([root, a]);
      server.pushRoom(timeline: [redaction(idOf(a), sender: bob)]);
      await deleted(timeline, idOf(a));
      server.endSession(soft: false);
      await account!.reaches(AccountState.ended);
      expect(await notes(), {idOf(a): idOf(root)});
      await account!.deleteEndedData();
      await close();
      await storage.inspect('matrix', (db) async {
        final left = await db.query(
          'sqlite_master',
          where: "name LIKE 'thread_%'",
        );
        expect(left, isEmpty);
        expect(await db.query('box_events'), isEmpty);
      });
      // Whoever signs in next begins with new ones.
      await chat([root, a]);
      expect(await notes(), {idOf(a): idOf(root)});
    });

    test('go with a chat that is left', () async {
      final root = text('root', sender: bob);
      await chat([root, inThread(idOf(root), 'a')]);
      expect(await notes(), hasLength(1));
      server.pushLeave();
      await until(account!.chatUpdates, () => account!.chats, (c) => c.isEmpty);
      await close();
      expect(await notes(), isEmpty);
    });

    /// Takes everything away that a version without threads did not have.
    Future<void> makeOld(Storage storage) =>
        storage.inspect('matrix', ThreadNotes.remove);

    test('are made for what an earlier version stored', () async {
      final root = text('root', sender: bob);
      final id = idOf(root);
      final answers = [for (var i = 0; i < 60; i++) inThread(id, '$i')];
      final timeline = await chat([root, ...answers]);
      await timeline.loadUntil(idOf(answers[5]));
      server.pushRoom(timeline: [redaction(idOf(answers[5]), sender: bob)]);
      await deleted(timeline, idOf(answers[5]));
      await close();
      await makeOld(storage);

      // What is deleted before its turn comes is noted by the deletion.
      server.pushRoom(timeline: [redaction(idOf(answers[7]), sender: bob)]);
      final again = await open();
      await account!.reaches(AccountState.online);
      await again.loadUntil(idOf(answers[5]));
      expect((await deleted(again, idOf(answers[7]))).threadId, id);
      final expected = {
        for (final (i, answer) in answers.indexed)
          if (i != 5) idOf(answer): id,
      };
      for (var i = 0; i < 500; i++) {
        if ((await notes()).length == expected.length) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await notes(), expected);
      // Only what was deleted before there were notes is lost.
      expect(find(again, idOf(answers[5])).threadId, isNull);
    });

    test('go on where the program ended, at every step', () async {
      final root = text('root', sender: bob);
      final answers = [for (var i = 0; i < 25; i++) inThread(idOf(root), '$i')];
      await chat([root, ...answers]);
      await close();
      final whole = await notes();
      expect(whole, hasLength(25));
      await makeOld(storage);
      for (var end = 0; end < 12; end++) {
        final copy = storage.snapshot();
        addTearDown(copy.delete);
        await copy.inspect('matrix', (db) async {
          final some = ThreadNotes(() => db);
          await some.install();
          for (var i = 0; i < end; i++) {
            await some.noteOlder(3);
          }
        });
        // Here it ends. Another start, with other steps.
        await copy.inspect('matrix', (db) async {
          final rest = ThreadNotes(() => db);
          await rest.install();
          while (await rest.noteOlder(4)) {}
          expect(await rest.noteOlder(4), isFalse);
        });
        expect(await notes(copy), whole, reason: 'after $end steps');
      }
    });

    test('never stop a row, however odd it is', () async {
      final rows = {
        'deep':
            '{"content":{"m.relates_to":{"rel_type":"m.thread",'
            '"event_id":"\$r"},"x":${'[' * 1200}${']' * 1200}}}',
        'broken': '{"content":',
        'empty': '',
        'list': '[]',
        'number': jsonEncode({
          'content': {'m.relates_to': threadRelation(5)},
        }),
        'text': jsonEncode({
          'content': {'m.relates_to': 'm.thread'},
        }),
        'right': jsonEncode({
          'content': {'m.relates_to': threadRelation(r'$r')},
        }),
      };
      await chat([]);
      await close();
      Future<List<Map<String, Object?>>> noted(Database db) =>
          db.query('thread_events');
      final right = [
        {'k': r'!c|$right', 'root': r'$r'},
      ];
      await storage.inspect('matrix', (db) async {
        expect(await db.rawQuery('PRAGMA recursive_triggers'), [
          {'recursive_triggers': 0},
        ]);
        for (final MapEntry(:key, :value) in rows.entries) {
          for (var i = 0; i < 2; i++) {
            await db.insert('box_events', {
              'k': '!c|\$$key',
              'v': value,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          await db.update('box_events', {'v': value}, where: "k = '!c|\$$key'");
        }
        expect(await noted(db), right);
        // The same for rows that were there before.
        await ThreadNotes.remove(db);
        final notes = ThreadNotes(() => db);
        await notes.install();
        expect(await noted(db), isEmpty);
        await notes.noteAllOlder();
        expect(await noted(db), right);
      });
    });

    test('are asked through an index', () async {
      final root = text('root', sender: bob);
      await chat([root, inThread(idOf(root), 'a')]);
      final threads = (account!.sdkClient! as MatrixClient).store.threads;
      expect(await threads.messagesIn(roomId, idOf(root)), hasLength(1));
      expect(await threads.messagesIn('!room', idOf(root)), isEmpty);
      await close();
      final plan = await storage.inspect(
        'matrix',
        (db) => db.rawQuery(
          'EXPLAIN QUERY PLAN SELECT k FROM thread_events '
          'WHERE root = ? AND k >= ? AND k < ?',
          ['r', 'a', 'b'],
        ),
      );
      expect('$plan', contains('thread_events_in (root=? AND k>? AND k<?)'));
    });
  });
}
