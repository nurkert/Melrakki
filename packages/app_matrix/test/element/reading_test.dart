// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import '../support/element.dart';
import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Whether our client and Element Web agree on what the same person has read.
void main() {
  if (!isElementThere) {
    test('Element', () {}, skip: 'ELEMENT is not set');
    return;
  }

  setUpAll(loadLibrary);

  /// Waits until Element shows [count] unread messages in the main lane of the
  /// chat [name], and whether it has an [unread thread].
  Future<void> elementShows(
    ElementWeb element,
    String name,
    int count, {
    required bool thread,
  }) async {
    Future<(int?, bool)> read() async => (
      (await element.unread())[name],
      (await element.unreadThreads()).any((title) => title.contains(name)),
    );
    try {
      await eventually(
        '$count unread in $name in Element',
        () async => await read() == (count, thread) ? true : null,
      );
    } on StateError {
      await element.look('reading $name $count $thread');
      expect(await read(), (count, thread), reason: name);
    }
  }

  test('what one of both apps reads, the other shows as read', () async {
    final paul = await RawUser.signUp('paul');
    final dan = await register('dan');
    final element = await ElementWeb.start();
    await element.signIn(dan);
    final ours = await signedIn(dan);
    // They lie above the list.
    await element.putAwayHints();

    Future<String> write(String chat, String text, [String? root]) =>
        paul.send(chat, 'm.room.message', {
          'msgtype': 'm.text',
          'body': text,
          if (root != null)
            'm.relates_to': {
              'rel_type': 'm.thread',
              'event_id': root,
              'is_falling_back': true,
              'm.in_reply_to': {'event_id': root},
            },
        });

    /// A chat with a first message that is read, two more in the main lane and
    /// two in the thread.
    Future<
      ({
        ChatTimeline timeline,
        String id,
        String root,
        String main,
        String answer,
      })
    >
    talk(String name) async {
      final id = await paul.createRoom(name: name, invite: ['@$dan:localhost']);
      await enter(ours.sdkClient!, RoomId(id));
      final timeline = await ours.openTimeline(id);
      final root = await write(id, 'root');
      await timeline.message('root');
      await ours.markRead(id, tellOthers: false);
      await elementShows(element, name, 0, thread: false);
      await write(id, 'a', root);
      await write(id, 'b');
      final answer = await write(id, 'c', root);
      final main = await write(id, 'd');
      await timeline.shows(
        (s) => s.unreadOf[null] == 2 && s.unreadOf[root] == 2,
      );
      await elementShows(element, name, 2, thread: true);
      return (
        timeline: timeline,
        id: id,
        root: root,
        main: main,
        answer: answer,
      );
    }

    Future<void> weCount(
      ChatTimeline timeline,
      Map<String?, int> wanted,
    ) async {
      final state = await timeline
          .shows((s) => sameEntries(s.unreadOf, wanted))
          .onError((_, _) => timeline.state);
      expect(state.unreadOf, wanted);
    }

    // Everything is read here.
    final all = await talk('Everything');
    await ours.markRead(all.id, tellOthers: false);
    await elementShows(element, 'Everything', 0, thread: false);

    // Only the main lane, then only the thread.
    final single = await talk('Single lanes');
    await ours.markRead(
      single.id,
      lanes: {null: single.main},
      tellOthers: false,
    );
    await elementShows(element, 'Single lanes', 0, thread: true);
    await weCount(single.timeline, {single.root: 2});
    await ours.markRead(
      single.id,
      lanes: {single.root: single.answer},
      tellOthers: false,
    );
    await elementShows(element, 'Single lanes', 0, thread: false);
    final other = await talk('The thread first');
    await ours.markRead(
      other.id,
      lanes: {other.root: other.answer},
      tellOthers: false,
    );
    await elementShows(element, 'The thread first', 2, thread: false);
    await weCount(other.timeline, {null: 2});

    // Element opens the chat, and later the thread.
    final there = await talk('In Element');
    await element.openChat(there.id);
    await element.message('d');
    await weCount(there.timeline, {there.root: 2});
    await element.openThread(there.root);
    await weCount(there.timeline, {});

    // From the list there, without opening the chat.
    final marked = await talk('Marked');
    await element.markAsRead('Marked');
    await weCount(marked.timeline, {});
    await elementShows(element, 'Marked', 0, thread: false);
  });
}
