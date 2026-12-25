// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

/// Is ignored in the end.
const dave = '@dave:example.test';

enum Kind { message, unreadable, edit, reaction, deletion, deleted }

/// One event of an invented chat, by its place.
typedef Said = ({Kind kind, String sender, int? thread, int? about});

/// A receipt, or with [type] `m.fully_read` that mark. A [lane] of -1 is the
/// main one, null is none.
typedef Sign = ({String user, String type, int at, int? lane});

/// The rules of the Matrix specification for threads and receipts, written
/// down on their own and as plainly as possible. Nothing here is shared with
/// the program. It is slow and looks at everything every time.
final class Model {
  Model(this.chat, this.events, this.signs, {this.first});

  final String chat;
  final List<Said> events;

  /// In the order in which the server said them.
  final List<Sign> signs;

  /// Where the history begins that this device has. Null if it has everything.
  final int? first;

  int get _start => first ?? 0;

  bool isMessage(int i) =>
      events[i].kind == Kind.message || events[i].kind == Kind.unreadable;

  /// Whether the message at [i] was deleted later.
  bool isDeleted(int i) =>
      events[i].kind == Kind.deleted ||
      events.any((e) => e.kind == Kind.deletion && e.about == i);

  /// The place of the first message of the thread, -1 in the main lane. What
  /// says something about another event is where that one is.
  int laneOf(int i) => switch (events[i]) {
    Said(:final thread?) => thread,
    Said(:final about?) => laneOf(about),
    _ => -1,
  };

  /// The last receipt of each kind for each lane, if this device has its event.
  Iterable<Sign> signsOf(String user) => {
    for (final sign in signs)
      if (sign.user == user) (sign.type, sign.lane): sign,
  }.values.where((sign) => sign.at >= _start && sign.at < events.length);

  bool isRead(int i, String user, {bool byWriting = true}) =>
      signsOf(user).any(
        (sign) =>
            sign.at >= i &&
            (sign.type == 'm.fully_read'
                ? laneOf(i) == -1
                : sign.lane == null || sign.lane == laneOf(i)),
      ) ||
      byWriting &&
          [for (var j = i; j < events.length; j++) j].any(
            (j) =>
                events[j].sender == user &&
                isMessage(j) &&
                !isDeleted(j) &&
                laneOf(j) == laneOf(i),
          );

  bool isUnread(int i) =>
      i >= _start &&
      isMessage(i) &&
      !isDeleted(i) &&
      events[i].sender != userId &&
      events[i].sender != dave &&
      !isRead(i, userId);

  /// By lane.
  Map<String?, int> get unread {
    final result = <String?, int>{};
    for (var i = 0; i < events.length; i++) {
      if (!isUnread(i)) continue;
      final lane = laneOf(i);
      result.update(
        lane < 0 ? null : idOf(lane),
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }
    return result;
  }

  /// Whether the newest hundred events show how far the main lane was read.
  /// Further up the program looks only for threads, and says less than there is
  /// or what the server counts.
  bool get isNear {
    final far = events.length - 100;
    return far <= _start ||
        signsOf(userId)
            .any((sign) => sign.at >= far && (sign.lane ?? -1) == -1) ||
        [for (var i = far; i < events.length; i++) i].any(
          (i) =>
              events[i].sender == userId &&
              isMessage(i) &&
              !isDeleted(i) &&
              laneOf(i) == -1,
        );
  }

  /// A server knows only receipts, and also what this device does not have.
  int get onServer {
    final whole = Model(chat, events, [
      for (final sign in signs)
        if (sign.type != 'm.fully_read') sign,
    ]);
    return [
      for (var i = 0; i < events.length; i++)
        if (isMessage(i) &&
            !isDeleted(i) &&
            events[i].sender != userId &&
            !whole.isRead(i, userId, byWriting: false))
          i,
    ].length;
  }

  String idOf(int i) => i < events.length ? '\$e$i/$chat' : '\$nowhere/$chat';

  int placeOf(String id) => int.parse(id.substring(2, id.indexOf('/')));

  Map<String, Object?> eventAt(int i) {
    final said = events[i];
    final relation = switch (said) {
      Said(:final thread?) => {
        'rel_type': 'm.thread',
        'event_id': idOf(thread),
      },
      Said(kind: Kind.edit, :final about?) => {
        'rel_type': 'm.replace',
        'event_id': idOf(about),
      },
      Said(kind: Kind.reaction, :final about?) => {
        'rel_type': 'm.annotation',
        'event_id': idOf(about),
        'key': '👍',
      },
      _ => null,
    };
    final words = {'msgtype': 'm.text', 'body': '$i'};
    return {
      ...event(
        switch (said.kind) {
          Kind.unreadable => 'm.room.encrypted',
          Kind.reaction => 'm.reaction',
          Kind.deletion => 'm.room.redaction',
          _ => 'm.room.message',
        },
        switch (said.kind) {
          Kind.deleted => {},
          Kind.deletion => {'redacts': idOf(said.about!)},
          Kind.unreadable => {
            'algorithm': 'm.megolm.v1.aes-sha2',
            'ciphertext': 'invented',
            'session_id': 'invented',
            'm.relates_to': ?relation,
          },
          Kind.edit => {
            ...words,
            'm.new_content': words,
            'm.relates_to': relation,
          },
          Kind.reaction => {'m.relates_to': relation},
          Kind.message => {...words, 'm.relates_to': ?relation},
        },
        sender: said.sender,
        unsigned: switch (said.kind) {
          Kind.deleted => {
            'redacted_because': {
              'type': 'm.room.redaction',
              'sender': said.sender,
              'content': <String, Object?>{},
            },
          },
          _ when said.sender == userId && isFromHere(i) => {
            'transaction_id': 'sent-$i-$chat',
          },
          _ => null,
        },
      ),
      if (said.kind == Kind.deletion) 'redacts': idOf(said.about!),
      'event_id': idOf(i),
    };
  }

  @override
  String toString() => [
    'chat $chat, here from $_start',
    for (final (i, Said(:kind, :sender, :about)) in events.indexed)
      '$i ${kind.name} of ${sender.split(':').first}'
          '${about == null ? '' : ' about $about'} in ${laneOf(i)}'
          '${isUnread(i) ? ', unread' : ''}',
    ...signs,
  ].join('\n');
}

/// Whether this device has sent the own message at [i]. Half of them.
bool isFromHere(int i) => i.isEven;

/// A chat with up to three threads, in which anything happens.
Model invent(String chat, Random random) {
  T any<T>(List<T> of) => of[random.nextInt(of.length)];
  bool chance(int percent) => random.nextInt(100) < percent;
  final events = <Said>[];
  final roots = <int>[];
  final length = chance(15) ? 100 + random.nextInt(60) : 3 + random.nextInt(35);
  Model model() => Model(chat, events, const []);
  while (events.length < length) {
    final sender = chance(12) ? userId : any([bob, bob, carol, carol, dave]);
    final whole = [
      for (var i = 0; i < events.length; i++)
        if (model().isMessage(i) && !model().isDeleted(i)) i,
    ];
    final own = [
      for (final i in whole)
        if (events[i].sender == sender) i,
    ];
    // What was read by a message from here was told to the server at once, and
    // stays read if that message is deleted later.
    final deletable = [
      for (final i in own)
        if (sender != userId || !isFromHere(i)) i,
    ];
    final what = random.nextInt(100);
    if (what < 12 && whole.isNotEmpty) {
      events.add((
        kind: Kind.reaction,
        sender: sender,
        thread: null,
        about: any(whole),
      ));
    } else if (what < 20 && own.isNotEmpty) {
      events.add((
        kind: Kind.edit,
        sender: sender,
        thread: null,
        about: any(own),
      ));
    } else if (what < 26 && deletable.isNotEmpty) {
      events.add((
        kind: Kind.deletion,
        sender: sender,
        thread: null,
        about: any(deletable),
      ));
    } else if (what < 30) {
      // Nobody here has ever seen what it was, or in which thread.
      events.add((
        kind: Kind.deleted,
        sender: sender,
        thread: null,
        about: null,
      ));
    } else {
      final main = [
        for (final i in whole)
          if (events[i].thread == null) i,
      ];
      if (roots.length < 3 && main.isNotEmpty && chance(20)) {
        roots.add(any(main));
      }
      events.add((
        kind: chance(15) ? Kind.unreadable : Kind.message,
        sender: sender,
        thread: roots.isNotEmpty && chance(45) ? any(roots) : null,
        about: null,
      ));
    }
  }
  final signs = <Sign>[
    for (var i = random.nextInt(8); i > 0; i--)
      () {
        final at = random.nextInt(length + 1);
        final type = any(['m.read.private', 'm.read.private', 'm.read']);
        final isMark = chance(15);
        return (
          user: isMark ? userId : any([userId, userId, bob, carol]),
          type: isMark ? 'm.fully_read' : type,
          at: at,
          lane: isMark || chance(30)
              ? null
              // Seldom not the lane of the event.
              : at == length || chance(5)
              ? any([-1, ...roots])
              : model().laneOf(at),
        );
      }(),
  ];
  return Model(chat, events, signs);
}

/// Counts and marks compared with the plain rules, for many chats in which
/// messages, receipts and gaps come in any order.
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

  /// Several steps, so that everything can come early and late.
  const steps = 6;

  for (final seed in [
    for (
      var i = 0;
      i < const int.fromEnvironment('SEEDS', defaultValue: 2);
      i++
    )
      const int.fromEnvironment('SEED', defaultValue: 1) + i,
  ]) {
    test('any order gives what the specification says, $seed', () async {
      final random = Random(seed);
      account = await storage.openAccount(httpClient: server);
      await account!.signInTo(server);
      final models = <String, Model>{};
      final updates = [
        for (var i = 0; i < steps; i++) <String, Map<String, Object?>>{},
      ];
      for (var c = 0; c < 120; c++) {
        final chat = '!c$c:example.test';
        final whole = invent(chat, random);
        final length = whole.events.length;
        final cuts = [
          for (var i = 1; i < steps; i++) random.nextInt(length + 1),
        ]..sort();
        final begins = [0, ...cuts];
        final ends = [...cuts, length];
        // The server left something out before one of the steps.
        final gap = random.nextInt(5) == 0
            ? 1 + random.nextInt(steps - 1)
            : null;
        final model = Model(
          chat,
          whole.events,
          whole.signs,
          first: gap == null ? null : begins[gap],
        );
        models[chat] = model;
        final saidIn = [for (final _ in model.signs) random.nextInt(steps)]
          ..sort();
        for (var step = 0; step < steps; step++) {
          final said = [
            for (final (i, sign) in model.signs.indexed)
              if (saidIn[i] == step) sign,
          ];
          updates[step][chat] = {
            if (step == 0)
              'state': {
                'events': [
                  event('m.room.create', {}, stateKey: ''),
                  for (final id in [userId, bob, carol, dave]) member(id),
                ],
              },
            'unread_notifications': {'notification_count': model.onServer},
            'timeline': {
              // The server does not send what it has left out.
              'events': [
                for (var i = begins[step]; i < ends[step]; i++)
                  if (gap == null || step != gap - 1) model.eventAt(i),
              ],
              if (step == gap) ...{'limited': true, 'prev_batch': 'gap'},
            },
            'ephemeral': {
              'events': [
                for (final Sign(:user, :type, :at, :lane) in said)
                  if (type != 'm.fully_read')
                    {
                      'type': 'm.receipt',
                      'content': {
                        model.idOf(at): {
                          type: {
                            user: {
                              'ts': 1000 + at,
                              'thread_id': ?switch (lane) {
                                null => null,
                                -1 => 'main',
                                final root => model.idOf(root),
                              },
                            },
                          },
                        },
                      },
                    },
              ],
            },
            'account_data': {
              'events': [
                for (final sign in said)
                  if (sign.type == 'm.fully_read')
                    {
                      'type': 'm.fully_read',
                      'content': {'event_id': model.idOf(sign.at)},
                    },
              ],
            },
          };
        }
      }
      server.push({
        'rooms': {'join': updates.first},
      });
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.length == models.length,
      );
      // Some are open all the time.
      final open = {
        for (final chat in models.keys)
          if (random.nextInt(3) == 0) chat: await account!.openTimeline(chat),
      };
      for (final update in updates.skip(1)) {
        server.push({
          'rooms': {'join': update},
        });
      }
      server.push({
        'account_data': {
          'events': [
            {
              'type': 'm.ignored_user_list',
              'content': {
                'ignored_users': {dave: <String, Object?>{}},
              },
            },
          ],
        },
      });
      // Comes last.
      server.pushOther('join', '!end:example.test');
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.any((chat) => chat.id == '!end:example.test'),
      );

      Future<void> compare(String when, Map<String, ChatTimeline> open) async {
        for (final MapEntry(key: chat, value: model) in models.entries) {
          final wanted = model.unread;
          final reason = '$when, seed $seed, $model';
          final timeline = open[chat] ?? await account!.openTimeline(chat);
          bool isRight(TimelineState s) =>
              s.unreadOf.length == wanted.length &&
                  wanted.entries.every((e) => s.unreadOf[e.key] == e.value) ||
              !model.isNear &&
                  s.unreadOf.isNotEmpty &&
                  s.unreadOf.entries.every((e) => e.value <= wanted[e.key]!);
          if (open.containsKey(chat)) {
            await timeline
                .shows(isRight)
                .timeout(const Duration(seconds: 3))
                .onError((_, _) => timeline.state);
          }
          final state = timeline.state;
          if (!isRight(state)) expect(state.unreadOf, wanted, reason: reason);
          for (final message in state.messages) {
            final i = model.placeOf(message.id);
            for (final receipt in message.readBy) {
              expect(
                model.isRead(i, receipt.person.id),
                isTrue,
                reason: '$i by ${receipt.person.id} $reason',
              );
            }
          }
          // Nothing at or before a mark is unread, or it would be silent.
          for (final (lane, id) in [
            if (state.readUpTo case final id?) ('all', id),
            for (final MapEntry(:key, :value) in state.readUpToOf.entries)
              (key, value),
          ]) {
            for (var i = 0; i <= model.placeOf(id); i++) {
              final isIn =
                  lane == 'all' ||
                  lane ==
                      (model.laneOf(i) < 0
                          ? null
                          : model.idOf(model.laneOf(i)));
              if (!isIn || !state.messages.any((m) => m.id == model.idOf(i))) {
                continue;
              }
              expect(
                model.isUnread(i),
                isFalse,
                reason: '$lane $id $i $reason',
              );
            }
          }
          final sum = wanted.values.fold(0, (a, b) => a + b);
          final isExact = model.first == null && model.isNear;
          final least = isExact ? sum : min(sum, model.onServer);
          final most = isExact ? sum : model.onServer;
          int listed() => account!.chats.firstWhere((c) => c.id == chat).unread;
          // It can still be looking.
          await until(
            account!.chatUpdates,
            () => account!.chats,
            (_) => listed() >= least && listed() <= most,
            timeout: const Duration(seconds: 5),
          ).onError((_, _) => account!.chats);
          expect(
            listed(),
            inInclusiveRange(least, most),
            reason: 'list $reason',
          );
          await timeline.close();
        }
      }

      await compare('live', open);
      await account!.close();
      account = await storage.openAccount(httpClient: server);
      await account!.reaches(AccountState.online);
      await compare('after a restart', const {});

      // Whatever the server was told is true, and names the right lane.
      var told = 0;
      for (final Call(:path, :body) in server.calls) {
        if (path.split('/') case [_, _, final room, 'receipt', _, final id]) {
          final model = models[Uri.decodeComponent(room)]!;
          final i = model.placeOf(Uri.decodeComponent(id));
          final lane = model.laneOf(i);
          expect(body['thread_id'], lane < 0 ? 'main' : model.idOf(lane));
          expect(model.isRead(i, userId), isTrue, reason: '$i $model');
          told++;
        }
      }
      expect(told, greaterThan(0));
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
