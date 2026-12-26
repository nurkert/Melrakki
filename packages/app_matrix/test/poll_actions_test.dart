// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Starting, voting, ending and changing: what leaves for the server, when, and
// what is shown until it has answered.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/poll_event.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

const _old = 'org.matrix.msc3381.poll';
const _text = 'org.matrix.msc1767.text';
final _relations = '/rooms/${Uri.encodeComponent(roomId)}/relations/';

/// All times of the others count from here, long ago.
final _start = DateTime.now().subtract(const Duration(hours: 1));

Map<String, Object?> _at(Map<String, Object?> event, int second) => {
  ...event,
  'origin_server_ts': _start
      .add(Duration(seconds: second))
      .millisecondsSinceEpoch,
};

Map<String, Object?> _poll({
  String sender = bob,
  String kind = 'disclosed',
  int most = 1,
}) => _at(
  event('$_old.start', {
    '$_old.start': {
      'question': {_text: 'Lunch?'},
      'kind': '$_old.$kind',
      'max_selections': most,
      'answers': [
        for (final (id, text) in [
          ('a', 'Soup'),
          ('b', 'Bread'),
          ('c', 'Nothing'),
        ])
          {'id': id, _text: text},
      ],
    },
  }, sender: sender),
  0,
);

Map<String, Object?> _about(Object? id) => {
  'rel_type': 'm.reference',
  'event_id': id,
};

Map<String, Object?> _vote(
  Object? poll,
  List<String> answers, {
  String sender = carol,
  int at = 10,
}) => _at(
  event('$_old.response', {
    'm.relates_to': _about(poll),
    '$_old.response': {'answers': answers},
  }, sender: sender),
  at,
);

Map<String, Object?> _end(Object? poll, {String sender = bob, int at = 100}) =>
    _at(
      event('$_old.end', {
        'm.relates_to': _about(poll),
        '$_old.end': <String, Object?>{},
      }, sender: sender),
      at,
    );

final _lunch = NewPoll(question: 'Lunch?', options: ['Soup', 'Bread']);

void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    server.overrides[_relations] = (_) => (200, {'chunk': const <Object>[]});
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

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
        ...state,
      ],
    );
    return account!.openTimeline(roomId);
  }

  Future<ChatTimeline> openAgain() async {
    await account!.close();
    account = await storage.openAccount(httpClient: server);
    return account!.openTimeline(roomId);
  }

  /// What the server got of one kind, oldest first.
  List<Map<String, Object?>> sent(String kind) => [
    for (final call in server.calls)
      if (call.path.contains('/send/$_old.$kind/')) call.body,
  ];
  List<List<Object?>> votes() => [
    for (final vote in sent('response'))
      (vote['$_old.response']! as Map)['answers'] as List<Object?>,
  ];

  Message shown(ChatTimeline timeline, [Object? id]) =>
      timeline.state.messages.firstWhere(
        (m) => m.content is PollContent && (id == null || m.id == id),
      );
  PollContent poll(ChatTimeline timeline, [Object? id]) =>
      shown(timeline, id).content as PollContent;
  PollTally tally(ChatTimeline timeline, [Object? id]) =>
      poll(timeline, id).tally!;

  /// The server has no newer vote than one for [optionIds]: every other one that
  /// came after it was deleted there.
  void expectNoneBut(List<String> optionIds) {
    final ways = [
      for (final call in server.calls)
        if (call.path.contains('/redact/'))
          'deleted'
        else if (call.path.contains('/send/$_old.response/'))
          (call.body['$_old.response']! as Map)['answers'],
    ];
    final newest = ways.lastOrNull;
    expect(newest, anyOf(isNull, 'deleted', optionIds), reason: '$ways');
  }

  /// Waits longer than a choice stays open.
  Future<void> pause([int milliseconds = 1300]) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  group('a vote', () {
    test('shows at once and leaves once, however often it changes', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([
        start,
        _vote(id, ['b']),
      ]);
      final polls = timeline.polls;
      expect(timeline.state.canVote(shown(timeline)), isTrue);
      final first = polls.vote(id, {'a'});
      expect(tally(timeline).ownOptionIds, {'a'});
      expect(tally(timeline).isOwnSending, isTrue);
      expect(tally(timeline).countOf('a'), 1);
      final others = [
        polls.vote(id, {'b'}),
        polls.vote(id, {'c'}),
        polls.vote(id, {}),
        polls.vote(id, {'b'}),
      ];
      expect(tally(timeline).voters, {
        'b': [carol, userId],
      });
      expect(votes(), isEmpty);
      await Future.wait([first, ...others]);
      await timeline.shows((_) => !tally(timeline).isOwnSending);
      expect(votes(), [
        ['b'],
      ]);
      expect(sent('response').single['m.relates_to'], _about(id));
      expect(sent('response').single['m.mentions'], isEmpty);
      expect(shown(timeline).pending, isEmpty);
    });

    test('waits as long as somebody goes on choosing', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      final presses = <Future<void>>[];
      for (final answer in ['a', 'b', 'c', 'b']) {
        presses.add(timeline.polls.vote(id, {answer}));
        await pause(300);
        expect(votes(), isEmpty);
      }
      await Future.wait(presses);
      await timeline.shows((_) => !tally(timeline).isOwnSending);
      expect(votes(), [
        ['b'],
      ]);
    });

    test('that ends where it began sends nothing', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([
        start,
        _vote(id, ['a'], sender: userId),
      ]);
      final polls = timeline.polls;
      await Future.wait([
        polls.vote(id, {'b'}),
        polls.vote(id, {'a'}),
      ]);
      await pause(200);
      expect(votes(), isEmpty);
      expect(tally(timeline).ownOptionIds, {'a'});
      expect(tally(timeline).isOwnSending, isFalse);
    });

    test('is taken back by an empty one', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([
        start,
        _vote(id, ['a'], sender: userId),
      ]);
      await timeline.polls.vote(id, {});
      await timeline.shows((_) => !tally(timeline).isOwnSending);
      expect(tally(timeline).ownOptionIds, isEmpty);
      expect(votes(), [isEmpty]);
    });

    test('takes only what the poll allows, in its order', () async {
      final one = _poll();
      final two = _poll(most: 2);
      final ended = _poll();
      final timeline = await chat([one, two, ended, _end(ended['event_id'])]);
      final polls = timeline.polls;
      Matcher fails(AccountFailure failure) => failsWith(failure);
      for (final (start, chosen) in [
        (one, {'a', 'b'}),
        (one, {'x'}),
        (two, {'a', 'b', 'c'}),
        (ended, {'a'}),
      ]) {
        await expectLater(
          polls.vote('${start['event_id']}', chosen),
          fails(AccountFailure.refused),
        );
      }
      await expectLater(
        polls.vote(r'$nowhere', {'a'}),
        fails(AccountFailure.refused),
      );
      await polls.vote('${two['event_id']}', {'c', 'a'});
      await timeline.shows(
        (_) => !tally(timeline, two['event_id']).isOwnSending,
      );
      expect(votes(), [
        ['a', 'c'],
      ]);
    });

    test('while offline waits, survives a restart and leaves once', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      var timeline = await chat([start]);
      server.goOffline();
      await timeline.polls.vote(id, {'a'});
      await timeline.polls.vote(id, {'b'});
      expect(tally(timeline).isOwnSending, isTrue);
      expect(shown(timeline).pending.map((c) => (c.kind, c.delivery)), [
        (ChangeKind.vote, Delivery.sending),
      ], reason: 'the vote before is taken back');
      timeline = await openAgain();
      expect(tally(timeline).ownOptionIds, {'b'});
      expect(tally(timeline).isOwnSending, isTrue);
      server.isOnline = true;
      await timeline.shows((_) => !tally(timeline).isOwnSending);
      expect(votes(), [
        ['b'],
      ]);
    });

    test(
      'that is still open is stored when the chat or the app closes',
      () async {
        final start = _poll();
        final id = '${start['event_id']}';
        var timeline = await chat([start]);
        server.goOffline();
        final open = timeline.polls.vote(id, {'a'});
        await timeline.close();
        await open;
        timeline = await account!.openTimeline(roomId);
        expect(tally(timeline).ownOptionIds, {'a'});
        final last = timeline.polls.vote(id, {'c'});
        timeline = await openAgain();
        await last;
        expect(tally(timeline).ownOptionIds, {'c'});
        expect(shown(timeline).pending, hasLength(1));
      },
    );

    test('outlasts the end of the program right after the press', () async {
      final start = _poll(most: 2);
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      final presses = [
        timeline.polls.vote(id, {'a'}),
        timeline.polls.vote(id, {'a', 'c'}),
      ];
      // The queue has something else to do meanwhile.
      await timeline.pin(id);
      await pause(200);
      expect(votes(), isEmpty);
      final killed = storage.snapshot();
      // The first one goes on, and its events count for nothing here.
      await Future.wait(presses);
      await timeline.shows((_) => !tally(timeline).isOwnSending);
      final [before] = server.calls
          .where((c) => c.path.contains('/send/$_old.response/'))
          .toList();
      server.calls.clear();
      await account!.close();
      storage.delete();
      storage = killed;
      account = await storage.openAccount(httpClient: server);
      final again = await account!.openTimeline(roomId);
      await again.shows(
        (_) =>
            tally(again).ownOptionIds.length == 2 && !tally(again).isOwnSending,
      );
      final [after] = server.calls
          .where((c) => c.path.contains('/send/$_old.response/'))
          .toList();
      expect(after.body, before.body);
      // A server that had it already takes it for the same.
      expect(after.path, before.path);
      // And not once more with the next start.
      final once = await openAgain();
      await pause(200);
      expect(tally(once).ownOptionIds, {'a', 'c'});
      expect(votes(), hasLength(1));
    });

    test('that was stored leaves nothing for the next start', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      server.goOffline();
      await timeline.polls.vote(id, {'a'});
      await timeline.polls.vote(id, {'b'});
      await account!.close();
      expect(
        await storage.inspect('matrix_work', (db) => db.query('actions')),
        isEmpty,
      );
      account = null;
    });

    test('that was stored right before the end is sent once', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      server.goOffline();
      await timeline.polls.vote(id, {'a'});
      final event = shown(timeline).pending.single.id;
      await account!.close();
      // The program ended before its note was taken back.
      await storage.inspect(
        'matrix_work',
        (db) => db.insert('actions', {
          'id': event,
          'chat_id': roomId,
          'kind': 'vote',
          'target': id,
          'value': '["a"]',
          'has_failed': 0,
        }),
      );
      server.isOnline = true;
      server.calls.clear();
      account = await storage.openAccount(httpClient: server);
      final again = await account!.openTimeline(roomId);
      await again.shows((_) => !tally(again).isOwnSending);
      await pause(300);
      expect(votes(), [
        ['a'],
      ]);
      expect(
        await storage.inspect('matrix_work', (db) => db.query('actions')),
        isEmpty,
      );
    });

    test('leaves also when a gap has taken the poll away', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      final vote = timeline.polls.vote(id, {'b'});
      server.pushRoom(
        timeline: [_at(text('much later', sender: bob), 500)],
        gapFrom: 'gap',
      );
      await timeline.shows((s) => s.messages.every((m) => m.id != id));
      await vote;
      await pause(300);
      expect(votes(), [
        ['b'],
      ]);
    });

    test('changed back while the last one is being stored counts', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([
        start,
        _vote(id, ['a'], sender: userId),
      ]);
      // As if a long sync was being written.
      final written = Completer<void>();
      final client = account!.sdkClient! as MatrixClient;
      final writing = client.store.transaction(() => written.future);
      final presses = [
        timeline.polls.vote(id, {'b'}),
      ];
      await pause();
      presses.add(timeline.polls.vote(id, {'a'}));
      await pause();
      written.complete();
      await writing;
      await Future.wait(presses);
      await pause(500);
      expect(tally(timeline).ownOptionIds, {'a'});
      expectNoneBut(['a']);
    });

    test('changed back while the last one is on its way counts', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([
        start,
        _vote(id, ['a'], sender: userId),
      ]);
      final path = '/rooms/${Uri.encodeComponent(roomId)}/send/$_old.response';
      final arrived = Completer<void>();
      final answers = Completer<void>();
      server.overrides[path] = (_) async {
        arrived.complete();
        server.overrides.remove(path);
        await answers.future;
        return null;
      };
      await timeline.polls.vote(id, {'b'});
      await arrived.future;
      await timeline.polls.vote(id, {'a'});
      expect(tally(timeline).ownOptionIds, {'a'});
      answers.complete();
      await pause(500);
      expect(tally(timeline).ownOptionIds, {'a'});
      expectNoneBut(['a']);
    });

    test('for words that are gone meanwhile is not sent', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      final vote = timeline.polls.vote(id, {'a'});
      final other = pollContentFor(
        NewPoll(question: 'Dinner?', options: ['Soup', 'Bread']),
      );
      server.pushRoom(
        timeline: [
          _at(
            event('$_old.start', {
              ...other,
              'm.new_content': other,
              'm.relates_to': {'rel_type': 'm.replace', 'event_id': id},
            }, sender: bob),
            5,
          ),
        ],
      );
      await expectLater(vote, failsWith(AccountFailure.refused));
      expect(poll(timeline).question, 'Dinner?');
      expect(tally(timeline).ownOptionIds, isEmpty);
      expect(tally(timeline).ownProblem, isNull);
      expect(votes(), isEmpty);
    });

    test(
      'is offered again if an identity changes and the chat closes',
      () async {
        void setIdentity(String key) => server.overrides['/keys/query'] = (_) =>
            (
              200,
              {
                'device_keys': {bob: <String, Object?>{}},
                'master_keys': {
                  bob: {
                    'user_id': bob,
                    'usage': ['master'],
                    'keys': {'ed25519:$key': key},
                  },
                },
              },
            );
        setIdentity('A' * 43);
        final start = _poll();
        final id = '${start['event_id']}';
        var timeline = await chat([start], state: [encryption()]);
        await timeline.shows(
          (s) => s.issues.any((i) => i.problem == RecipientProblem.noKeys),
        );
        final vote = timeline.polls.vote(id, {'a'});
        setIdentity('B' * 42 + 'A');
        server.push({
          'device_lists': {
            'changed': [bob],
          },
        });
        await timeline.shows(
          (s) => s.issues.any(
            (i) => i.problem == RecipientProblem.identityChanged,
          ),
        );
        await timeline.close();
        await vote.onError((_, _) {});
        timeline = await account!.openTimeline(roomId);
        await timeline.shows((_) => shown(timeline).pending.isNotEmpty);
        final change = shown(timeline).pending.single;
        expect(change.kind, ChangeKind.vote);
        await timeline.shows(
          (_) => shown(timeline).pending.single.delivery == Delivery.failed,
        );
        expect(server.calls.where((c) => c.path.contains('/send/')), isEmpty);
      },
    );

    test('that is refused can be sent again or dropped', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      final path = '/rooms/${Uri.encodeComponent(roomId)}/send/$_old.response';
      server.overrides[path] = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      await timeline.polls.vote(id, {'a'});
      Future<String> failed() async {
        await timeline.shows(
          (_) => shown(timeline).pending.any(
            (c) => c.kind == ChangeKind.vote && c.delivery == Delivery.failed,
          ),
        );
        expect(tally(timeline).ownOptionIds, isEmpty);
        expect(tally(timeline).isOwnSending, isFalse);
        return shown(timeline).pending.single.id;
      }

      final first = await failed();
      server.overrides.remove(path);
      await timeline.retry(first);
      await timeline.shows(
        (_) =>
            tally(timeline).ownOptionIds.contains('a') &&
            !tally(timeline).isOwnSending,
      );
      expect(shown(timeline).pending, isEmpty);

      server.overrides[path] = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      await timeline.polls.vote(id, {'b'});
      await timeline.shows((_) => shown(timeline).pending.isNotEmpty);
      await timeline.shows(
        (_) => shown(timeline).pending.single.delivery == Delivery.failed,
      );
      // The vote before goes on counting.
      expect(tally(timeline).ownOptionIds, {'a'});
      await timeline.cancel(shown(timeline).pending.single.id);
      expect(shown(timeline).pending, isEmpty);

      await timeline.polls.vote(id, {'c'});
      await timeline.shows((_) => shown(timeline).pending.isNotEmpty);
      await timeline.shows(
        (_) => shown(timeline).pending.single.delivery == Delivery.failed,
      );
      // Another choice takes its place, also on the screen.
      server.overrides.remove(path);
      final next = timeline.polls.vote(id, {'b'});
      expect(shown(timeline).pending, isEmpty);
      await next;
      await timeline.shows((_) => !tally(timeline).isOwnSending);
      expect(shown(timeline).pending, isEmpty);
      expect(tally(timeline).ownOptionIds, {'b'});
    });

    test('for a poll that waits goes out after it', () async {
      final timeline = await chat([]);
      server.goOffline();
      await timeline.sendNew(_lunch);
      await timeline.shows((s) => s.messages.isNotEmpty);
      final early = shown(timeline).id;
      final option = poll(timeline).options.first.id;
      await timeline.polls.vote(early, {option});
      expect(tally(timeline).ownOptionIds, {option});
      server.isOnline = true;
      await timeline.shows(
        (_) =>
            shown(timeline).delivery == Delivery.sent &&
            !tally(timeline).isOwnSending,
      );
      final id = shown(timeline).id;
      expect(id, isNot(early));
      expect(sent('response').single['m.relates_to'], _about(id));
      expect(tally(timeline).ownOptionIds, {option});
    });

    test('that comes too late says so', () async {
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      server.goOffline();
      await timeline.polls.vote(id, {'a'});
      server.isOnline = true;
      server.pushRoom(timeline: [_end(id)]);
      await timeline.shows((_) => tally(timeline).isEnded);
      expect(tally(timeline).ownProblem, OwnVoteProblem.late);
      expect(tally(timeline).voterCount, 0);
      expect(timeline.state.canVote(shown(timeline)), isFalse);
      await timeline.shows((_) => shown(timeline).pending.isEmpty);
      expect(tally(timeline).ownProblem, OwnVoteProblem.late);
    });

    test('needs the right to vote, not the one to write', () async {
      Map<String, Object?> powers(Map<String, int> events) => event(
        'm.room.power_levels',
        {
          'users': {bob: 100, userId: 0},
          'events_default': 50,
          'events': events,
        },
        stateKey: '',
        sender: bob,
      );
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start], state: [powers({})]);
      final rights = timeline.state.rights;
      expect(
        (rights.canStartPoll, rights.canVote, rights.canEndPoll),
        (false, false, false),
      );
      await expectLater(
        timeline.polls.vote(id, {'a'}),
        failsWith(AccountFailure.refused),
      );
      await expectLater(
        timeline.sendNew(_lunch),
        failsWith(AccountFailure.refused),
      );
      server.pushRoom(
        timeline: [
          powers({'$_old.response': 0}),
        ],
      );
      await timeline.shows((s) => s.rights.canVote);
      expect(timeline.state.rights.canSend, isFalse);
      expect(timeline.state.rights.canStartPoll, isFalse);
      await timeline.polls.vote(id, {'a'});
      await timeline.shows((_) => !tally(timeline).isOwnSending);
      expect(votes(), [
        ['a'],
      ]);
    });
  });

  group('a new poll', () {
    test('says what Element says', () async {
      final timeline = await chat([]);
      await timeline.sendNew(
        NewPoll(
          question: ' Lunch \n today? ',
          options: ['Soup', '', 'Bread \u202E'],
          most: null,
          results: PollResults.hidden,
        ),
      );
      await timeline.shows(
        (_) => timeline.state.messages.firstOrNull?.delivery == Delivery.sent,
      );
      final content = sent('start').single;
      final answers = (content['$_old.start']! as Map)['answers'] as List;
      final ids = [for (final a in answers) (a as Map)['id'] as String];
      expect(ids.toSet(), hasLength(2));
      expect(content, {
        'm.mentions': <String, Object?>{},
        _text: 'Lunch today?\n1. Soup\n2. Bread',
        '$_old.start': {
          'question': {_text: 'Lunch today?'},
          'kind': '$_old.undisclosed',
          'max_selections': 2,
          'answers': [
            {'id': ids[0], _text: 'Soup'},
            {'id': ids[1], _text: 'Bread'},
          ],
        },
      });
      final read = pollIn(content)!;
      expect(read.question, 'Lunch today?');
      expect(read.choices, 2);
      expect(read.results, PollResults.hidden);
      expect(poll(timeline).options, read.options);
    });

    test('with a link says that nobody shall fetch a preview', () async {
      final timeline = await chat([]);
      await timeline.sendNew(
        NewPoll(
          question: 'Which hut?',
          options: ['https://huts.example.test/one', 'The other'],
        ),
      );
      await timeline.shows(
        (_) => timeline.state.messages.firstOrNull?.delivery == Delivery.sent,
      );
      await timeline.polls.edit(
        shown(timeline).id,
        NewPoll(question: 'Which hut?', options: ['huts.example.test', 'None']),
      );
      while (sent('start').length < 2) {
        await pause(20);
      }
      for (final content in [
        sent('start').first,
        sent('start').last['m.new_content']! as Map,
      ]) {
        expect(content['m.url_previews'], isEmpty);
        expect(content['com.beeper.linkpreviews'], isEmpty);
      }
    });

    test('is refused as long as something is wrong with it', () async {
      final timeline = await chat([]);
      for (final odd in [
        NewPoll(question: '', options: ['a', 'b']),
        NewPoll(question: 'q', options: ['a']),
        NewPoll(question: 'q', options: ['a', ' a ']),
        NewPoll(question: 'q', options: [for (var i = 0; i < 21; i++) '$i']),
      ]) {
        await expectLater(
          timeline.sendNew(odd),
          failsWith(AccountFailure.refused),
        );
      }
      expect(sent('start'), isEmpty);
    });

    test('needs a right of its own', () async {
      final timeline = await chat(
        [],
        state: [
          event(
            'm.room.power_levels',
            {
              'users': {bob: 100, userId: 0},
              'events': {'$_old.start': 50},
            },
            stateKey: '',
            sender: bob,
          ),
        ],
      );
      expect(timeline.state.rights.canSend, isTrue);
      expect(timeline.state.rights.canStartPoll, isFalse);
      await expectLater(
        timeline.sendNew(_lunch),
        failsWith(AccountFailure.refused),
      );
      expect(sent('start'), isEmpty);
    });

    test('goes to its thread', () async {
      final root = text('Trip', sender: bob);
      final timeline = await chat([root]);
      await timeline.sendNew(
        _lunch,
        target: SendTarget(threadId: '${root['event_id']}'),
      );
      await timeline.shows(
        (_) => timeline.state.messages.first.delivery == Delivery.sent,
      );
      expect(shown(timeline).threadId, root['event_id']);
      expect(
        (sent('start').single['m.relates_to']! as Map)['rel_type'],
        'm.thread',
      );
    });
  });

  group('an end', () {
    test('of the author closes the poll once the server has it', () async {
      final start = _poll(sender: userId);
      final id = '${start['event_id']}';
      final timeline = await chat([
        start,
        _vote(id, ['a']),
      ]);
      server.goOffline();
      await timeline.polls.end(id);
      expect(
        (tally(timeline).isEnding, tally(timeline).isEnded),
        (true, false),
      );
      expect(timeline.state.canVote(shown(timeline)), isFalse);
      expect(timeline.state.canEndPoll(shown(timeline)), isFalse);
      final line = timeline.state.messages.first;
      expect(line.delivery, Delivery.sending);
      expect(line.content, isA<PollEndedContent>());
      server.isOnline = true;
      await timeline.shows((_) => tally(timeline).isEnded);
      expect(tally(timeline).isEnding, isFalse);
      final content = sent('end').single;
      expect(content['m.relates_to'], _about(id));
      expect(content['$_old.end'], isEmpty);
      expect(content['m.mentions'], isEmpty, reason: 'it calls nobody');
      expect(content[_text], isA<String>());
      await expectLater(
        timeline.polls.end(id),
        failsWith(AccountFailure.refused),
      );
    });

    test('takes the own open vote along, before itself', () async {
      final start = _poll(sender: userId);
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      final vote = timeline.polls.vote(id, {'b'});
      await timeline.polls.end(id);
      await vote;
      await timeline.shows((_) => tally(timeline).isEnded);
      expect(
        [
          for (final call in server.calls)
            if (call.path.contains('/send/$_old'))
              call.path.split('/send/$_old.').last.split('/').first,
        ],
        ['response', 'end'],
      );
      expect(tally(timeline).ownProblem, isNull);
      expect(tally(timeline).ownOptionIds, {'b'});
    });

    test('that was refused leaves the poll open and can be repeated', () async {
      final start = _poll(sender: userId);
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      final path = '/rooms/${Uri.encodeComponent(roomId)}/send/$_old.end';
      server.overrides[path] = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      await timeline.polls.end(id);
      await timeline.shows((s) => s.messages.first.delivery == Delivery.failed);
      expect(tally(timeline).isEnding, isFalse);
      expect(timeline.state.canVote(shown(timeline)), isTrue);
      expect(shown(timeline).pending, isEmpty);
      server.overrides.remove(path);
      await timeline.polls.end(id);
      await timeline.shows((_) => tally(timeline).isEnded);
      expect(
        timeline.state.messages.where((m) => m.content is PollEndedContent),
        hasLength(1),
      );
    });

    test('is for the author and for who may delete', () async {
      Map<String, Object?> powers(int own) => event(
        'm.room.power_levels',
        {
          'users': {bob: 100, userId: own},
          'redact': 50,
        },
        stateKey: '',
        sender: bob,
      );
      final start = _poll();
      final id = '${start['event_id']}';
      final timeline = await chat([start], state: [powers(0)]);
      expect(timeline.state.canEndPoll(shown(timeline)), isFalse);
      await expectLater(
        timeline.polls.end(id),
        failsWith(AccountFailure.refused),
      );
      server.pushRoom(timeline: [powers(50)]);
      await timeline.shows((_) => timeline.state.canEndPoll(shown(timeline)));
      await timeline.polls.end(id);
      await timeline.shows((_) => tally(timeline).isEnded);
    });

    test('reads nothing that stands above it', () async {
      final start = _poll(sender: userId);
      final timeline = await chat([
        start,
        for (var i = 0; i < 3; i++) _at(text('news $i', sender: bob), 20 + i),
      ]);
      expect(timeline.state.unreadOf[null], 3);
      await timeline.polls.end('${start['event_id']}');
      await timeline.shows((_) => tally(timeline).isEnded);
      expect(timeline.state.unreadOf[null], 3);
    });
  });

  group('a change', () {
    final other = NewPoll(
      question: 'Lunch?',
      options: ['Soup', 'Salad', 'Nothing'],
    );

    test('keeps the IDs of what stays and gives new ones', () async {
      final start = _poll(sender: userId);
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      expect(timeline.state.canChangePoll(shown(timeline)), isTrue);
      expect(timeline.polls.changeBarrier(id), isNull);
      await timeline.polls.edit(id, other);
      await timeline.shows((_) => poll(timeline).options[1].text == 'Salad');
      final ids = [for (final o in poll(timeline).options) o.id];
      expect((ids.first, ids.last), ('a', 'c'));
      expect(ids[1], isNot('b'));
      final content = sent('start').single;
      expect(content['m.relates_to'], {
        'rel_type': 'm.replace',
        'event_id': id,
      });

      // With another question a yes is another yes.
      await timeline.polls.edit(
        id,
        NewPoll(question: 'Dinner?', options: other.options),
      );
      await timeline.shows((_) => poll(timeline).question == 'Dinner?');
      expect(
        {for (final o in poll(timeline).options) o.id}.intersection({...ids}),
        isEmpty,
      );
      expect(timeline.versionsOf(id), hasLength(3));
    });

    test('shows at once while offline, and the last one leaves', () async {
      final start = _poll(sender: userId);
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      server.goOffline();
      await timeline.polls.edit(id, other);
      expect(poll(timeline).options[1].text, 'Salad');
      expect(shown(timeline).pending.single.kind, ChangeKind.edit);
      expect(shown(timeline).pending.single.text, 'Lunch?');
      final last = NewPoll(question: 'Dinner?', options: ['Yes', 'No']);
      await timeline.polls.edit(id, last);
      expect(poll(timeline).question, 'Dinner?');
      expect(shown(timeline).edit!.hidesNewer, isFalse);
      server.isOnline = true;
      await timeline.shows((_) => shown(timeline).pending.isEmpty);
      expect(sent('start'), hasLength(1));
      expect(poll(timeline).question, 'Dinner?');
    });

    test('that changes nothing sends nothing', () async {
      final start = _poll(sender: userId);
      final timeline = await chat([start]);
      await timeline.polls.edit(
        '${start['event_id']}',
        NewPoll(question: 'Lunch?', options: ['Soup', 'Bread', 'Nothing']),
      );
      await pause(200);
      expect(sent('start'), isEmpty);
    });

    for (final (what, more, barrier) in [
      (
        'a vote',
        (Object? id) => [
          _vote(id, ['a']),
        ],
        PollBarrier.voted,
      ),
      ('an end', (Object? id) => [_end(id, sender: userId)], PollBarrier.ended),
    ]) {
      for (final kind in ['disclosed', 'undisclosed']) {
        test('is refused after $what, $kind', () async {
          final start = _poll(sender: userId, kind: kind);
          final id = '${start['event_id']}';
          final timeline = await chat([start, ...more(id)]);
          expect(timeline.polls.changeBarrier(id), barrier);
          await expectLater(
            timeline.polls.edit(id, other),
            failsWith(AccountFailure.refused),
          );
          expect(sent('start'), isEmpty);
        });
      }
    }

    test('is refused after the own vote, also one that waits', () async {
      final start = _poll(sender: userId);
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      server.goOffline();
      final vote = timeline.polls.vote(id, {'a'});
      expect(timeline.polls.changeBarrier(id), PollBarrier.voted);
      await vote;
      expect(timeline.polls.changeBarrier(id), PollBarrier.voted);
    });

    test('is refused after a vote that no sync has brought', () async {
      final start = _poll(sender: userId);
      final id = '${start['event_id']}';
      final timeline = await chat([start]);
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/messages'] =
          (_) => (
            200,
            {
              'start': 'gap',
              'end': 'older',
              'chunk': [
                _vote(id, ['a']),
                start,
              ],
            },
          );
      server.pushRoom(
        timeline: [text('later', sender: bob)],
        gapFrom: 'gap',
      );
      await timeline.shows(
        (s) => s.messages.length == 1 && s.messages.first.id != id,
      );
      while (!timeline.state.messages.any((m) => m.id == id)) {
        await timeline.loadOlder();
      }
      expect(timeline.polls.changeBarrier(id), PollBarrier.voted);
      expect(timeline.polls.changeBarrier(r'$nowhere'), PollBarrier.unknown);
    });

    test('of a poll that was refused takes its place', () async {
      final timeline = await chat([]);
      final path = '/rooms/${Uri.encodeComponent(roomId)}/send/$_old.start';
      server.overrides[path] = (_) => (403, {'errcode': 'M_FORBIDDEN'});
      await timeline.sendNew(_lunch);
      await timeline.shows(
        (s) => s.messages.firstOrNull?.delivery == Delivery.failed,
      );
      final id = shown(timeline).id;
      expect(timeline.state.canVote(shown(timeline)), isFalse);
      expect(timeline.state.canChangePoll(shown(timeline)), isTrue);
      server.overrides.remove(path);
      server.calls.clear();
      await timeline.polls.edit(id, other);
      await timeline.shows((s) => s.messages.first.delivery == Delivery.sent);
      expect(poll(timeline).options.map((o) => o.text), other.options);
      expect(sent('start').single, isNot(contains('m.new_content')));
    });

    test('of others is refused', () async {
      final start = _poll();
      final timeline = await chat([start]);
      expect(timeline.state.canChangePoll(shown(timeline)), isFalse);
      await expectLater(
        timeline.polls.edit('${start['event_id']}', other),
        failsWith(AccountFailure.refused),
      );
    });
  });

  test('the names of those who voted are read, also of who left', () async {
    final start = _poll();
    final id = '${start['event_id']}';
    final timeline = await chat(
      [
        start,
        _vote(id, ['a']),
        _vote(id, ['b'], sender: '@gone:example.test'),
        _vote(id, ['b'], sender: '@dora:example.test'),
      ],
      state: [
        {
          ...member('@dora:example.test', name: 'Dora'),
          'content': {'membership': 'leave', 'displayname': 'Dora'},
        },
      ],
    );
    final voters = await timeline.polls.votersOf(id);
    expect(voters.map((id, p) => MapEntry(id, p.name)), {
      carol: 'Carol',
      '@gone:example.test': 'gone',
      '@dora:example.test': 'Dora',
    });
  });
}
