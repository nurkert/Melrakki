// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/action_queue.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/work_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

/// What is done with a message: how it is shown, sent, refused and repeated.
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

  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    int ownPower = 100,
  }) async {
    final account = await open();
    await account.signInTo(server);
    await account.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        event('m.room.power_levels', {
          'users': {userId: ownPower},
          'events': {'m.room.pinned_events': 50},
          'redact': 50,
        }, stateKey: ''),
      ],
    );
    return account.openTimeline(roomId);
  }

  /// Closes the program and opens the chat again.
  Future<ChatTimeline> restart() async {
    await account!.close();
    return (await open()).openTimeline(roomId);
  }

  Iterable<Call> sent([String part = '/send/']) =>
      server.calls.where((c) => c.path.contains(part) && c.method == 'PUT');

  /// Answers requests with [part] in the path, the others as always.
  void answer(String part, Answer reply) {
    final before = server.overrides['/rooms/'];
    server.overrides['/rooms/'] = (call) => call.path.contains(part)
        ? reply(call)
        : before?.call(call) ??
              (
                call.path.contains('/event/') ||
                        call.path.contains('/state/') && call.method == 'GET'
                    ? 404
                    : 200,
                {
                  'event_id': '\$${call.path.split('/').last}',
                  'errcode': 'M_NOT_FOUND',
                  'chunk': <Object?>[],
                },
              );
  }

  Stream<void> ticks() =>
      Stream<void>.periodic(const Duration(milliseconds: 20));

  Iterable<Call> redactions() => sent('/redact/');

  void refuse(String part) =>
      answer(part, (_) => (403, {'errcode': 'M_FORBIDDEN'}));

  Message find(TimelineState state, Object? id) =>
      state.messages.firstWhere((m) => m.id == id);

  /// Waits until the message [id] is like [test] says.
  Future<Message> shown(
    ChatTimeline timeline,
    Object? id,
    bool Function(Message m) test,
  ) async => find(
    await timeline.shows((s) => s.messages.any((m) => m.id == id && test(m))),
    id,
  );

  String textOf(Message m) => (m.content as TextContent).text;

  group('an answer', () {
    test('shows the message it answers, also when that changes', () async {
      final first = text('first', sender: bob);
      final timeline = await chat([first]);
      await timeline.send(
        'yes',
        target: SendTarget(replyTo: first['event_id']! as String),
      );
      var message = await timeline.message('yes', Delivery.sent);
      expect(message.replyTo!.state, ReferenceState.found);
      expect(textOf(message.replyTo!.message!), 'first');
      expect(message.replyTo!.message!.senderName, 'Bob');
      expect(sent().single.body, {
        'msgtype': 'm.text',
        'body': 'yes',
        'm.mentions': {
          'user_ids': [bob],
        },
        'm.relates_to': {
          'm.in_reply_to': {'event_id': first['event_id']},
        },
      });

      server.pushRoom(timeline: [edit(first['event_id'], 'new', sender: bob)]);
      message = await shown(
        timeline,
        message.id,
        (m) => m.replyTo!.message!.content == const TextContent('new'),
      );
      server.pushRoom(timeline: [redaction(first['event_id'], sender: bob)]);
      await shown(
        timeline,
        message.id,
        (m) => m.replyTo!.message!.content is RedactedContent,
      );
    });

    test('fetches a message that is not loaded', () async {
      final old = {...text('long ago', sender: bob), 'room_id': roomId};
      final id = old['event_id']! as String;
      final fetched = Completer<(int, Object)>();
      answer('/event/', (_) => fetched.future);
      final answering = reply(id, 'yes', sender: bob);
      final timeline = await chat([answering]);
      var message = find(timeline.state, answering['event_id']);
      expect(message.replyTo, MessageReference(id, ReferenceState.notLoaded));
      fetched.complete((200, old));
      message = await shown(
        timeline,
        message.id,
        (m) => m.replyTo!.state == ReferenceState.found,
      );
      expect(textOf(message.replyTo!.message!), 'long ago');
      // It has no place in the list.
      expect(timeline.state.messages, hasLength(1));

      server.pushRoom(
        timeline: [redaction(id, sender: bob, reason: 'oops')],
      );
      message = await shown(
        timeline,
        message.id,
        (m) => m.replyTo!.message!.content is RedactedContent,
      );
      expect(
        message.replyTo!.message!.content,
        const RedactedContent(byId: bob, byName: 'Bob', reason: 'oops'),
      );
    });

    test('is not fetched while the server asks for less', () async {
      var calls = 0;
      answer('/event/', (_) {
        calls++;
        return (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 60000});
      });
      final timeline = await chat([
        for (var i = 0; i < 20; i++) reply('\$gone$i', '$i', sender: bob),
      ]);
      for (var i = 0; i < 5; i++) {
        server.pushRoom(timeline: [text('news $i', sender: bob)]);
        await timeline.message('news $i');
      }
      expect(calls, 1);
    });

    test('is fetched less often from a server in trouble', () async {
      var calls = 0;
      answer('/event/', (_) {
        calls++;
        return (502, 'down');
      });
      final timeline = await chat([
        for (var i = 0; i < 20; i++) reply('\$gone$i', '$i', sender: bob),
      ]);
      final watch = Stopwatch()..start();
      for (var i = 0; watch.elapsed < const Duration(seconds: 2); i++) {
        server.pushRoom(timeline: [text('news $i', sender: bob)]);
        await timeline.message('news $i');
      }
      expect(calls, inInclusiveRange(1, 3));
    });

    test('says when the message is not there, or another one came', () async {
      final wrong = text('something else', sender: bob);
      answer(
        '/event/',
        (call) => call.path.endsWith('other')
            ? (200, {...wrong, 'room_id': roomId})
            : (404, {'errcode': 'M_NOT_FOUND'}),
      );
      final missing = reply(r'$missing', 'one', sender: bob);
      final other = reply(r'$other', 'two', sender: bob);
      final timeline = await chat([missing, other]);
      for (final message in [missing, other]) {
        await shown(
          timeline,
          message['event_id'],
          (m) => m.replyTo!.state == ReferenceState.missing,
        );
      }
    });

    test('tries again when the server is back', () async {
      final old = {...text('long ago', sender: bob), 'room_id': roomId};
      var isBack = false;
      answer('/event/', (_) => isBack ? (200, old) : (502, 'down'));
      final answering = reply(old['event_id'], 'yes', sender: bob);
      final timeline = await chat([answering]);
      await until(
        Stream<void>.periodic(const Duration(milliseconds: 20)),
        () => null,
        (_) => server.calls.any((c) => c.path.contains('/event/')),
      );
      isBack = true;
      server.pushRoom(timeline: [text('news', sender: bob)]);
      await shown(
        timeline,
        answering['event_id'],
        (m) => m.replyTo!.state == ReferenceState.found,
      );
    });

    test('to a message that waits goes to the right one', () async {
      final timeline = await chat([text('first', sender: bob)]);
      server.goOffline();
      await timeline.send('question');
      final question = await timeline.message('question', Delivery.sending);
      await timeline.send('more', target: SendTarget(replyTo: question.id));
      await timeline.react(question.id, '👍');
      final again = await restart();
      expect(
        (await again.message('more', Delivery.sending)).replyTo!.state,
        ReferenceState.found,
      );
      server.isOnline = true;
      final sentOne = await again.message('question', Delivery.sent);
      final more = await again.message('more', Delivery.sent);
      expect(sentOne.id, isNot(question.id));
      expect(sentOne.key, question.key);
      expect(more.replyTo!.id, sentOne.id);
      await until(
        Stream<void>.periodic(const Duration(milliseconds: 20)),
        () => null,
        (_) => sent('/send/m.reaction').isNotEmpty,
      );
      expect(
        (sent('/send/m.reaction').single.body['m.relates_to']!
            as Map)['event_id'],
        sentOne.id,
      );
      expect(
        ((sent()
                    .firstWhere((c) => c.body['body'] == 'more')
                    .body['m.relates_to']!
                as Map)['m.in_reply_to']
            as Map)['event_id'],
        sentOne.id,
      );
    });

    test('goes on alone when the message was never sent', () async {
      final timeline = await chat([text('first', sender: bob)]);
      server.goOffline();
      await timeline.send('question');
      final question = await timeline.message('question', Delivery.sending);
      await timeline.send('more', target: SendTarget(replyTo: question.id));
      await timeline.cancel(question.id);
      server.isOnline = true;
      final more = await timeline.message('more', Delivery.sent);
      expect(sent().single.body, {
        'msgtype': 'm.text',
        'body': 'more',
        'm.mentions': <String, Object?>{},
      });
      expect(more.replyTo?.state, isNot(ReferenceState.found));
    });

    test('cannot be given to a deleted or unknown message', () async {
      final first = text('first', sender: bob);
      final id = first['event_id']! as String;
      final timeline = await chat([first, redaction(id, sender: bob)]);
      await expectLater(
        timeline.send('x', target: SendTarget(replyTo: id)),
        failsWith(AccountFailure.refused),
      );
      await expectLater(
        timeline.send('x', target: const SendTarget(replyTo: r'$unknown')),
        failsWith(AccountFailure.refused),
      );
      expect(sent(), isEmpty);
    });

    test('is shown without the quote of older apps', () async {
      final first = text('first', sender: bob);
      final quoted = reply(
        first['event_id'],
        '> <$bob> first\n> second line\n\nmy answer',
        sender: bob,
      );
      final noAnswer = text('> <$bob> is quoted\n\nhere', sender: bob);
      final timeline = await chat([first, quoted, noAnswer]);
      expect(textOf(find(timeline.state, quoted['event_id'])), 'my answer');
      expect(
        textOf(find(timeline.state, noAnswer['event_id'])),
        startsWith('> <'),
      );
    });
  });

  group('an edit', () {
    test('shows at once and keeps the history', () async {
      final own = text('fisrt');
      final id = own['event_id']! as String;
      final timeline = await chat([own]);
      final release = Completer<void>();
      answer('/send/', (call) async {
        await release.future;
        return (200, {'event_id': '\$${call.path.split('/').last}'});
      });
      await timeline.edit(id, 'first');
      var message = await shown(timeline, id, (m) => m.edit != null);
      expect(textOf(message), 'first');
      expect(message.pending.single.kind, ChangeKind.edit);
      expect(message.pending.single.delivery, Delivery.sending);
      release.complete();
      message = await shown(timeline, id, (m) => m.pending.isEmpty);
      expect(textOf(message), 'first');
      expect(timeline.state.messages, hasLength(1));
      expect(
        timeline
            .versionsOf(id)
            .map((v) => (v.content as TextContent).text)
            .toList(),
        ['fisrt', 'first'],
      );
      expect(sent().single.body, {
        'msgtype': 'm.text',
        'body': '* first',
        'm.mentions': <String, Object?>{},
        'm.new_content': {'msgtype': 'm.text', 'body': 'first'},
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': id},
      });
      // The chat list as well, and without the mark for older apps.
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (c) => c.single.lastMessage?.content == const TextContent('first'),
      );
    });

    test('that is refused shows the old text and keeps the new', () async {
      final own = text('old');
      final id = own['event_id']! as String;
      var timeline = await chat([own]);
      refuse('/send/');
      await timeline.edit(id, 'new');
      bool hasFailed(Message m) =>
          m.pending.any((p) => p.delivery == Delivery.failed);
      var message = await shown(timeline, id, hasFailed);
      expect(textOf(message), 'old');
      expect(message.pending.single.text, 'new');

      timeline = await restart();
      message = await shown(timeline, id, hasFailed);
      server.overrides.clear();
      await timeline.retry(message.pending.single.id);
      message = await shown(
        timeline,
        id,
        (m) => m.pending.isEmpty && m.edit != null,
      );
      expect(textOf(message), 'new');

      refuse('/send/');
      await timeline.edit(id, 'newer');
      message = await shown(timeline, id, hasFailed);
      await timeline.cancel(message.pending.single.id);
      message = await shown(timeline, id, (m) => m.pending.isEmpty);
      expect(textOf(message), 'new');
    });

    test('replaces an earlier one that waits', () async {
      final own = text('one');
      final id = own['event_id']! as String;
      final timeline = await chat([own]);
      server.goOffline();
      await timeline.edit(id, 'two');
      await timeline.edit(id, 'three');
      final message = await shown(
        timeline,
        id,
        (m) => m.content == const TextContent('three'),
      );
      expect(message.pending, hasLength(1));
    });

    test('of a refused message sends it with the new text', () async {
      final timeline = await chat([text('first', sender: bob)]);
      refuse('/send/');
      await timeline.send('wrong');
      final failed = await timeline.message('wrong', Delivery.failed);
      server.overrides.clear();
      await timeline.edit(failed.id, 'right');
      final message = await timeline.message('right', Delivery.sent);
      expect(message.edit, isNull);
      expect(sent().last.body, {
        'msgtype': 'm.text',
        'body': 'right',
        'm.mentions': <String, Object?>{},
      });
    });

    test('is only for own messages that can be changed', () async {
      final other = text('from Bob', sender: bob);
      final own = event('m.room.message', {
        'msgtype': 'm.location',
        'body': 'x',
      });
      final timeline = await chat([other, own]);
      for (final message in [other, own]) {
        await expectLater(
          timeline.edit(message['event_id']! as String, 'x'),
          failsWith(AccountFailure.refused),
        );
      }
      expect(sent(), isEmpty);
    });
  });

  group('deleting', () {
    test('removes the earlier versions first, with the reason', () async {
      final own = text('secret');
      final id = own['event_id']! as String;
      final change = edit(id, 'less secret');
      final foreign = edit(id, 'forged', sender: bob);
      answer(
        '/relations/',
        (call) => call.url.queryParameters.containsKey('from')
            ? (
                200,
                {
                  'chunk': [
                    {...edit(id, 'x'), 'event_id': r'$page2'},
                    foreign,
                  ],
                },
              )
            : (
                200,
                {
                  'chunk': [change],
                  'next_batch': 'more',
                },
              ),
      );
      final timeline = await chat([own, change]);
      await timeline.delete(id, reason: 'typo');
      final message = await shown(
        timeline,
        id,
        (m) => m.content is RedactedContent && m.pending.isEmpty,
      );
      expect(
        message.content,
        const RedactedContent(byId: userId, byName: 'Alice', reason: 'typo'),
      );
      expect(message.edit, isNull);
      expect(timeline.versionsOf(id), isEmpty);
      final calls = sent('/redact/').toList();
      expect(calls.map((c) => Uri.decodeComponent(c.path.split('/')[4])), [
        change['event_id'],
        r'$page2',
        id,
      ]);
      expect(calls.map((c) => c.body['reason']), [null, null, 'typo']);
      expect(await _stored(storage, account!), isNot(contains('secret')));
      account = null;
    });

    test('leaves one message behind, however often it was edited', () async {
      final first = text('one', sender: bob);
      final id = first['event_id'];
      final second = edit(id, 'two', sender: bob);
      var timeline = await chat([
        first,
        second,
        text('later', sender: bob),
        redaction(second['event_id'], sender: bob),
      ]);
      expect(timeline.state.messages, hasLength(2));
      expect(find(timeline.state, id).content, const TextContent('one'));
      final third = edit(id, 'three', sender: bob);
      server.pushRoom(timeline: [third]);
      await shown(timeline, id, (m) => m.edit != null);
      server.pushRoom(
        timeline: [
          redaction(third['event_id'], sender: bob),
          redaction(id, sender: bob),
        ],
      );
      await shown(timeline, id, (m) => m.content is RedactedContent);
      expect(timeline.state.messages, hasLength(2));
      timeline = await restart();
      expect(timeline.state.messages, hasLength(2));
      expect(
        account!.chats.single.lastMessage?.content,
        const TextContent('later'),
      );
    });

    test('leaves what the server only calls an edit', () async {
      final own = text('delete me');
      final id = own['event_id']! as String;
      final other = text('keep me');
      final timeline = await chat([other, own]);
      answer(
        '/relations/',
        (_) => (
          200,
          {
            'chunk': [
              other,
              edit(other['event_id'], 'of another'),
              reaction(id, '👍'),
              {...edit(id, 'x'), 'event_id': 'no event'},
            ],
          },
        ),
      );
      await timeline.delete(id);
      await shown(
        timeline,
        id,
        (m) => m.content is RedactedContent && m.pending.isEmpty,
      );
      expect(redactions(), hasLength(1));
      await timeline.message('keep me', Delivery.sent);
    });

    test('waits for the server, also after a restart', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      var timeline = await chat([own]);
      server.goOffline();
      await timeline.delete(id);
      bool isDeleted(Message m) => m.content is RedactedContent;
      var message = await shown(timeline, id, isDeleted);
      expect(message.pending.single.kind, ChangeKind.delete);
      timeline = await restart();
      message = await shown(timeline, id, isDeleted);
      expect(message.pending.single.delivery, Delivery.sending);
      server.isOnline = true;
      message = await shown(timeline, id, (m) => m.pending.isEmpty);
      expect(message.content, isA<RedactedContent>());
      expect(sent('/redact/'), hasLength(1));
    });

    test('that is refused shows the message again', () async {
      final other = text('from Bob', sender: bob);
      final id = other['event_id']! as String;
      final timeline = await chat([other]);
      refuse('/redact/');
      await timeline.delete(id, reason: 'spam');
      var message = await shown(
        timeline,
        id,
        (m) => m.pending.any((p) => p.delivery == Delivery.failed),
      );
      expect(textOf(message), 'from Bob');
      expect(message.pending.single.text, 'spam');
      await timeline.cancel(message.pending.single.id);
      message = await shown(timeline, id, (m) => m.pending.isEmpty);
      expect(textOf(message), 'from Bob');

      await timeline.delete(id);
      message = await shown(
        timeline,
        id,
        (m) => m.pending.any((p) => p.delivery == Delivery.failed),
      );
      server.overrides.clear();
      await timeline.retry(message.pending.single.id);
      await shown(
        timeline,
        id,
        (m) => m.content is RedactedContent && m.pending.isEmpty,
      );
    });

    test('needs the right for messages of others', () async {
      final own = text('mine');
      final other = text('from Bob', sender: bob);
      final timeline = await chat([own, other], ownPower: 0);
      expect(timeline.state.rights.canDeleteOwn, isTrue);
      expect(timeline.state.rights.canDeleteOthers, isFalse);
      expect(timeline.state.rights.canPin, isFalse);
      final id = other['event_id']! as String;
      await expectLater(timeline.delete(id), failsWith(AccountFailure.refused));
      await expectLater(timeline.pin(id), failsWith(AccountFailure.refused));
      await expectLater(timeline.unpin(id), failsWith(AccountFailure.refused));
      expect(sent('/redact/'), isEmpty);
    });

    test('reaches a message that is not loaded', () async {
      final own = text('far up');
      final other = text('from Bob', sender: bob);
      await chat([
        own,
        other,
        for (var i = 0; i < 60; i++) text('later $i', sender: bob),
      ], ownPower: 0);
      final timeline = await restart();
      final id = own['event_id']! as String;
      expect(timeline.state.messages.any((m) => m.id == id), isFalse);
      await timeline.delete(id);
      for (var i = 0; i < 200 && redactions().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(redactions().single.path, contains(Uri.encodeComponent(id)));
      // What the user may not, or what is nowhere, stays refused.
      for (final wrong in [other['event_id']! as String, r'$nowhere', 'x']) {
        await expectLater(
          timeline.delete(wrong),
          failsWith(AccountFailure.refused),
        );
      }
    });

    test('takes back what was not sent', () async {
      final timeline = await chat([text('first', sender: bob)]);
      server.goOffline();
      await timeline.send('never mind');
      final message = await timeline.message('never mind', Delivery.sending);
      await timeline.react(message.id, '👍');
      await timeline.delete(message.id);
      await timeline.shows((s) => s.messages.length == 1);
      server.isOnline = true;
      server.pushRoom(timeline: [text('later', sender: bob)]);
      await timeline.message('later');
      expect(sent(), isEmpty);
    });
  });

  group('reactions', () {
    test('are grouped and keep their order', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final thumb = reaction(id, '👍', sender: bob);
      final heart = reaction(id, '❤️', sender: carol);
      final timeline = await chat([
        own,
        thumb,
        heart,
        // The same without the mark for a colourful symbol, and twice.
        reaction(id, '❤', sender: bob),
        reaction(id, '❤️', sender: bob),
      ]);
      var message = find(timeline.state, id);
      expect(message.reactions.map((r) => (r.symbol, r.count, r.isMine)), [
        ('👍', 1, false),
        ('❤️', 2, false),
      ]);
      expect(message.reactions.last.people.map((p) => p.name), [
        'Carol',
        'Bob',
      ]);

      await timeline.react(id, '👍');
      message = await shown(
        timeline,
        id,
        (m) => m.reactions.first.isMine && m.pending.isEmpty,
      );
      expect(message.reactions.first.count, 2);
      await timeline.react(id, '👍');
      expect(sent('/send/m.reaction'), hasLength(1));

      // The first one leaves; the symbol does not jump to the end.
      server.pushRoom(timeline: [redaction(thumb['event_id'], sender: bob)]);
      message = await shown(timeline, id, (m) => m.reactions.first.count == 1);
      expect(message.reactions.map((r) => r.symbol), ['👍', '❤️']);
      expect(timeline.state.messages, hasLength(1));

      await timeline.takeBackReaction(id, '👍');
      message = await shown(
        timeline,
        id,
        (m) => m.reactions.length == 1 && m.pending.isEmpty,
      );
      expect(sent('/redact/'), hasLength(1));
    });

    test('that are refused can be repeated or taken back', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final timeline = await chat([own]);
      refuse('/send/');
      await timeline.react(id, '👍');
      bool hasFailed(Message m) =>
          m.pending.any((p) => p.delivery == Delivery.failed);
      var message = await shown(timeline, id, hasFailed);
      expect(message.reactions, isEmpty);
      expect(message.pending.single.text, '👍');
      await timeline.takeBackReaction(id, '👍');
      await shown(timeline, id, (m) => m.pending.isEmpty);

      await timeline.react(id, '👍');
      message = await shown(timeline, id, hasFailed);
      server.overrides.clear();
      await timeline.retry(message.pending.single.id);
      message = await shown(
        timeline,
        id,
        (m) => m.reactions.isNotEmpty && m.pending.isEmpty,
      );

      refuse('/redact/');
      await timeline.takeBackReaction(id, '👍');
      message = await shown(timeline, id, hasFailed);
      expect(message.reactions.single.isMine, isTrue);
      expect(message.pending.single.kind, ChangeKind.takeBackReaction);
      expect(message.pending.single.text, '👍');
    });

    test('that the server has already are not sent again', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final timeline = await chat([own]);
      answer('/send/', (_) => (400, {'errcode': 'M_DUPLICATE_ANNOTATION'}));
      await timeline.react(id, '👍');
      await until(
        Stream<void>.periodic(const Duration(milliseconds: 20)),
        () => null,
        (_) => sent().isNotEmpty,
      );
      final message = await shown(
        timeline,
        id,
        (m) => m.pending.isEmpty && m.reactions.isEmpty,
      );
      expect(message.reactions, isEmpty);
    });

    test('are one symbol and never a text', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final timeline = await chat([own]);
      for (final symbol in ['', 'secret', 'a', '1', '👍👍', '👍 x', '\u202E']) {
        await expectLater(
          timeline.react(id, symbol),
          failsWith(AccountFailure.refused),
          reason: symbol,
        );
      }
      for (final symbol in ['👨‍👩‍👧', '🇩🇪', '1️⃣', '👍🏽', '❤️']) {
        await timeline.react(id, symbol);
        await shown(
          timeline,
          id,
          (m) => m.reactions.any((r) => r.symbol == symbol),
        );
      }
    });

    test('taken back and given again stay', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final old = reaction(id, '👍');
      final timeline = await chat([own, old]);
      // Like a real server: one of each symbol, until it is deleted.
      final alive = {old['event_id']! as String};
      answer('/send/m.reaction', (call) {
        if (alive.isNotEmpty) {
          return (400, {'errcode': 'M_DUPLICATE_ANNOTATION'});
        }
        alive.add('\$${call.path.split('/').last}');
        return (200, {'event_id': alive.single});
      });
      final slow = Completer<void>();
      final before = server.overrides['/rooms/']!;
      server.overrides['/rooms/'] = (call) async {
        if (!call.path.contains('/redact/')) return before(call);
        await slow.future;
        alive.remove(Uri.decodeComponent(call.path.split('/')[4]));
        return (200, {'event_id': r'$redaction'});
      };
      await timeline.takeBackReaction(id, '👍');
      await until(ticks(), () => null, (_) => redactions().isNotEmpty);
      await timeline.react(id, '👍');
      await shown(timeline, id, (m) => m.reactions.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      slow.complete();
      final message = await shown(
        timeline,
        id,
        (m) => m.pending.isEmpty && m.reactions.isNotEmpty,
      );
      expect(message.reactions.single.isMine, isTrue);
      expect(alive, hasLength(1));
      expect(alive, isNot(contains(old['event_id'])));
    });

    test('taken back and given again before anything was sent', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final timeline = await chat([own, reaction(id, '👍')]);
      final slow = Completer<void>();
      // The queue is busy with something else.
      answer('/state/', (call) async {
        await slow.future;
        return (404, {'errcode': 'M_NOT_FOUND'});
      });
      await timeline.pin(id);
      await until(
        ticks(),
        () => null,
        (_) => server.calls.any((c) => c.path.contains('/state/')),
      );
      await timeline.takeBackReaction(id, '👍');
      await shown(timeline, id, (m) => m.reactions.isEmpty);
      await timeline.react(id, '👍');
      slow.complete();
      final message = await shown(
        timeline,
        id,
        (m) =>
            m.reactions.isNotEmpty &&
            m.pending.every((p) => p.delivery == Delivery.failed),
      );
      expect(message.reactions.single.isMine, isTrue);
      expect(redactions(), isEmpty);
      expect(sent('/send/'), isEmpty);
    });

    test('that arrive although they were taken back are removed', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final timeline = await chat([own]);
      final release = Completer<void>();
      answer('/send/', (call) async {
        await release.future;
        return (200, {'event_id': r'$late'});
      });
      await timeline.react(id, '👍');
      await until(
        Stream<void>.periodic(const Duration(milliseconds: 20)),
        () => null,
        (_) => sent().isNotEmpty,
      );
      await timeline.takeBackReaction(id, '👍');
      release.complete();
      await until(
        Stream<void>.periodic(const Duration(milliseconds: 20)),
        () => null,
        (_) => sent('/redact/').isNotEmpty,
      );
      expect(
        Uri.decodeComponent(sent('/redact/').single.path),
        contains(r'$late'),
      );
    });
  });

  group('pinned messages', () {
    test('keep what others have pinned meanwhile', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      final timeline = await chat([own]);
      answer(
        '/state/',
        (call) => call.method == 'GET'
            ? (
                200,
                {
                  'pinned': [r'$other'],
                },
              )
            : (200, {'event_id': r'$pinning'}),
      );
      await timeline.pin(id);
      final state = await timeline.shows(
        (s) => s.pins.length == 2 && s.pins.every((p) => p.pending == null),
      );
      expect(state.pins.map((p) => p.message.id), [r'$other', id]);
      expect(sent('/state/').single.body, {
        'pinned': [r'$other', id],
      });
      expect(state.pins.last.message.message!.content, own.text);
      // Only the last one is fetched before somebody asks.
      expect(state.pins.first.message.state, ReferenceState.notLoaded);
      await timeline.loadPins();
      await timeline.shows(
        (s) => s.pins.first.message.state == ReferenceState.missing,
      );
    });

    test('can be refused, repeated and taken off while offline', () async {
      final own = text('first');
      final id = own['event_id']! as String;
      var timeline = await chat([own]);
      refuse('/state/');
      await timeline.pin(id);
      final failed = await timeline.shows(
        (s) => s.pins.any((p) => p.pending?.delivery == Delivery.failed),
      );
      server.overrides.clear();
      await timeline.retry(failed.pins.single.pending!.id);
      await timeline.shows(
        (s) => s.pins.length == 1 && s.pins.single.pending == null,
      );
      server.goOffline();
      await timeline.unpin(id);
      await timeline.shows((s) => s.pins.isEmpty);
      timeline = await restart();
      expect(timeline.state.pins, isEmpty);
      answer(
        '/state/',
        (call) => call.method == 'GET'
            ? (
                200,
                {
                  'pinned': [id],
                },
              )
            : (200, {'event_id': r'$pinning'}),
      );
      server.isOnline = true;
      await shown(timeline, id, (m) => m.pending.isEmpty);
      expect(timeline.state.pins, isEmpty);
      expect(sent('/state/').last.body, {'pinned': <String>[]});
    });
  });

  test('only the last of opposite wishes is done', () async {
    final own = text('first');
    final id = own['event_id']! as String;
    final timeline = await chat([own, text('second', sender: bob)]);
    server.goOffline();
    await timeline.delete(timeline.state.messages.first.id); // is in progress
    await timeline.pin(id);
    await timeline.unpin(id);
    await timeline.pin(id);
    await account!.markRead(roomId, tellOthers: true);
    // It has been tried by then and waits.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await account!.markUnread(roomId);
    server.isOnline = true;
    await until(
      Stream<void>.periodic(const Duration(milliseconds: 20)),
      () => null,
      (_) => sent('/m.marked_unread').isNotEmpty,
    );
    expect(sent('/state/').single.body, {
      'pinned': [id],
    });
    // Reading and marking are no opposites: how far was read is true.
    expect(
      server.calls
          .where((c) => c.path.contains('read_markers'))
          .single
          .body['m.read'],
      isNotNull,
    );
  });

  test('what the server fails to do holds up nothing else', () async {
    final own = text('first');
    final id = own['event_id']! as String;
    final timeline = await chat([own, text('second', sender: bob)]);
    answer('/redact/', (_) => (500, 'broken'));
    await timeline.delete(id);
    await until(ticks(), () => null, (_) => redactions().isNotEmpty);
    await timeline.pin(timeline.state.messages.first.id);
    await account!.markRead(roomId, tellOthers: true);
    await until(
      ticks(),
      () => null,
      (_) =>
          sent('/state/').isNotEmpty &&
          server.calls.any((c) => c.path.contains('read_markers')),
    );
    // Not with every news either.
    for (var i = 0; i < 8; i++) {
      server.pushRoom(timeline: [text('news $i', sender: bob)]);
      await timeline.message('news $i');
    }
    expect(redactions().length, lessThan(4));
    expect(find(timeline.state, id).pending.single.delivery, Delivery.sending);
    server.overrides.clear();
    server.pushRoom(timeline: [text('back', sender: bob)]);
    await shown(timeline, id, (m) => m.pending.isEmpty);
  });

  test('what the server never does fails in the end', () async {
    final own = text('first');
    final id = own['event_id']! as String;
    final timeline = await chat([own]);
    final client = account!.sdkClient! as MatrixClient;
    final queue = ActionQueue(
      await WorkStore.open(await storage.open('other_work')),
      client,
      pause: (_) => Duration.zero,
    )..start();
    answer('/redact/', (_) => (500, 'broken'));
    await queue.add(roomId, ActionKind.delete, target: id);
    server.overrides['/user/'] = (_) => (500, 'broken');
    await queue.add(roomId, ActionKind.markUnread);
    for (var i = 0; queue.of(roomId).every((a) => !a.hasFailed); i++) {
      expect(i, lessThan(50));
      server.pushRoom(timeline: [text('news $i', sender: bob)]);
      await timeline.message('news $i');
    }
    expect(redactions(), hasLength(8));
    // A mark goes on: nobody could try it again.
    expect(queue.of(roomId).map((a) => (a.kind, a.hasFailed)), [
      (ActionKind.delete, true),
      (ActionKind.markUnread, false),
    ]);
    await queue.stop();
  });

  test('a limit of the server is waited for', () async {
    final own = text('first');
    final id = own['event_id']! as String;
    final timeline = await chat([own]);
    var calls = 0;
    answer(
      '/redact/',
      (_) => calls++ == 0
          ? (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 100})
          : (200, {'event_id': r'$done'}),
    );
    await timeline.delete(id);
    await shown(
      timeline,
      id,
      (m) => m.content is RedactedContent && m.pending.isEmpty,
    );
    expect(calls, 2);
  });
}

extension on Map<String, Object?> {
  TextContent get text =>
      TextContent((this['content']! as Map)['body']! as String);
}

Future<String> _stored(Storage storage, MatrixAccount account) async {
  await storage.isIndexed(account);
  await account.close();
  return storage.dump();
}
