// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app/src/chats/drafts.dart';
import 'package:app/src/chats/emoji.dart';
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppEmojiGroup, findEmoji;
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account.dart';

void main() {
  TimelineState state(List<Message> messages) =>
      TimelineState(messages: messages, hasOlder: false, issues: const []);
  TimelineState next(TimelineState before, List<Message> messages) =>
      before.next(
        messages: messages,
        hasOlder: false,
        issues: const [],
        typing: const [],
        pins: const [],
        rights: const ChatRights(),
        readUpTo: null,
      );

  group('TimelineRows', () {
    final start = DateTime(2026, 3, 1, 23, 30);
    Message at(int minute, String sender) => message(
      '$minute',
      sender: sender,
      time: start.add(Duration(minutes: minute)),
    );

    test('follow every change as if all were worked out again', () {
      for (var seed = 0; seed < 60; seed++) {
        final random = Random(seed);
        var minute = 1000;
        String sender() => [anna, ben, mira][random.nextInt(3)];
        var now = state([
          for (var i = 0; i < 20; i++) at(minute - i * 2, sender()),
        ]);
        var rows = TimelineRows(now.messages);
        for (var step = 0; step < 30; step++) {
          final messages = [...now.messages];
          for (var n = random.nextInt(3); n >= 0; n--) {
            final i = messages.isEmpty ? 0 : random.nextInt(messages.length);
            switch (random.nextInt(4)) {
              case 0:
                messages.insert(0, at(minute += random.nextInt(9), sender()));
              case 1:
                messages.insert(i, at(minute - i * 2, sender()));
              case 2 when messages.isNotEmpty:
                messages.removeAt(i);
              case 3 when messages.isNotEmpty:
                final old = messages[i];
                messages[i] = Message(
                  id: old.id,
                  senderId: old.senderId,
                  senderName: old.senderName,
                  time: old.time,
                  content: const RedactedContent(),
                  protection: Protection.unconfirmed,
                  delivery: old.delivery,
                );
            }
          }
          now = next(now, messages);
          rows = rows.next(now);
          final all = timelineRows(messages);
          expect(rows.keys, [for (final m in messages) m.key]);
          for (final (i, row) in rows.rows.indexed) {
            expect(
              (row.message, row.startsDay, row.isFirst, row.isLast),
              (all[i].message, all[i].startsDay, all[i].isFirst, all[i].isLast),
              reason: 'seed $seed, step $step, row $i',
            );
          }
        }
      }
    });

    test('touch only what changed, and keep the names', () {
      final messages = [for (var i = 9000; i > 0; i--) at(i, ben)];
      final before = state(messages);
      final rows = TimelineRows(messages);
      final after = next(before, [
        ...messages.take(4000),
        message('changed', sender: ben, time: messages[4000].time),
        ...messages.skip(4001),
      ]);
      // The same key, as for an edited message.
      final edited = next(before, [
        ...messages.take(4000),
        Message(
          id: messages[4000].id,
          senderId: ben,
          senderName: 'Ben',
          time: messages[4000].time,
          content: const TextContent('other words'),
          protection: Protection.confirmed,
        ),
        ...messages.skip(4001),
      ]);
      final updated = rows.next(edited);
      expect(identical(updated.keys, rows.keys), isTrue);
      final fresh = [
        for (final (i, row) in updated.rows.indexed)
          if (!identical(row, rows.rows[i])) i,
      ];
      expect(fresh, [3999, 4000, 4001]);
      expect(rows.next(after).keys[4000], after.messages[4000].key);
    });

    test('survive a state that comes twice', () {
      final one = state([at(1, ben)]);
      final two = next(one, [at(2, mira), ...one.messages]);
      final rows = TimelineRows(one.messages).next(two);
      expect(rows.next(two), same(rows));
      // The first state was missed.
      expect(TimelineRows(const []).next(two).keys, rows.keys);
    });

    test('put the pictures of an album into one row', () {
      Message picture(int second, {String caption = '', String by = ben}) =>
          message(
            '',
            sender: by,
            time: start.add(Duration(seconds: second)),
            content: AttachmentContent(
              kind: AttachmentKind.picture,
              name: 'p.jpg',
              caption: caption,
            ),
          );
      final first = picture(0, caption: 'all of them');
      final second = picture(1);
      final other = picture(2, by: mira);
      final now = state([other, second, first]);
      final rows = TimelineRows(now.messages);
      expect([for (final row in rows.rows) row.messages.length], [1, 2]);
      expect(rows.rows.last.album, [first, second]);
      expect(rows.rows.last.message, first);
      expect(rows.keys, [other.key, first.key]);
      expect(rows.rowOf(second.key), first.key);
      expect(rows.rowOf(other.key), other.key);

      // One that has its own words begins another one.
      expect(
        TimelineRows([picture(3, caption: 'and this'), second, first]).rows,
        hasLength(2),
      );

      // The eleventh begins another one, and a new one moves none.
      final many = [for (var i = 0; i < 12; i++) picture(i)].reversed.toList();
      final long = state(many);
      final before = TimelineRows(long.messages);
      expect([for (final r in before.rows) r.messages.length], [2, 10]);
      final after = before.next(next(long, [picture(12), ...many]));
      expect([for (final r in after.rows) r.messages.length], [3, 10]);
      expect(after.keys, before.keys);
      expect(after.rows.last, same(before.rows.last));
    });

    test('older pictures that are loaded move no album on the screen', () {
      final all = [
        for (var i = 24; i >= 0; i--)
          message(
            '',
            sender: ben,
            time: start.add(Duration(seconds: i)),
            content: AttachmentContent(
              kind: AttachmentKind.picture,
              name: 'p.jpg',
            ),
          ),
      ];
      List<int> sizes(TimelineRows rows) => [
        for (final row in rows.rows) row.messages.length,
      ];
      final begun = state(all.take(22).toList());
      final before = TimelineRows(begun.messages);
      expect(sizes(before), [2, 10, 10]);
      final loaded = next(begun, all);
      final after = before.next(loaded);
      expect(sizes(after), [2, 10, 10, 3]);
      expect(after.keys.take(3), before.keys);
      for (var i = 0; i < 3; i++) {
        expect(after.rows[i].album, before.rows[i].album);
      }
      // It stays so when something else changes.
      final more = after.next(
        next(loaded, [
          message(
            'x',
            sender: mira,
            time: start.add(const Duration(minutes: 1)),
          ),
          ...all,
        ]),
      );
      expect(sizes(more), [1, 2, 10, 10, 3]);

      // An album that the end of a page has cut comes together again.
      final few = state(all.skip(19).take(4).toList());
      expect(
        sizes(
          TimelineRows(few.messages).next(next(few, all.skip(19).toList())),
        ),
        [6],
      );
    });

    test('a block ends where something has to be said', () {
      Message by(
        String id, {
        MessageEdit? edit,
        List<PendingChange>? pending,
      }) => Message(
        id: id,
        senderId: ben,
        senderName: 'Ben',
        time: start,
        content: const TextContent('x'),
        protection: Protection.confirmed,
        edit: edit,
        pending: pending ?? const [],
      );
      List<bool> ends(Message older) => [
        for (final row in timelineRows([by('new'), older])) row.isLast,
      ];
      expect(ends(by('a')), [true, false]);
      expect(ends(by('a', edit: MessageEdit(start))), [true, false]);
      expect(ends(by('a', edit: MessageEdit(start, hidesNewer: true))), [
        true,
        true,
      ]);
      expect(
        ends(
          by(
            'a',
            pending: const [
              PendingChange(
                id: 'c',
                kind: ChangeKind.reaction,
                delivery: Delivery.failed,
                text: '👍',
              ),
            ],
          ),
        ),
        [true, true],
      );
    });
  });

  group('Drafts', () {
    late FakeAccount account;
    late Drafts drafts;

    setUp(() => drafts = Drafts(account = FakeAccount()));
    tearDown(() async {
      await drafts.close();
      await account.close();
    });

    test('put a text aside while a message is edited', () {
      drafts
        ..keep('a', 'half a thought')
        ..reply('a', 'm1', threadId: null)
        ..edit('a', 'm2', 'old words')
        // Another message instead: the first text still waits.
        ..edit('a', 'm3', 'older words');
      expect(drafts.of('a'), 'older words');
      expect(drafts.all, unorderedEquals(['older words', 'half a thought']));
      drafts.onSent('a', 'older words', drafts.targetOf('a'));
      expect(drafts.of('a'), 'half a thought');
      expect(drafts.targetOf('a'), (use: DraftUse.reply, messageId: 'm1'));
    });

    test('keep both texts when the edited message is gone', () {
      drafts
        ..keep('a', 'half a thought')
        ..edit('a', 'm2', 'new words')
        ..loseTarget('a');
      expect(drafts.of('a'), 'half a thought\nnew words');
      expect(drafts.targetOf('a'), isNull);
    });

    test('know which text could not be sent', () {
      const failure = AccountFailure.unexpected;
      const edit = (use: DraftUse.edit, messageId: 'm2');
      drafts
        ..keep('a', 'first')
        ..onFailed('a', null, failure);
      expect(drafts.failureOf('a'), failure);
      expect(drafts.failureOf('b'), isNull);
      drafts.edit('a', 'm2', 'words');
      expect(drafts.failureOf('a'), isNull);
      drafts
        ..onFailed('a', edit, failure)
        ..moveTarget('a', 'm3');
      expect(drafts.failureOf('a'), failure);
      final comeBack = drafts.remember('a');
      drafts.onSent('a', 'words', drafts.targetOf('a'));
      expect(drafts.failureOf('a'), failure, reason: 'the first one');
      comeBack();
      expect(drafts.failureOf('a'), isNull);
      drafts
        ..onFailed('a', drafts.targetOf('a'), failure)
        ..loseTarget('a');
      expect(drafts.of('a'), 'first\nwords');
      expect(drafts.failureOf('a'), failure);
      drafts
        ..onSent('a', 'first\nwords', null)
        // It was deleted while it was being stored.
        ..onFailed('a', null, failure);
      expect(drafts.failureOf('a'), isNull);
    });

    test('are one draft of the account, also with a text behind', () {
      drafts
        ..setThread('a', 'root')
        ..keep('a', 'half a thought')
        ..reply('a', 'm1', threadId: 'root')
        ..edit('a', 'm2', 'old words');
      const first = Draft('half a thought', replyTo: 'm1', threadId: 'root');
      expect(
        account.draftOf('a'),
        const Draft('old words', editOf: 'm2', behind: first),
      );
      drafts.moveTarget('a', 'm3');
      expect(drafts.targetOf('a'), (use: DraftUse.edit, messageId: 'm3'));
      final comeBack = drafts.remember('a');
      drafts.reply('a', 'm4', threadId: 'root');
      expect(
        account.draftOf('a'),
        const Draft('half a thought', replyTo: 'm4', threadId: 'root'),
      );
      comeBack();
      expect(account.draftOf('a')!.behind, first);
      drafts.clearTarget('a');
      expect(account.draftOf('a'), first);
      drafts
        ..moveTarget('a', 'm5')
        ..loseTarget('a');
      expect(
        account.draftOf('a'),
        const Draft('half a thought', threadId: 'root'),
      );
    });

    test('keep their thread, also when nothing is left to keep', () async {
      expect(drafts.threadOf('a'), isNull);
      drafts
        ..setThread('a', 'root')
        ..keep('a', 'first');
      expect(account.draftOf('a')!.threadId, 'root');
      drafts.onSent('a', 'first', null);
      expect(account.draftOf('a'), isNull, reason: 'a thread is no text');
      expect(drafts.threadOf('a'), 'root', reason: 'the next one goes there');
      // An edit is for its message, and the thread waits behind it.
      drafts.edit('a', 'm1', 'old words');
      expect(drafts.threadOf('a'), 'root');
      drafts.setThread('a', 'other');
      expect(drafts.of('a'), 'old words');
      drafts.clearTarget('a');
      expect(drafts.threadOf('a'), 'other');
      drafts
        ..keep('a', 'second')
        ..setThread('a', null);
      expect(account.draftOf('a'), const Draft('second'));
      // As after a restart: only the account knows it.
      await account.saveDraft('b', const Draft('third', threadId: 'root'));
      expect(drafts.threadOf('b'), 'root');
      drafts.onSent('b', 'third', null);
      expect(drafts.threadOf('b'), 'root');
    });

    test('leave the thread also behind an edit', () {
      drafts
        ..setThread('a', 'root')
        ..edit('a', 'm1', 'old words')
        ..setThread('a', null);
      expect(drafts.threadOf('a'), isNull);
      drafts.clearTarget('a');
      expect(drafts.sendTargetOf('a'), SendTarget.main);
    });

    test('tell what the account has changed', () async {
      drafts.keep('a', 'half a thought');
      final told = <String>[];
      drafts.changes.listen(told.add);
      // Others may take the chat away, but not the text.
      await account.removeChat('a');
      await pumpEventQueue();
      expect(told, isEmpty);
      expect(drafts.of('a'), 'half a thought');
      account.chats = [chat('a')];
      await account.leave('a');
      await pumpEventQueue();
      expect(told, ['a']);
      expect(drafts.of('a'), isEmpty);
      expect(drafts.all, isEmpty);
    });

    test('are still there when the server has ended the session', () {
      drafts
        ..keep('a', 'half a thought')
        ..edit('a', 'm2', 'old words');
      account.state = AccountState.ended;
      expect(drafts.all, unorderedEquals(['old words', 'half a thought']));
      // Nobody can write now, and nothing may be lost by trying.
      drafts.keep('a', '');
      expect(drafts.all, hasLength(2));
    });

    test('are stored at once after sending, and not while typing', () {
      const edit = (use: DraftUse.edit, messageId: 'm1');
      drafts
        ..keep('a', 'first')
        ..edit('a', 'm1', 'old words');
      expect(account.urgentDrafts, isEmpty);
      drafts.onSent('a', 'first', null);
      expect(account.urgentDrafts, ['a']);
      drafts.onSent('a', 'old words', edit);
      expect(account.urgentDrafts, ['a', 'a']);
      drafts
        ..keep('b', 'second')
        ..onSent('b', 'second', null);
      expect(account.urgentDrafts, ['a', 'a', 'b']);
      expect(account.drafts, isEmpty);
    });

    test('let go only of what was sent', () {
      drafts
        ..keep('a', 'first')
        ..reply('a', 'm1', threadId: null);
      final target = drafts.targetOf('a');
      // Editing begins while the answer is being stored.
      drafts
        ..edit('a', 'm2', 'old words')
        ..onSent('a', 'first', target);
      expect(drafts.of('a'), 'old words');
      drafts.clearTarget('a');
      expect(drafts.of('a'), isEmpty);
      expect(drafts.targetOf('a'), isNull);
    });
  });

  group('emoji', () {
    final names = {
      for (final group in const [
        'smileys', 'people', 'nature', 'food', 'places', //
        'activities', 'objects', 'symbols', 'flags',
      ])
        group: group,
    };
    String read(String language) =>
        File('assets/emoji/$language.txt').readAsStringSync();

    test('are the same in every language, each with a name', () {
      final english = readEmoji(read('en'), names);
      final german = readEmoji(read('de'), names);
      List<String> symbols(List<AppEmojiGroup> groups) => [
        for (final group in groups) ...[
          for (final emoji in group.emoji) emoji.symbol,
        ],
      ];
      expect(symbols(english), symbols(german));
      expect(symbols(english).toSet(), hasLength(greaterThan(1500)));
      expect(symbols(english), containsAll(quickReactions));
      for (final group in [...english, ...german]) {
        expect(group.emoji, isNotEmpty);
        expect(group.emoji.every((e) => e.name.isNotEmpty), isTrue);
      }
      // One line for each symbol, nothing else.
      expect(
        const LineSplitter().convert(read('en')).length,
        symbols(english).length + 9,
      );
    });

    test('are found by name first, then by other words', () {
      final german = readEmoji(read('de'), names);
      expect(findEmoji(german, 'igel').first.symbol, '🦔');
      expect(findEmoji(german, 'IGEL ').first.symbol, '🦔');
      expect(findEmoji(german, 'rotes herz').first.symbol, '❤️');
      expect(findEmoji(german, 'lachen'), isNotEmpty);
      expect(findEmoji(german, 'xyzxyz'), isEmpty);
      expect(findEmoji(german, '  '), isEmpty);
    });
  });
}
