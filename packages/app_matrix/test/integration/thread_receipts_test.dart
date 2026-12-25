// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/storage.dart';

/// How many messages are unread in the main lane and in the one thread.
typedef Counts = ({int main, int thread});

const _private = 'm.read.private';
const _public = 'm.read';

/// The message that makes a server count again.
const _wake = 'm-wake';

/// Whether a second device counts the unread messages of a thread as the server
/// does, whatever order the receipts came in:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  /// By the rule for reading: a message is read at or before the position for
  /// all or that of its own lane. `m.fully_read` counts for the main lane, and
  /// an own message for its own.
  Counts countHere(List<Event> events, LatestReceiptState state, Room room) {
    final roots = <String?>[
      for (final event in events)
        event.relationshipType == RelationshipTypes.thread
            ? event.relationshipEventId
            : null,
    ];
    int count(String? root) {
      final lane = root == null ? state.mainThread : state.byThread[root];
      final read = {
        for (final receipts in [state.global, ?lane]) ...[
          ?receipts.ownPrivate?.eventId as String?,
          ?receipts.ownPublic?.eventId as String?,
        ],
        if (root == null) room.fullyRead as String,
      };
      var unread = 0;
      for (final (i, event) in events.indexed) {
        final isMine = event.senderId == room.client.userID;
        if (read.contains(event.eventId)) break;
        if (event.stateKey != null || roots[i] != root) continue;
        if (isMine) break;
        unread++;
      }
      return unread;
    }

    final thread = roots.nonNulls.toSet().single;
    return (main: count(null), thread: count(thread));
  }

  var questions = 0;
  var cases = 0;
  var secondLooks = 0;
  tearDownAll(
    () => debugPrint(
      'The server was behind at first in $secondLooks of $cases cases.',
    ),
  );

  /// What the server tells a client that asks for each thread.
  Future<Counts> askServer(RawUser reader, String chat) async {
    final filter = jsonEncode({
      'room': {
        'rooms': [chat],
        'timeline': {
          // It gives its old answer to the same question for minutes.
          'limit': 1 + ++questions % 100,
          'unread_thread_notifications': true,
        },
      },
    });
    final sync = await reader.call(
      'GET',
      '/sync?filter=${Uri.encodeQueryComponent(filter)}',
    );
    final counts = ((sync['rooms']! as Map)['join'] as Map)[chat] as Map;
    int of(Object? counts) =>
        (counts as Map?)?['notification_count'] as int? ?? 0;
    final threads = counts['unread_thread_notifications'] as Map? ?? const {};
    return (
      main: of(counts['unread_notifications']),
      thread: threads.values.fold<int>(0, (sum, c) => sum + of(c)),
    );
  }

  /// Synapse adds up its counts every 30 seconds. In a lane that was never read
  /// before, it notices a receipt only the next time, and says so only after
  /// the next message. So if it does not say [wanted] at once, it is given that
  /// chance, and what it says then counts.
  Future<Counts> countThere(RawUser reader, _Chat chat, Counts wanted) async {
    final counts = await askServer(reader, chat.id);
    cases++;
    if (counts == wanted) return counts;
    secondLooks++;
    await Future<void>.delayed(const Duration(seconds: 35));
    await chat.write(_wake);
    final (:main, :thread) = await askServer(reader, chat.id);
    return (main: main - 1, thread: thread);
  }

  for (final isEncrypted in [false, true]) {
    final kind = isEncrypted ? 'an encrypted' : 'an open';
    group('receipts in $kind chat', () {
      late RawUser reader;
      late Storage storage;
      late MatrixAccount second;
      late Client carol;
      var chats = 0;

      setUp(() async {
        // The same person on two devices: one that reads, and ours.
        reader = await RawUser.signUp('bob');
        storage = await Storage.temporary();
        addTearDown(storage.delete);
        second = await storage.openAccount();
        addTearDown(() => second.close());
        await second.signInAs(reader.name);
        await second.reaches(AccountState.online);
        chats = 0;
      });

      Future<_Chat> newChat() async {
        // Nobody may make many chats at once.
        if (chats % 8 == 0) {
          carol = await otherDevice(await register('carol'));
          addTearDown(carol.dispose);
          if (isEncrypted) await carol.initCryptoIdentity();
        }
        final id = await carol.createRoom(
          name: 'Chat ${chats++}',
          // Without an invitation: Synapse counts one as an unread message until
          // the chat is read for the first time.
          preset: CreateRoomPreset.publicChat,
          initialState: [
            if (isEncrypted)
              StateEvent(
                type: EventTypes.Encryption,
                stateKey: '',
                content: {'algorithm': 'm.megolm.v1.aes-sha2'},
              ),
          ],
        );
        await reader.join(id);
        await inside(carol, id);
        await eventually('the reader', () async {
          final people = await carol.getRoomById(id)!.requestParticipants([
            Membership.join,
          ], true);
          return people.length == 2 ? true : null;
        });
        final chat = _Chat(reader, carol.getRoomById(id)!);
        await chat.write('root');
        for (final name in ['m2', 't1', 'm3', 't2', 'm4', 't3', 'm5']) {
          await chat.write(name);
        }
        return chat;
      }

      /// What both say once the second device knows all that happened.
      Future<({Counts here, Counts there})> counted(
        _Chat chat,
        Counts wanted,
      ) async {
        final last = await chat.write('m-last-${chat.ids.length}');
        final client = second.sdkClient! as MatrixClient;
        final room = await eventually(
          'the chat',
          () async => client.getRoomById(RoomId(chat.id)),
        );
        final events = await eventually('the last message', () async {
          var events = await client.store.getEventList(room);
          if (events.firstOrNull?.eventId != last) return null;
          if (!events.any((e) => e.eventId == chat.ids['root'])) {
            await room.requestHistory();
            events = await client.store.getEventList(room);
          }
          return events.any((e) => e.eventId == chat.ids['root'])
              ? events
              : null;
        });
        return (
          here: countHere(events, room.receiptState, room),
          there: await countThere(reader, chat, wanted),
        );
      }

      test('for all and for the thread, in every order', () async {
        final wrong = <String>[];
        final wanted = <String, Counts>{};
        for (final isAllFirst in [true, false]) {
          for (final isAllFurther in [true, false]) {
            for (final type in [_private, _public]) {
              final chat = await newChat();
              Future<void> all() =>
                  chat.readAll(isAllFurther ? 'm4' : 'm2', type);
              Future<void> thread() =>
                  chat.readLane(isAllFurther ? 't1' : 't2', type);
              for (final step in isAllFirst ? [all, thread] : [thread, all]) {
                await step();
              }
              final Counts expected = isAllFurther
                  ? (main: 1 + 1, thread: 1)
                  : (main: 3 + 1, thread: 1);
              final (:here, :there) = await counted(chat, expected);
              final name =
                  '${isAllFirst ? 'all, thread' : 'thread, all'}; '
                  '${isAllFurther ? 'all' : 'thread'} further; $type';
              if (here != expected || there != expected) {
                wrong.add('$name: wanted $expected, here $here, server $there');
              }
              // [countThere] may have written one more to wake the server.
              wanted[chat.id] = (
                main: expected.main + (chat.ids.containsKey(_wake) ? 1 : 0),
                thread: expected.thread,
              );
            }
          }
        }
        expect(wrong, isEmpty);

        // The same after a restart, and on a device that was not there when
        // the receipts came.
        await second.close();
        second = await storage.openAccount();
        await second.reaches(AccountState.online);
        final third = await otherDevice(reader.name);
        addTearDown(third.dispose);
        final client = second.sdkClient! as MatrixClient;
        final after = <String, Counts>{};
        final fresh = <String, Counts>{};
        for (final chat in wanted.keys) {
          final id = RoomId(chat);
          await eventually(
            'the chat on the new device',
            () async => third.getRoomById(id),
          );
          final room = client.getRoomById(id)!;
          final events = await client.store.getEventList(room);
          after[chat] = countHere(events, room.receiptState, room);
          final there = third.getRoomById(id)!;
          fresh[chat] = countHere(events, there.receiptState, there);
        }
        expect(after, wanted);
        expect(fresh, wanted);
      });

      Future<void> check(
        List<String> wrong,
        String name,
        Counts expected,
        Future<void> Function(_Chat chat) read,
      ) async {
        final chat = await newChat();
        await read(chat);
        final (:here, :there) = await counted(chat, expected);
        if (here != expected || there != expected) {
          wrong.add('$name: wanted $expected, here $here, server $there');
        }
      }

      test('for all, the main lane and the thread, in every order', () async {
        final wrong = <String>[];
        // Three receipts, in all six orders.
        final steps = <String, Future<void> Function(_Chat)>{
          'all': (c) => c.readAll('m2', _private),
          'main': (c) => c.readLane('m4', _private),
          'thread': (c) => c.readLane('t2', _private),
        };
        for (final a in steps.keys) {
          for (final b in steps.keys) {
            for (final c in steps.keys) {
              if ({a, b, c}.length < 3) continue;
              await check(wrong, '$a, $b, $c', (main: 2, thread: 1), (
                chat,
              ) async {
                for (final step in [a, b, c]) {
                  await steps[step]!(chat);
                }
              });
            }
          }
        }
        expect(wrong, isEmpty);
      });

      test('further cases', () async {
        final wrong = <String>[];
        await check(wrong, 'nothing read', (main: 6, thread: 3), (_) async {});
        await check(wrong, 'only main', (main: 2, thread: 3), (chat) async {
          await chat.readLane('m4', _private);
        });
        await check(wrong, 'only the thread', (main: 6, thread: 1), (
          chat,
        ) async {
          await chat.readLane('t2', _private);
        });
        // The server can name only one of two receipts of a person for one
        // event.
        for (final isAllFirst in [true, false]) {
          await check(
            wrong,
            'both at the same event, all ${isAllFirst ? 'first' : 'last'}',
            (main: 3, thread: 1),
            (chat) async {
              if (isAllFirst) await chat.readAll('t2', _private);
              await chat.readLane('t2', _private);
              if (!isAllFirst) await chat.readAll('t2', _private);
            },
          );
        }
        await check(wrong, 'an older one last', (main: 3, thread: 1), (
          chat,
        ) async {
          await chat.readAll('m3', _private);
          await chat.readLane('t2', _private);
          await chat.readLane('t1', _private);
          await chat.readAll('m2', _private);
        });
        await check(
          wrong,
          'all privately, the thread publicly',
          (main: 4, thread: 1),
          (chat) async {
            await chat.readAll('m2', _private);
            await chat.readLane('t2', _public);
          },
        );
        await check(
          wrong,
          'all publicly, further privately',
          (main: 2, thread: 1),
          (chat) async {
            await chat.readAll('m2', _public);
            await chat.readAll('m4', _private);
          },
        );
        expect(wrong, isEmpty);
      });

      // Two signs that the server leaves out of its count.
      test('the mark for everything read, and own messages', () async {
        final found = <String, ({Counts here, Counts there})>{};
        final wanted = <String, ({Counts here, Counts there})>{};
        for (final (name, read, here, there)
            in <(String, Future<void> Function(_Chat), Counts, Counts)>[
              (
                'the mark further than the receipt',
                (chat) async {
                  await chat.readLane('m2', _private);
                  await chat.markAll('m4');
                },
                (main: 2, thread: 3),
                (main: 4, thread: 3),
              ),
              (
                'the receipt further than the mark',
                (chat) async {
                  await chat.markAll('m2');
                  await chat.readLane('m4', _private);
                },
                (main: 2, thread: 3),
                (main: 2, thread: 3),
              ),
              (
                'an own message in the main lane',
                (chat) => chat.writeOwn('m-own'),
                (main: 1, thread: 3),
                (main: 6, thread: 3),
              ),
              (
                'an own message in the thread',
                (chat) => chat.writeOwn('t-own'),
                (main: 6, thread: 0),
                (main: 6, thread: 3),
              ),
              (
                'an own message in each',
                (chat) async {
                  await chat.writeOwn('t-own');
                  await chat.writeOwn('m-own');
                  await chat.write('t4');
                },
                (main: 1, thread: 1),
                (main: 6, thread: 4),
              ),
            ]) {
          final chat = await newChat();
          await read(chat);
          found[name] = await counted(chat, there);
          wanted[name] = (here: here, there: there);
        }
        expect(found, wanted);
      });
    });
  }

  test('an own message and what was read before it', () async {
    final carol = await otherDevice(await register('carol'));
    addTearDown(carol.dispose);
    final bob = await RawUser.signUp('bob');
    final found = <String, Counts>{};
    for (final (name, reply) in [
      ('in the main lane', false),
      ('in the thread', true),
    ]) {
      final id = await carol.createRoom(preset: CreateRoomPreset.publicChat);
      await bob.join(id);
      await inside(carol, id);
      final chat = _Chat(bob, carol.getRoomById(id)!);
      for (final text in ['root', 't1', 'm2', 't2', 'm3']) {
        await chat.write(text);
      }
      await bob.send(id, 'm.room.message', {
        'msgtype': 'm.text',
        'body': 'own',
        if (reply)
          'm.relates_to': {
            'rel_type': 'm.thread',
            'event_id': chat.ids['root'],
          },
      });
      await chat.write('t3');
      await chat.write('m4');
      found[name] = await askServer(bob, id);
    }
    // For the server nobody has read a message by answering it.
    expect(found, {
      'in the main lane': (main: 4, thread: 3),
      'in the thread': (main: 4, thread: 3),
    });
  });

  test('what the server refuses', () async {
    final alice = await RawUser.signUp('alice');
    final bob = await RawUser.signUp('bob');
    final room = await alice.createRoom(invite: [bob.id]);
    await bob.join(room);
    Future<String> write(String text, [String? root]) =>
        alice.send(room, 'm.room.message', {
          'msgtype': 'm.text',
          'body': text,
          if (root != null)
            'm.relates_to': {'rel_type': 'm.thread', 'event_id': root},
        });
    final root = await write('root');
    final answer = await write('answer', root);
    final other = await write('other');
    final deleted = await write('deleted', root);
    await alice.redact(room, deleted);
    final edit = await alice.send(room, 'm.room.message', {
      'msgtype': 'm.text',
      'body': '* new',
      'm.new_content': {'msgtype': 'm.text', 'body': 'new'},
      'm.relates_to': {'rel_type': 'm.replace', 'event_id': answer},
    });
    final reaction = await alice.send(room, 'm.reaction', {
      'm.relates_to': {
        'rel_type': 'm.annotation',
        'event_id': answer,
        'key': 'x',
      },
    });
    Future<int> receipt(String type, String event, String thread) async =>
        (await bob.request(
          'POST',
          '/_matrix/client/v3/rooms/${Uri.encodeComponent(room)}/receipt/$type/'
              '${Uri.encodeComponent(event)}',
          {'thread_id': thread},
        )).statusCode;
    expect(
      {
        'answer in main': await receipt(_private, answer, 'main'),
        'other in the thread': await receipt(_private, other, root),
        'fully read in the thread': await receipt('m.fully_read', answer, root),
        'root in main': await receipt(_private, root, 'main'),
        'root in the thread': await receipt(_private, root, root),
        'answer in the thread': await receipt(_private, answer, root),
        // The server forgets the thread of a deleted message.
        'deleted in the thread': await receipt(_private, deleted, root),
        'deleted in main': await receipt(_private, deleted, 'main'),
        'edit in the thread': await receipt(_private, edit, root),
        'edit in main': await receipt(_private, edit, 'main'),
        'reaction in the thread': await receipt(_private, reaction, root),
        'reaction in main': await receipt(_private, reaction, 'main'),
      },
      {
        'answer in main': 400,
        'other in the thread': 400,
        'fully read in the thread': 400,
        'root in main': 200,
        'root in the thread': 200,
        'answer in the thread': 200,
        'deleted in the thread': 400,
        'deleted in main': 200,
        'edit in the thread': 200,
        'edit in main': 400,
        'reaction in the thread': 200,
        'reaction in main': 400,
      },
    );
  });
}

/// A chat in which somebody else writes and one device of the reader reads.
final class _Chat {
  _Chat(this._reader, this._there);

  final RawUser _reader;
  final Room _there;

  /// The IDs of the messages by their names. Those with a `t` are in the thread.
  final ids = <String, String>{};

  String get id => _there.id;
  String get _path => '/rooms/${Uri.encodeComponent(id)}';

  Future<String> write(String name) async {
    final root = name.startsWith('t') ? ids['root'] : null;
    return ids[name] = (await _there.sendEvent({
      'msgtype': 'm.text',
      'body': name,
      if (root != null)
        'm.relates_to': {
          'rel_type': 'm.thread',
          'event_id': root,
          'is_falling_back': true,
          'm.in_reply_to': {'event_id': root},
        },
    }))!;
  }

  /// Written by the reader, on the device that reads.
  Future<void> writeOwn(String name) => _reader.send(id, 'm.room.message', {
    'msgtype': 'm.text',
    'body': name,
    if (name.startsWith('t'))
      'm.relates_to': {'rel_type': 'm.thread', 'event_id': ids['root']},
  });

  /// Only the mark for everything read, without a receipt.
  Future<void> markAll(String name) =>
      _reader.call('POST', '$_path/read_markers', {'m.fully_read': ids[name]});

  /// As the app does: with the mark for everything read.
  Future<void> readAll(String name, String type) => _reader.call(
    'POST',
    '$_path/read_markers',
    {'m.fully_read': ids[name], type: ids[name]},
  );

  Future<void> readLane(String name, String type) => _reader.call(
    'POST',
    '$_path/receipt/$type/${Uri.encodeComponent(ids[name]!)}',
    {'thread_id': name.startsWith('t') ? ids['root'] : 'main'},
  );
}
