// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Room, RoomId;

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Reading of single lanes on two devices of one person:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  Future<Map<String?, int>> unreadOf(
    ChatTimeline timeline,
    Map<String?, int> wanted,
  ) async =>
      (await timeline
              .shows(
                (s) =>
                    s.unreadOf.length == wanted.length &&
                    wanted.entries.every((e) => s.unreadOf[e.key] == e.value),
              )
              .onError((_, _) => timeline.state))
          .unreadOf;

  for (final (isEncrypted, isSummedUp) in [
    (true, false),
    (false, false),
    (true, true),
    (false, true),
  ]) {
    final kind = isEncrypted ? 'an encrypted' : 'an open';
    final when = isSummedUp ? ', summed up' : '';
    test('6, 7: lanes read one by one in $kind chat$when', () async {
      /// Every 30 seconds Synapse sums up what it has counted. Then it keeps in
      /// its number what is deleted later, and works out receipts otherwise.
      Future<void> pause() async {
        if (isSummedUp) await Future<void>.delayed(const Duration(seconds: 65));
      }

      final bob = await RawUser.signUp('bob');
      final first = await signedIn(bob.name);
      final second = await signedIn(bob.name);
      final alice = await signedIn(await register('alice'));
      if (isEncrypted) await alice.createIdentity();
      final host = RawUser.of(alice.sdkClient!);
      // Synapse counts an invitation as an unread message until the chat is
      // read for the first time, so that is done at once.
      final chat = await host.createRoom(
        name: 'Reading',
        invite: [bob.id],
        isEncrypted: isEncrypted,
      );
      await enter(first.sdkClient!, RoomId(chat));
      for (final account in [second, alice]) {
        await inside(account.sdkClient!, RoomId(chat));
      }
      final Room there = alice.sdkClient!.getRoomById(RoomId(chat))!;
      await there.requestParticipants();
      final writer = await alice.openTimeline(chat);
      Future<String> write(String text, [String? root]) async {
        await writer.send(text, target: SendTarget(threadId: root));
        return (await writer.message(text, Delivery.sent)).id;
      }

      final (atFirst, atSecond) = (
        await first.openTimeline(chat),
        await second.openTimeline(chat),
      );
      Future<void> arrives(String id) async {
        for (final timeline in [atFirst, atSecond]) {
          await timeline.shows((s) => s.messages.any((m) => m.id == id));
        }
      }

      final root = await write('root');
      await arrives(root);
      await first.markRead(chat, tellOthers: false);
      await atSecond.shows((s) => s.readUpTo == root);

      var woken = 0;

      /// What the server counts. In a lane that was never read before it can
      /// notice a receipt late, and says so only after another message; see
      /// thread_receipts_test.dart.
      Future<(int, int)> onServer((int, int) wanted) async {
        Future<(int, int)> ask() async {
          final (:main, :threads) = await bob.unreadIn(chat);
          return (main - woken, threads[root] ?? 0);
        }

        final end = DateTime.now().add(const Duration(seconds: 5));
        while (DateTime.now().isBefore(end)) {
          if (await ask() == wanted) return wanted;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        await Future<void>.delayed(const Duration(seconds: 35));
        woken++;
        await arrives(await write('wake $woken'));
        return ask();
      }

      Future<void> expectUnread(int main, int thread) async {
        expect(await onServer((main, thread)), (main, thread));
        final wanted = {
          if (main + woken > 0) null: main + woken,
          if (thread > 0) root: thread,
        };
        for (final (account, timeline) in [
          (first, atFirst),
          (second, atSecond),
        ]) {
          expect(await unreadOf(timeline, wanted), wanted);
          final sum = main + woken + thread;
          final chats = await until(
            account.chatUpdates,
            () => account.chats,
            (chats) => chats.single.unread == sum,
          ).onError((_, _) => account.chats);
          expect(chats.single.unread, sum);
        }
      }

      await write('t1', root);
      final m1 = await write('m1');
      final t2 = await write('t2', root);
      await arrives(t2);
      await expectUnread(1, 2);
      await pause();
      await expectUnread(1, 2);

      // The thread is hidden. The server and the other device still count it.
      await first.markRead(chat, lanes: {null: m1}, tellOthers: false);
      await expectUnread(0, 2);
      await pause();
      await expectUnread(0, 2);
      // Then the other device reads it, and the first one follows.
      await second.markRead(chat, lanes: {root: t2}, tellOthers: false);
      await expectUnread(0, 0);

      // The other way round, with the last message deleted.
      await write('m2');
      final t3 = await write('t3', root);
      final t4 = await write('t4', root);
      await arrives(t4);
      await expectUnread(1, 2);
      await pause();
      await writer.delete(t4);
      for (final timeline in [atFirst, atSecond]) {
        await timeline.shows(
          (s) =>
              s.messages.any((m) => m.id == t4 && m.content is RedactedContent),
        );
      }
      if (isSummedUp) {
        // The deleted one stays in the number of the server, but not in ours.
        expect((await bob.unreadIn(chat)).threads, {root: 2});
        for (final account in [first, second]) {
          await until(
            account.chatUpdates,
            () => account.chats,
            (chats) => chats.single.unread == 2 + woken,
          );
        }
      }
      await second.markRead(chat, lanes: {root: t4}, tellOthers: false);
      await expectUnread(1, 0);
      expect(atFirst.state.readUpToOf[root], t3);

      // Whoever answers in a thread has read it, which the server is told for
      // that thread alone.
      final t5 = await write('t5', root);
      await arrives(t5);
      await expectUnread(1, 1);
      await atFirst.send('own', target: SendTarget(threadId: root));
      await atFirst.message('own', Delivery.sent);
      await expectUnread(1, 0);
      await atSecond.shows((s) => s.readUpToOf[root] == t5);

      // Everything at once is still one receipt for all.
      await first.markRead(chat, tellOthers: false);
      woken = 0;
      await expectUnread(0, 0);
    });
  }

  test('a refused receipt is not sent for all lanes instead', () async {
    final bob = await RawUser.signUp('bob');
    final alice = await RawUser.signUp('alice');
    final account = await signedIn(bob.name);
    final chat = await alice.createRoom(name: 'Refused', invite: [bob.id]);
    await enter(account.sdkClient!, RoomId(chat));
    final timeline = await account.openTimeline(chat);
    Future<String> write(String text, [String? root]) =>
        alice.send(chat, 'm.room.message', {
          'msgtype': 'm.text',
          'body': text,
          if (root != null)
            'm.relates_to': {'rel_type': 'm.thread', 'event_id': root},
        });
    final root = await write('root');
    final answer = await write('answer', root);
    final other = await write('other');
    await timeline.message('other');
    await account.markRead(chat, messageId: root, tellOthers: false);
    // Synapse knows no such event, so nor its lane.
    await account.markRead(
      chat,
      lanes: {root: r'$of-no-chat'},
      tellOthers: false,
    );
    await account.markRead(chat, lanes: {null: other}, tellOthers: false);
    await timeline.shows((s) => s.unreadOf[null] == null);
    // What came after it in the queue arrives, and the thread is unread.
    await eventually('the receipt for the main lane', () async {
      final (:main, :threads) = await bob.unreadIn(chat);
      return main == 0 && threads[root] == 1 ? true : null;
    }).onError((_, _) async {
      // As above.
      await Future<void>.delayed(const Duration(seconds: 5));
      await write('wake');
      final counts = await bob.unreadIn(chat);
      expect((counts.main, counts.threads), (1, {root: 1}));
      return true;
    });
    expect(timeline.state.unreadOf[root], 1);
    expect(timeline.state.messages.any((m) => m.id == answer), isTrue);
  });
}
