// SPDX-License-Identifier: AGPL-3.0-or-later
// Equal ones must not be the same object.
// ignore_for_file: prefer_const_constructors
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// Where something goes, and what a chat says about its threads.
void main() {
  Message message(
    String id, {
    String? threadId,
    MessageContent content = const TextContent('x'),
  }) => Message(
    id: id,
    senderId: '@ben:example.org',
    senderName: 'Ben',
    time: DateTime.utc(2026),
    content: content,
    protection: Protection.confirmed,
    threadId: threadId,
  );
  ThreadHistory history({
    String rootId = 'r',
    Message? root,
    String newest = 'a',
    bool hasOlder = false,
  }) => ThreadHistory(
    rootId: rootId,
    root: root,
    messages: [message(newest, threadId: 'r')],
    hasOlder: hasOlder,
  );

  <String, List<Object> Function()>{
    'SendTarget': () => [
      SendTarget(),
      SendTarget(replyTo: 'a'),
      SendTarget(threadId: 'a'),
      SendTarget(replyTo: 'a', threadId: 'a'),
    ],
    'Message': () => [
      message('a'),
      message('a', threadId: 'r'),
      message('a', threadId: 's'),
    ],
    'ChatRights': () => [
      ChatRights(),
      ChatRights(canStartThread: true),
      ChatRights(sendsThreads: true),
    ],
    'ThreadHistory': () => [
      history(),
      history(rootId: 's'),
      history(root: message('r')),
      history(newest: 'b'),
      history(hasOlder: true),
    ],
  }.forEach((name, values) {
    test('$name is equal only when nothing differs', () {
      final some = values();
      final same = values();
      for (var i = 0; i < some.length; i++) {
        for (var j = 0; j < some.length; j++) {
          expect(some[i] == same[j], i == j, reason: '$i and $j');
        }
        expect(some[i].hashCode, same[i].hashCode);
      }
    });
  });

  test('without a word something goes to the main lane', () {
    expect(SendTarget.main, SendTarget());
    expect(
      SendTarget(replyTo: 'a', threadId: 'r').withoutAnswer,
      SendTarget(threadId: 'r'),
    );
    expect(SendTarget(replyTo: 'a').withoutAnswer, SendTarget.main);
  });

  test('maps are the same in any order, and nothing is not a null', () {
    expect(sameEntries({'a': 1, 'b': 2}, {'b': 2, 'a': 1}), isTrue);
    expect(sameEntries({'a': 1}, {'a': 2}), isFalse);
    expect(sameEntries({'a': 1}, {'a': 1, 'b': 2}), isFalse);
    expect(sameEntries<String?, int?>({'a': null}, {null: null}), isFalse);
    expect(sameEntries<String?, int>({null: 1}, {null: 1}), isTrue);
  });

  test('a state knows of no threads until somebody tells it', () {
    final first = TimelineState(
      messages: [message('a')],
      hasOlder: false,
      issues: const [],
    );
    TimelineState next({
      List<Message>? messages,
      Map<String?, String> readUpToOf = const {},
      Map<String, int> unreadOf = const {},
      Map<String, ThreadHistory> threads = const {},
    }) => first.next(
      messages: messages,
      hasOlder: false,
      issues: const [],
      typing: const [],
      pins: const [],
      rights: const ChatRights(),
      readUpTo: null,
      readUpToOf: readUpToOf,
      unreadOf: unreadOf,
      threads: threads,
    );
    for (final state in [first, next()]) {
      expect(state.readUpToOf, isEmpty);
      expect(state.unreadOf, isEmpty);
      expect(state.threads, isEmpty);
      expect(state.rights.canStartThread, isFalse);
      expect(state.rights.sendsThreads, isFalse);
      expect(state.messages.single.threadId, isNull);
    }
    final told = next(
      messages: [message('a', threadId: 'r')],
      readUpToOf: {null: 'a', 'r': 'b'},
      unreadOf: {'r': 2},
      threads: {'r': history()},
    );
    expect(told.changes, const [MessageUpdated(0)]);
    expect(told.readUpToOf, {null: 'a', 'r': 'b'});
    expect(told.unreadOf, {'r': 2});
    expect(told.threads['r'], history());
    expect(told.readUpToOf.clear, throwsUnsupportedError);
    expect(told.unreadOf.clear, throwsUnsupportedError);
    expect(told.threads.clear, throwsUnsupportedError);
    expect(told.threads['r']!.messages.clear, throwsUnsupportedError);
  });

  test('an album does not split by threads while no lanes are shown', () {
    final picture = AttachmentContent(
      kind: AttachmentKind.picture,
      name: 'a.jpg',
    );
    Message inLane(String? threadId) =>
        message('p', threadId: threadId, content: picture);
    expect(continuesAlbum(inLane('r'), inLane('r')), isTrue);
    expect(continuesAlbum(inLane(null), inLane('r')), isTrue);
    expect(continuesAlbum(inLane('r'), inLane('s')), isTrue);
  });
}
