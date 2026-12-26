// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

Message message(
  String id, {
  String text = 'text',
  Delivery? delivery,
  MessageContent? content,
  List<Reaction> reactions = const [],
}) => Message(
  id: id,
  senderId: '@a:example.test',
  senderName: 'A',
  time: DateTime.utc(2026),
  content: content ?? TextContent(text),
  protection: Protection.confirmed,
  delivery: delivery,
  reactions: reactions,
);

/// Does with a list what [changes] say, as a list on the screen would.
List<Message> apply(
  List<Message> before,
  List<Message> after,
  List<MessageChange> changes,
) {
  final list = [...before];
  for (final change in changes) {
    switch (change) {
      case MessagesInserted(:final index, :final count):
        list.insertAll(index, after.sublist(index, index + count));
      case MessagesRemoved(:final index, :final count):
        list.removeRange(index, index + count);
      case MessageUpdated(:final index):
        list[index] = after[index];
    }
  }
  return list;
}

TimelineState next(TimelineState state, List<Message>? messages) => state.next(
  messages: messages,
  hasOlder: false,
  issues: const [],
  typing: const [],
  pins: const [],
  rights: const ChatRights(),
  readUpTo: null,
);

void main() {
  group('changes between two lists', () {
    test('name only what is different', () {
      final list = [for (var i = 0; i < 5; i++) message('$i')];
      expect(changesBetween(list, [...list]), isEmpty);
      expect(changesBetween(list, [message('new'), ...list]), const [
        MessagesInserted(0, 1),
      ]);
      expect(
        changesBetween(list, [...list, message('5'), message('6')]),
        const [MessagesInserted(5, 2)],
      );
      expect(changesBetween(list, [list[0], ...list.skip(3)]), const [
        MessagesRemoved(1, 2),
      ]);
      expect(
        changesBetween(list, [
          ...list.take(3),
          message('3', text: 'edited'),
          list[4],
        ]),
        const [MessageUpdated(3)],
      );
    });

    test('keep the row when the server names an own message', () {
      final sending = message('local', delivery: Delivery.sending);
      final sent = Message(
        id: r'$id',
        key: 'local',
        senderId: sending.senderId,
        senderName: sending.senderName,
        time: sending.time,
        content: sending.content,
        protection: sending.protection,
        delivery: Delivery.sent,
      );
      expect(changesBetween([sending], [sent]), const [MessageUpdated(0)]);
    });

    test('lead from any list to any other', () {
      final random = Random(7);
      // Few different ones, so that they move and even repeat.
      List<Message> any() => [
        for (var i = random.nextInt(8); i > 0; i--)
          message('${random.nextInt(9)}', text: '${random.nextInt(2)}'),
      ];
      for (var i = 0; i < 20000; i++) {
        final before = any();
        final after = any();
        final changes = changesBetween(before, after);
        expect(apply(before, after, changes), after, reason: '$changes');
      }
    });
  });

  test('a state without new messages keeps the list', () {
    final first = next(
      TimelineState(messages: const [], hasOlder: true, issues: const []),
      [message('a')],
    );
    expect(first.changes, const [MessagesInserted(0, 1)]);
    final second = next(first, null);
    expect(second.messages, same(first.messages));
    expect(second.changes, isEmpty);
    expect(second.messages.clear, throwsUnsupportedError);
  });

  test('messages are equal when they look the same', () {
    Reaction by(String name) =>
        Reaction('👍', [Person('@b:example.test', name)], isMine: false);
    expect(
      message('a', reactions: [by('B')]),
      message('a', reactions: [by('B')]),
    );
    expect(
      message('a', reactions: [by('B')]),
      isNot(message('a', reactions: [by('C')])),
    );
    expect(message('a').hashCode, message('a').hashCode);
    expect(
      const RedactedContent(reason: 'x'),
      isNot(const RedactedContent(reason: 'y')),
    );
  });

  test('what can be done depends on the rights and the message', () {
    TimelineState having(ChatRights rights) => TimelineState(
      messages: const [],
      hasOlder: false,
      issues: const [],
      rights: rights,
    );
    final all = having(
      const ChatRights(
        canSend: true,
        canReact: true,
        canDeleteOwn: true,
        canDeleteOthers: true,
        canPin: true,
      ),
    );
    final own = message('own', delivery: Delivery.sent);
    final waiting = message('waiting', delivery: Delivery.sending);
    final other = message('other');
    final deleted = message('gone', content: const RedactedContent());
    final unreadable = message('?', content: const UndecryptableContent());

    expect([own, other, deleted, unreadable].map(all.canReply), [
      true,
      true,
      false,
      true,
    ]);
    expect([own, waiting, other, deleted].map(all.canEdit), [
      true,
      true,
      false,
      false,
    ]);
    expect([own, waiting, other, deleted].map(all.canPin), [
      true,
      false,
      true,
      false,
    ]);
    expect([own, other, deleted].map(all.canReact), [true, true, false]);
    expect([own, other, deleted].map(all.canDelete), [true, true, false]);

    final guest = having(const ChatRights(canDeleteOwn: true));
    expect([own, other].map(guest.canDelete), [true, false]);
    expect(guest.canReply(other), isFalse);
    expect(guest.canEdit(own), isFalse);
    expect(guest.canReact(other), isFalse);
    expect(guest.canPin(other), isFalse);
  });

  test('what can be done with a poll', () {
    const every = ChatRights(
      canDeleteOthers: true,
      canStartPoll: true,
      canVote: true,
      canEndPoll: true,
    );
    const member = ChatRights(
      canStartPoll: true,
      canVote: true,
      canEndPoll: true,
    );
    Message poll({
      Delivery? delivery,
      PollTally? tally,
      PendingChange? change,
    }) => Message(
      id: 'p',
      senderId: '@ada:example.test',
      senderName: 'Ada',
      time: DateTime(2026),
      content: PollContent(
        question: 'q',
        options: const [PollOption('a', 'A')],
        tally: tally ?? PollTally(),
      ),
      protection: Protection.confirmed,
      delivery: delivery,
      pending: [?change],
    );
    (bool, bool, bool) ways(ChatRights rights, Message message) {
      final state = TimelineState(
        messages: const [],
        hasOlder: false,
        issues: const [],
        rights: rights,
      );
      return (
        state.canVote(message),
        state.canEndPoll(message),
        state.canChangePoll(message),
      );
    }

    const none = (false, false, false);
    final own = poll(delivery: Delivery.sent);
    expect(ways(every, poll()), (true, true, false));
    expect(ways(member, poll()), (true, false, false));
    expect(ways(member, own), (true, true, true));
    expect(ways(const ChatRights(canSend: true), own), none);
    expect(ways(member, poll(delivery: Delivery.sending)), (true, true, true));
    // Nobody has it, so only its words can change.
    expect(ways(member, poll(delivery: Delivery.failed)), (false, false, true));
    for (final over in [
      PollTally(endedAt: DateTime(2026)),
      PollTally(isEnding: true),
    ]) {
      expect(ways(every, poll(delivery: Delivery.sent, tally: over)), none);
    }
    PendingChange delete(Delivery delivery) =>
        PendingChange(id: 'd', kind: ChangeKind.delete, delivery: delivery);
    expect(ways(every, poll(change: delete(Delivery.sending))), none);
    expect(ways(every, poll(change: delete(Delivery.failed))).$1, isTrue);
    expect(ways(every, message('no poll')), none);
    expect(every, isNot(member));
  });

  test('a draft is the same after it was written and read', () {
    Draft again(Draft draft) => Draft.fromJson(
      jsonDecode(jsonEncode(draft.toJson())) as Map<String, Object?>,
    );
    for (final draft in const [
      Draft('Grüße 🦔', replyTo: 'a', threadId: 'root'),
      Draft(
        'new words',
        editOf: 'b',
        behind: Draft('half', replyTo: 'a', threadId: 'root'),
      ),
    ]) {
      expect(again(draft), draft);
    }
    // Every field is named, or an old value would stay in a shared record.
    expect(const Draft('').toJson().keys, [
      'text',
      'replyTo',
      'editOf',
      'threadId',
      'behind',
    ]);
  });

  test('a damaged draft gives what can be read of it', () {
    expect(Draft.fromJson(const {}), const Draft(''));
    expect(
      Draft.fromJson(const {
        'text': 7,
        'replyTo': ['a'],
        'threadId': '',
        'behind': 'x',
      }),
      const Draft(''),
    );
    expect(
      Draft.fromJson(const {
        'text': 'x',
        'replyTo': 'a',
        'editOf': 'b',
        'behind': {
          'text': 'y',
          'editOf': 'c',
          'behind': {'text': 'z'},
        },
      }),
      const Draft('x', editOf: 'b', behind: Draft('y')),
    );
    expect(
      Draft.fromJson(const {
        'text': 'x',
        'behind': {'text': 'y'},
      }),
      const Draft('x'),
    );
  });

  test('a draft is empty without words, unless it answers a message', () {
    expect(const Draft('').isEmpty, isTrue);
    expect(const Draft('x').isEmpty, isFalse);
    expect(const Draft('', replyTo: 'x').isEmpty, isFalse);
    expect(const Draft('', editOf: 'x').isEmpty, isFalse);
    expect(const Draft('', threadId: 'x').isEmpty, isTrue);
  });
}
