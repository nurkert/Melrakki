// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

const _start = 'org.matrix.msc3381.poll.start';
const _end = 'org.matrix.msc3381.poll.end';
const _response = 'org.matrix.msc3381.poll.response';
const _text = 'org.matrix.msc1767.text';
const _live = 'org.matrix.msc3672.beacon_info';
const _location = 'org.matrix.msc3488.location';

Map<String, Object?> _answer(Object? id, Object? text) => {
  'id': id,
  _text: text,
};

Map<String, Object?> _poll({
  Object? question = const {_text: 'Lunch?'},
  Object? answers = const [
    {'id': 'a', _text: 'Soup'},
    {'id': 'b', _text: 'Bread'},
  ],
  Object? most,
  Object? kind,
}) => {
  _text: 'a text for older apps',
  _start: {
    'question': question,
    'answers': answers,
    'max_selections': ?most,
    'kind': ?kind,
  },
};

Map<String, Object?> _about(Object? id) => {
  'rel_type': 'm.reference',
  'event_id': id,
};

Map<String, Object?> _endOf(Object? id, {String sender = bob}) => event(_end, {
  'm.relates_to': _about(id),
  _end: <String, Object?>{},
  _text: 'The poll has ended. Top answer: Soup',
}, sender: sender);

Map<String, Object?> _place(
  Object? uri, {
  Object? newer,
  Object? description,
  Object? asset,
  Object? time,
}) => {
  'msgtype': 'm.location',
  'body': 'Location geo:12.34560,-98.76540',
  'geo_uri': ?uri,
  if (newer != null || description != null)
    _location: {'uri': ?newer, 'description': ?description},
  if (asset != null) 'org.matrix.msc3488.asset': {'type': asset},
  'org.matrix.msc3488.ts': ?time,
};

const _uri = 'geo:12.3456,-98.7654';
const _point = GeoPoint(12.3456, -98.7654);
final _turned = '\u202Eabc\u0000 \n d';

/// What the author wrote, without the votes.
MessageContent _written(MessageContent content) =>
    content is PollContent ? content.withVotes(null) : content;

void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;
  final heard = <AccountNews>[];

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    heard.clear();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open() async {
    final opened = account = await storage.openAccount(httpClient: server);
    // Ends with the account.
    unawaited(opened.news.forEach(heard.add));
    return opened;
  }

  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
  }) async {
    final account = await open();
    await account.signInTo(server);
    await account.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        member(carol, name: 'Carol'),
        ...state,
      ],
    );
    return account.openTimeline(roomId);
  }

  Message find(ChatTimeline timeline, Object? id) =>
      timeline.state.messages.firstWhere((m) => m.id == id);

  Future<Chat> listed(bool Function(Chat chat) test) async => (await until(
    account!.chatUpdates,
    () => account!.chats,
    (chats) => chats.isNotEmpty && test(chats.single),
  )).single;

  test('what others send is read as it is meant', () async {
    final sent = <(Map<String, Object?>, MessageContent)>[
      (
        event(
          _start,
          _poll(most: 2, kind: 'org.matrix.msc3381.poll.disclosed'),
          sender: bob,
        ),
        PollContent(
          question: 'Lunch?',
          options: const [PollOption('a', 'Soup'), PollOption('b', 'Bread')],
          maxChoices: 2,
          results: PollResults.visible,
        ),
      ),
      // The names that a later version of rooms brings.
      (
        event('m.poll.start', {
          'm.poll': {
            'question': {
              'm.text': [
                {'mimetype': 'text/html', 'body': '<b>Lunch?</b>'},
                {'body': 'Lunch?'},
              ],
            },
            'answers': [
              {
                'm.id': 'a',
                'm.text': [
                  {'mimetype': 'text/plain', 'body': 'Soup'},
                ],
              },
            ],
            'kind': 'm.undisclosed',
          },
        }, sender: bob),
        PollContent(
          question: 'Lunch?',
          options: const [PollOption('a', 'Soup')],
        ),
      ),
      (
        event('m.sticker', {
          'body': 'A waving fox',
          'url': 'mxc://example.test/fox',
          'info': {'mimetype': 'image/webp', 'w': 256, 'h': 200},
        }, sender: bob),
        StickerContent(
          name: 'A waving fox',
          picture: AttachmentContent(
            kind: AttachmentKind.picture,
            name: 'A waving fox',
            type: 'image/webp',
            width: 256,
            height: 200,
            hasPreview: true,
          ),
        ),
      ),
      (
        event('m.room.message', _place(_uri, asset: 'm.self'), sender: bob),
        const PlaceContent(point: _point, isOwnPlace: true),
      ),
      (
        event(
          'm.room.message',
          _place(
            'geo:1,1',
            newer: '$_uri;u=20',
            description: 'The old pier',
            asset: 'm.pin',
            time: 1798000000000,
          ),
          sender: bob,
        ),
        PlaceContent(
          point: const GeoPoint(12.3456, -98.7654, accuracy: 20),
          description: 'The old pier',
          time: DateTime.fromMillisecondsSinceEpoch(1798000000000, isUtc: true),
        ),
      ),
      (
        event(_live, {'live': true}, sender: bob, stateKey: bob),
        const LivePlaceContent(),
      ),
    ];
    final timeline = await chat([for (final (event, _) in sent) event]);
    for (final (event, content) in sent) {
      expect(_written(find(timeline, event['event_id']).content), content);
    }
    expect(timeline.state.messages, hasLength(sent.length));
    for (final message in timeline.state.messages) {
      expect(timeline.state.canEdit(message), isFalse);
      expect(message.protection, Protection.none);
    }
  });

  test('what is hostile is cleaned or not shown', () async {
    const nothing = UnsupportedContent();
    final many = [
      for (var i = 0; i < 10000; i++) _answer('$i', 'Answer number $i'),
    ];
    // What has to come out: a content, or what is wrong with it.
    final cases = <String, (String, Map<String, Object?>, Object)>{
      'poll: empty': (_start, {}, nothing),
      'poll: a text': (_start, {_start: 'Lunch?'}, nothing),
      'poll: a list': (_start, {_start: <Object?>[]}, nothing),
      'poll: no question': (_start, _poll(question: null), nothing),
      'poll: a bare question': (_start, _poll(question: 'Lunch?'), nothing),
      'poll: a number': (_start, _poll(question: {_text: 5}), nothing),
      'poll: an invisible question': (
        _start,
        _poll(question: {_text: '\u200B\u2800 \n'}),
        nothing,
      ),
      'poll: broken forms': (
        _start,
        _poll(
          question: {
            'm.text': [
              5,
              null,
              {'body': 7},
              {'mimetype': 'text/html', 'body': '<b>x</b>'},
            ],
          },
        ),
        nothing,
      ),
      'poll: no answers': (_start, _poll(answers: null), nothing),
      'poll: a map of answers': (_start, _poll(answers: {'a': 1}), nothing),
      'poll: no answer': (_start, _poll(answers: <Object?>[]), nothing),
      'poll: IDs that are none': (
        _start,
        _poll(
          answers: [
            _answer(1, 'one'),
            _answer(null, 'two'),
            _answer('', 'three'),
            _answer('x' * 256, 'four'),
            'five',
            null,
          ],
        ),
        nothing,
      ),
      'poll: answers without a text': (
        _start,
        _poll(
          answers: [_answer('a', ''), _answer('b', 5), _answer('c', '\u202E')],
        ),
        nothing,
      ),
      'poll: ten thousand answers': (
        _start,
        _poll(answers: many),
        isA<PollContent>()
            .having((p) => p.options, 'options', hasLength(20))
            .having((p) => p.options.last.id, 'the last', '19'),
      ),
      'poll: equal IDs': (
        _start,
        _poll(
          answers: [_answer('a', 'first'), _answer('a', 'second')],
          most: 2,
        ),
        PollContent(
          question: 'Lunch?',
          options: const [PollOption('a', 'first')],
          // Votes are cut where every other app cuts them.
          maxChoices: 2,
        ),
      ),
      for (final (most, choices) in [
        (0, 1),
        (-1, 1),
        (1e300, 20),
        (1.9, 1),
        ('2', 1),
        (<Object?>[], 1),
      ])
        'poll: $most choices': (
          _start,
          _poll(most: most),
          isA<PollContent>().having((p) => p.maxChoices, 'choices', choices),
        ),
      'poll: an unknown kind': (
        _start,
        _poll(kind: {'a': 1}),
        isA<PollContent>().having(
          (p) => p.results,
          'results',
          PollResults.hidden,
        ),
      ),
      'poll: a huge question': (
        _start,
        _poll(question: {_text: 'x' * 60000}),
        isA<PollContent>().having(
          (p) => p.question.length,
          'length',
          PollContent.longestText + 1,
        ),
      ),
      'poll: turned texts': (
        _start,
        _poll(question: {_text: _turned}, answers: [_answer('a', _turned)]),
        PollContent(
          question: 'abc d',
          options: const [PollOption('a', 'abc d')],
        ),
      ),
      'poll: half a character': (
        _start,
        _poll(question: {_text: 'a\uD800b'}),
        isA<PollContent>().having((p) => p.question, 'question', 'ab'),
      ),
      'end: of nothing': (_end, {_end: <String, Object?>{}}, nothing),
      'end: a number': (_end, {'m.relates_to': _about(5)}, nothing),
      'end: a list': (_end, {'m.relates_to': <Object?>[]}, nothing),
      'end: a huge ID': (
        _end,
        {'m.relates_to': _about('\$${'x' * 300}')},
        nothing,
      ),
      'end: another relation': (
        _end,
        {
          'm.relates_to': {'rel_type': 'm.thread', 'event_id': r'$x'},
        },
        nothing,
      ),
      'end: of an odd ID': (
        _end,
        {'m.relates_to': _about('not an ID')},
        const PollEndedContent(pollId: 'not an ID'),
      ),
      'sticker: empty': ('m.sticker', {}, nothing),
      'sticker: numbers': ('m.sticker', {'body': 5, 'url': 6}, nothing),
      'sticker: an invisible name': (
        'm.sticker',
        {'body': '\u200B', 'url': 'https://example.test/fox.png'},
        nothing,
      ),
      'sticker: a tracker': (
        'm.sticker',
        {'body': 'Fox', 'url': 'https://example.test/fox.png', 'info': 'x'},
        isA<StickerContent>()
            .having((s) => s.name, 'name', 'Fox')
            .having((s) => s.picture.hasPreview, 'preview', isFalse),
      ),
      'sticker: a turned name': (
        'm.sticker',
        {'body': _turned},
        isA<StickerContent>().having((s) => s.name, 'name', 'abc d'),
      ),
      'sticker: a huge name': (
        'm.sticker',
        {'body': 'x' * 60000},
        isA<StickerContent>().having((s) => s.name.length, 'length', 101),
      ),
      'sticker: no picture': (
        'm.sticker',
        {
          'body': 'Fox',
          'url': 'mxc://example.test/fox',
          'info': {'mimetype': 'video/lottie+json', 'w': -1, 'h': 1e300},
        },
        isA<StickerContent>()
            .having((s) => s.picture.kind, 'kind', AttachmentKind.file)
            .having((s) => s.picture.width, 'width', isNull),
      ),
      'place: nothing': ('m.room.message', _place(null), nothing),
      'place: a number': ('m.room.message', _place(5), nothing),
      'place: beyond the pole': ('m.room.message', _place('geo:91,0'), nothing),
      'place: on the moon': (
        'm.room.message',
        _place('geo:1,1;crs=moon'),
        nothing,
      ),
      'place: a page': (
        'm.room.message',
        _place('https://example.test/?q=1,1'),
        nothing,
      ),
      'place: only the older form is right': (
        'm.room.message',
        _place(_uri, newer: 'geo:NaN,NaN', asset: 'm.pin'),
        const PlaceContent(point: _point),
      ),
      'place: maps that are none': (
        'm.room.message',
        {
          ..._place(_uri),
          _location: 'x',
          'org.matrix.msc3488.asset': <Object?>[],
        },
        const PlaceContent(point: _point),
      ),
      // That somebody is there counts only if they say so.
      for (final asset in ['m.pin', 'M.SELF', 'm.self ', 5, true, null])
        'place: of the kind $asset': (
          'm.room.message',
          _place(_uri, asset: asset),
          const PlaceContent(point: _point),
        ),
      for (final accuracy in ['-1', '40000001', '1e9', 'NaN', '9' * 40, ''])
        'place: off by $accuracy': (
          'm.room.message',
          _place('$_uri;u=$accuracy'),
          const PlaceContent(point: _point),
        ),
      'place: an endless address': (
        'm.room.message',
        _place(_uri, newer: 'geo:${'1' * 60000}'),
        const PlaceContent(point: _point),
      ),
      'place: a turned name': (
        'm.room.message',
        _place(_uri, description: _turned),
        isA<PlaceContent>().having((p) => p.description, 'name', 'abc d'),
      ),
      'place: a huge name': (
        'm.room.message',
        _place(_uri, description: 'x' * 60000),
        isA<PlaceContent>().having((p) => p.description!.length, 'length', 201),
      ),
      for (final name in [
        'At geo:12,-98',
        '12.3456, -98.7654',
        '12,3456',
        'GEO:pier',
        5,
        '\u200B',
      ])
        'place: the name $name': (
          'm.room.message',
          _place(_uri, description: name),
          isA<PlaceContent>().having((p) => p.description, 'name', isNull),
        ),
      for (final time in [-1, 0, 1 << 62, '5', 1e18])
        'place: the time $time': (
          'm.room.message',
          _place(_uri, time: time),
          isA<PlaceContent>().having((p) => p.time, 'time', isNull),
        ),
    };
    expect(cases.length, greaterThan(40));
    final events = {
      for (final MapEntry(key: name, value: (type, content, _))
          in cases.entries)
        name: event(type, content, sender: bob),
    };
    final timeline = await chat([...events.values]);
    // Nothing hides anything else.
    while (timeline.state.hasOlder &&
        timeline.state.messages.length < cases.length) {
      await timeline.loadOlder();
    }
    expect(timeline.state.messages, hasLength(cases.length));
    for (final MapEntry(key: name, value: (_, _, wanted)) in cases.entries) {
      expect(
        _written(find(timeline, events[name]!['event_id']).content),
        identical(wanted, nothing) ? isA<UnsupportedContent>() : wanted,
        reason: name,
      );
    }
  });

  test('only the beginning of a live place is a line, and no news', () async {
    final timeline = await chat([text('before', sender: bob)]);
    final begins = event(_live, {'live': true}, sender: bob, stateKey: bob);
    server.pushRoom(
      timeline: [
        begins,
        event(_live, {'live': false}, sender: bob, stateKey: bob),
        event(_live, {'live': 'yes'}, sender: carol, stateKey: carol),
        event(_live, {'live': true}, sender: carol),
        event('org.matrix.msc3672.beacon', {
          'm.relates_to': _about(begins['event_id']),
          _location: {'uri': _uri},
        }, sender: bob),
        text('after', sender: bob),
      ],
    );
    await timeline.message('after');
    expect(timeline.state.messages.map((m) => m.content), [
      const TextContent('after'),
      isA<LivePlaceContent>(),
      const TextContent('before'),
    ]);
    server.push({
      'account_data': {
        'events': [
          {
            'type': 'm.ignored_user_list',
            'content': {
              'ignored_users': {bob: <String, Object?>{}},
            },
          },
        ],
      },
    });
    await timeline.shows((s) => s.messages.isEmpty);
  });

  group('the end of a poll', () {
    test('is confirmed only from who may end it', () async {
      final poll = event(_start, _poll(), sender: bob);
      final id = poll['event_id'];
      final byAuthor = _endOf(id);
      final byMember = _endOf(id, sender: carol);
      final timeline = await chat(
        [poll, byAuthor, byMember],
        state: [
          event('m.room.power_levels', {
            'users': {carol: 10},
          }, stateKey: ''),
        ],
      );
      PollEndedContent end(Map<String, Object?> event) =>
          find(timeline, event['event_id']).content as PollEndedContent;
      expect(
        end(byAuthor),
        PollEndedContent(pollId: '$id', question: 'Lunch?', isConfirmed: true),
      );
      expect(end(byMember).isConfirmed, isFalse);
      // Made a moderator, and back.
      for (final (level, may) in [(50, true), (10, false)]) {
        server.pushRoom(
          timeline: [
            event('m.room.power_levels', {
              'users': {carol: level},
            }, stateKey: ''),
          ],
        );
        await timeline.shows((_) => end(byMember).isConfirmed == may);
      }
      expect(end(byAuthor).isConfirmed, isTrue);
    });

    test('of something that is no poll is only a claim', () async {
      final words = text('no poll', sender: bob);
      final end = _endOf(words['event_id']);
      final self = _endOf(null);
      (self['content']! as Map)['m.relates_to'] = _about(self['event_id']);
      final timeline = await chat([words, end, self]);
      expect(
        find(timeline, end['event_id']).content,
        PollEndedContent(pollId: '${words['event_id']}'),
      );
      expect(
        find(timeline, self['event_id']).content,
        isA<UnsupportedContent>(),
      );
    });

    test('follows its poll: a new question, and its deletion', () async {
      final poll = event(_start, _poll(), sender: bob);
      final id = poll['event_id'];
      final timeline = await chat([poll]);
      server.pushRoom(
        timeline: [
          event(_start, {
            'm.new_content': _poll(question: {_text: 'Dinner?'}),
            'm.relates_to': {'rel_type': 'm.replace', 'event_id': id},
          }, sender: bob),
        ],
      );
      // Whether somebody had voted before is not known until it was asked.
      await timeline.shows((_) => find(timeline, id).edit != null);
      timeline.polls.loadVotes('$id');
      await timeline.shows(
        (_) => (find(timeline, id).content as PollContent).question != 'Lunch?',
      );
      final end = _endOf(id);
      server.pushRoom(timeline: [end]);
      PollEndedContent shown() =>
          find(timeline, end['event_id']).content as PollEndedContent;
      await timeline.shows(
        (s) => s.messages.any((m) => m.id == end['event_id']),
      );
      expect(shown().question, 'Dinner?');
      expect(find(timeline, id).edit, isNotNull);
      expect(timeline.versionsOf('$id'), hasLength(2));
      server.pushRoom(timeline: [redaction(id, sender: bob)]);
      await timeline.shows((_) => shown().question == null);
      expect(shown().isConfirmed, isFalse);
    });

    /// By Carol, who may not end the poll of Bob until she is a moderator.
    /// Then the poll is deleted. [of] is what the content is read from.
    Future<void> changes(
      ChatTimeline timeline,
      Object? poll,
      MessageContent? Function() of,
    ) async {
      // The question is known, so the poll itself is here.
      await timeline.shows(
        (_) => of() == PollEndedContent(pollId: '$poll', question: 'Lunch?'),
      );
      server.pushRoom(
        timeline: [
          event('m.room.power_levels', {
            'users': {carol: 50},
          }, stateKey: ''),
        ],
      );
      await timeline.shows(
        (_) =>
            of() ==
            PollEndedContent(
              pollId: '$poll',
              question: 'Lunch?',
              isConfirmed: true,
            ),
      );
      server.pushRoom(timeline: [redaction(poll, sender: bob)]);
      await timeline.shows((_) => of() == PollEndedContent(pollId: '$poll'));
    }

    MessageContent? quoteIn(ChatTimeline timeline, Object? answer) =>
        find(timeline, answer).replyTo?.message?.content;

    test('is followed by the quote in an answer to it', () async {
      final poll = event(_start, _poll(), sender: bob);
      final end = _endOf(poll['event_id'], sender: carol);
      final answer = reply(end['event_id'], 'a pity', sender: bob);
      final timeline = await chat([poll, end, answer]);
      await changes(
        timeline,
        poll['event_id'],
        () => quoteIn(timeline, answer['event_id']),
      );
    });

    test('is followed by a quote of one that is not here', () async {
      final poll = event(_start, _poll(), sender: bob);
      final end = _endOf(poll['event_id'], sender: carol);
      final answer = reply(end['event_id'], 'a pity', sender: bob);
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/event/'] =
          (call) => (
            200,
            call.path.endsWith(Uri.encodeComponent('${end['event_id']}'))
                ? end
                : poll,
          );
      final timeline = await chat([answer]);
      await changes(
        timeline,
        poll['event_id'],
        () => quoteIn(timeline, answer['event_id']),
      );
    });

    test('from the server does not end an encrypted poll', () async {
      await chat([text('begin', sender: bob)], state: [encryption()]);
      final device = FakeDevice(bob, 'BOBSPHONE');
      final session = device.shareSession(server);
      final poll = session.hide(_start, _poll(), sender: bob);
      final id = poll['event_id'];
      final clear = _endOf(id);
      final hidden = session.hide(
        _end,
        {_end: <String, Object?>{}},
        sender: bob,
        relation: _about(id),
      );
      server.pushRoom(timeline: [poll, clear, hidden]);
      final timeline = await account!.openTimeline(roomId);
      await timeline.shows((s) => s.messages.length == 4);
      bool isConfirmed(Map<String, Object?> event) =>
          (find(timeline, event['event_id']).content as PollEndedContent)
              .isConfirmed;
      expect(find(timeline, id).content, isA<PollContent>());
      expect(
        find(timeline, id).protection.index,
        greaterThan(Protection.none.index),
      );
      expect(isConfirmed(clear), isFalse);
      expect(isConfirmed(hidden), isTrue);
    });
  });

  test('an edit that makes something else of it does not count', () async {
    final poll = event(_start, _poll(), sender: bob);
    final place = event('m.room.message', _place(_uri), sender: bob);
    final words = text('words', sender: bob);
    final sticker = event('m.sticker', {'body': 'Fox'}, sender: bob);
    Map<String, Object?> change(
      Map<String, Object?> of,
      Map<String, Object?> content,
    ) => event('${of['type']}', {
      'm.new_content': content,
      'm.relates_to': {'rel_type': 'm.replace', 'event_id': of['event_id']},
    }, sender: bob);
    final moved = _place('geo:1.5,2.5', asset: 'm.pin');
    final right = event('m.room.message', _place(_uri), sender: bob);
    final timeline = await chat([
      poll,
      place,
      words,
      sticker,
      right,
      change(poll, {'body': 'words'}),
      change(place, {'msgtype': 'm.text', 'body': 'words'}),
      change(words, _place(_uri)),
      change(sticker, {'body': 'Wolf'}),
      change(right, moved),
    ]);
    for (final (event, content) in [
      (poll, isA<PollContent>()),
      (place, isA<PlaceContent>()),
      (words, const TextContent('words')),
      (sticker, isA<StickerContent>().having((s) => s.name, 'name', 'Fox')),
    ]) {
      final message = find(timeline, event['event_id']);
      expect(message.content, content);
      expect(message.edit!.hidesNewer, isTrue);
    }
    final message = find(timeline, right['event_id']);
    expect(message.content, const PlaceContent(point: GeoPoint(1.5, 2.5)));
    expect(message.edit!.hidesNewer, isFalse);
  });

  test('a live place that is not loaded can be deleted', () async {
    final place = event(_live, {'live': true}, sender: bob, stateKey: bob);
    final over = event(_live, {'live': false}, sender: carol, stateKey: carol);
    await chat(
      [place, over, for (var i = 0; i < 60; i++) text('later $i', sender: bob)],
      state: [
        event('m.room.power_levels', {
          'users': {userId: 50},
        }, stateKey: ''),
      ],
    );
    await account!.close();
    final timeline = await (await open()).openTimeline(roomId);
    final id = '${place['event_id']}';
    expect(timeline.state.messages.any((m) => m.id == id), isFalse);
    await timeline.delete(id);
    await until<Object?>(
      Stream<void>.periodic(const Duration(milliseconds: 20)),
      () => null,
      (_) => server.calls.any(
        (c) =>
            c.path.contains('/redact/') &&
            c.path.contains(Uri.encodeComponent(id)),
      ),
    );
    // Its end is no message.
    await expectLater(
      timeline.delete('${over['event_id']}'),
      failsWith(AccountFailure.refused),
    );
  });

  group('votes are no messages', () {
    test('also not one that nobody could open, once it is deleted', () async {
      await chat([text('begin', sender: bob)], state: [encryption()]);
      final device = FakeDevice(bob, 'BOBSPHONE');
      final session = device.shareSession(server);
      final locked = device.newSession();
      final poll = session.hide(_start, _poll(), sender: bob);
      final id = poll['event_id'];
      final votes = [
        for (var i = 0; i < 2; i++)
          locked.hide(
            _response,
            {
              _response: {
                'answers': ['a'],
              },
            },
            sender: carol,
            relation: _about(id),
          ),
      ];
      var timeline = await account!.openTimeline(roomId);
      server.pushRoom(timeline: [poll, ...votes], unread: 3);
      await timeline.shows((s) => s.messages.any((m) => m.id == id));
      // One while the chat is open, one while it is closed.
      server.pushRoom(
        timeline: [
          redaction(votes[0]['event_id'], sender: carol),
          text('between', sender: bob),
        ],
      );
      await timeline.message('between');
      Future<void> check(int others) async {
        expect(
          timeline.state.messages.map((m) => m.content),
          isNot(contains(isA<RedactedContent>())),
        );
        expect(timeline.state.messages, hasLength(2 + others));
      }

      await check(1);
      await timeline.close();
      final last = _poll(question: {_text: 'Dinner?'});
      server.pushRoom(
        timeline: [
          session.hide(_start, last, sender: bob),
          redaction(votes[1]['event_id'], sender: carol),
        ],
      );
      bool isLast(Chat chat) => switch (chat.lastMessage?.content) {
        PollContent(question: 'Dinner?') => true,
        _ => false,
      };
      await listed(isLast);
      await account!.close();
      await open();
      await listed(isLast);
      timeline = await account!.openTimeline(roomId);
      await check(2);
    });

    /// A poll by Bob in an encrypted chat, a thousand votes and an end.
    Future<void> voted({required bool isReadable}) async {
      await chat([text('begin', sender: bob)], state: [encryption()]);
      await account!.markRead(roomId, tellOthers: false);
      final device = FakeDevice(bob, 'BOBSPHONE');
      final session = device.shareSession(server);
      final locked = device.newSession();
      final poll = session.hide(_start, _poll(), sender: bob);
      final id = poll['event_id'];
      server.pushRoom(timeline: [poll], unread: 1);
      await listed((c) => c.lastMessage?.content is PollContent);
      heard.clear();
      for (var i = 0; i < 10; i++) {
        server.pushRoom(
          timeline: [
            for (var j = 0; j < 100; j++)
              (isReadable ? session : locked).hide(
                _response,
                {
                  _response: {
                    'answers': ['a'],
                  },
                },
                sender: j.isEven ? bob : carol,
                relation: _about(id),
              ),
          ],
          unread: 1 + (i + 1) * 100,
        );
      }
      final end = session.hide(
        _end,
        {_end: <String, Object?>{}},
        sender: bob,
        relation: _about(id),
      );
      server.pushRoom(timeline: [end], unread: 1002);
      await until<Object?>(
        Stream<void>.periodic(const Duration(milliseconds: 20)),
        () => null,
        (_) => heard.any(
          (n) => n.chats.any((c) => c.arrived.contains(end['event_id'])),
        ),
        timeout: const Duration(minutes: 1),
      );
      final chat_ = await listed((c) => true);
      expect(chat_.unread, 1);
      expect(chat_.lastMessage!.content, isA<PollContent>());
      expect(
        {
          for (final news in heard)
            for (final chat in news.chats)
              for (final message in chat.unread) message.id,
        },
        {id},
      );
      final timeline = await account!.openTimeline(roomId);
      while (!timeline.state.messages.any((m) => m.id == id)) {
        await timeline.loadOlder();
      }
      expect(timeline.state.messages.map((m) => m.content), [
        PollEndedContent(pollId: '$id', question: 'Lunch?', isConfirmed: true),
        isA<PollContent>(),
        ...timeline.state.messages.skip(2).map((m) => isA<TextContent>()),
      ]);
      // Reading goes on behind them.
      await account!.markRead(roomId, tellOthers: false);
      await listed((c) => c.unread == 0);
    }

    test('a thousand that can be read', () => voted(isReadable: true));
    test('a thousand that cannot', () => voted(isReadable: false));

    test('are taken off the number of the server, edits are not', () async {
      await chat([text('begin', sender: bob)], state: [encryption()]);
      await account!.markRead(roomId, tellOthers: false);
      final session = FakeDevice(bob, 'BOBSPHONE').newSession();
      final messages = [
        for (var i = 0; i < 150; i++) session.message('$i', sender: bob),
      ];
      final edits = [
        for (var i = 0; i < 40; i++)
          session.message(
            'edited $i',
            sender: bob,
            replaces: messages.last['event_id'],
          ),
      ];
      // As Synapse counts, see the test with a real one.
      server.pushRoom(timeline: [...messages, ...edits], unread: 150);
      await listed((c) => c.unread == 150);
      final votes = [
        for (var i = 0; i < 30; i++)
          session.hide(
            _response,
            const <String, Object?>{},
            sender: carol,
            relation: _about(messages.first['event_id']),
          ),
      ];
      server.pushRoom(timeline: votes, unread: 180);
      await until<Object?>(
        Stream<void>.periodic(const Duration(milliseconds: 20)),
        () => null,
        (_) => heard.any(
          (n) => n.chats.any((c) => c.arrived.contains(votes.last['event_id'])),
        ),
      );
      expect(account!.chats.single.unread, 150);
      server.pushRoom(
        timeline: [
          for (var i = 0; i < 5; i++) ...[
            redaction(votes[i]['event_id'], sender: carol),
            redaction(messages[i]['event_id'], sender: bob),
          ],
        ],
        unread: 170,
      );
      await listed((c) => c.unread == 145);
    });

    test('nor in an open chat', () async {
      final poll = event(_start, _poll(), sender: bob);
      final id = poll['event_id'];
      final timeline = await chat([text('begin', sender: bob)]);
      await account!.markRead(roomId, tellOthers: false);
      server.pushRoom(
        timeline: [
          poll,
          for (var i = 0; i < 150; i++)
            event(_response, {
              _response: {
                'answers': ['a'],
              },
              'm.relates_to': _about(id),
            }, sender: carol),
          _endOf(id),
        ],
        unread: 1,
      );
      final chat_ = await listed((c) => c.unread == 1);
      expect(chat_.lastMessage!.id, id);
      while (!timeline.state.messages.any((m) => m.id == id)) {
        await timeline.loadOlder();
      }
      expect(
        timeline.state.messages.where((m) => m.content is! TextContent),
        hasLength(2),
      );
    });
  });

  test('a quote and a pin say what it is', () async {
    final poll = event(_start, _poll(), sender: bob);
    final place = event('m.room.message', _place(_uri), sender: bob);
    final timeline = await chat(
      [
        poll,
        place,
        reply(poll['event_id'], 'to the poll', sender: carol),
        reply(place['event_id'], 'to the place', sender: carol),
      ],
      state: [
        event('m.room.pinned_events', {
          'pinned': [poll['event_id'], place['event_id']],
        }, stateKey: ''),
      ],
    );
    expect(
      (await timeline.message('to the poll')).replyTo!.message!.content,
      isA<PollContent>(),
    );
    expect(
      (await timeline.message('to the place')).replyTo!.message!.content,
      isA<PlaceContent>(),
    );
    expect(timeline.state.pins.map((p) => p.message.message!.content), [
      isA<PollContent>(),
      isA<PlaceContent>(),
    ]);
  });

  group('in the search', () {
    Future<List<SearchHit>> hits(String words) async =>
        (await account!.search.find(SearchQuery(words))).hits;

    final kinds = [
      event(_start, _poll(), sender: bob),
      event('m.sticker', {'body': 'A waving fox'}, sender: bob),
      event(
        'm.room.message',
        _place(_uri, description: 'The old pier'),
        sender: bob,
      ),
      event('m.room.message', _place('geo:45.6789,1'), sender: bob),
    ];

    Future<void> check() async {
      await storage.isIndexed(account!);
      for (final (words, event) in [
        ('lunch', kinds[0]),
        ('bread', kinds[0]),
        ('fox', kinds[1]),
        ('pier', kinds[2]),
      ]) {
        final [hit] = await hits(words);
        expect(hit.messageId, event['event_id']);
        expect(hit.content, isNot(isA<TextContent>()));
      }
      // Neither in the index nor in what is found.
      for (final words in [
        '12.3456',
        '3456',
        '98.7654',
        '6789',
        'geo',
        'top',
      ]) {
        expect(await hits(words), isEmpty, reason: words);
      }
    }

    test('they are found by the words of the sender', () async {
      await chat([...kinds, _endOf(kinds.first['event_id'])]);
      await check();
      await account!.close();
      account = null;
      final index = await storage.inspect(
        'matrix_search',
        (db) async => [
          for (final row in await db.query('texts')) row.values.join(' '),
        ],
      );
      expect(index, hasLength(3));
      expect(index.join(), isNot(matches('3456|7654|6789')));
    });

    test('a place is not found by a name that can say where it is', () async {
      final names = [
        '12°34\'56.0"N pier',
        'pier 12.34, -98.76',
        'pier 12·3456 98·7654',
        'pier \uFF11\uFF12 north',
        'pier \u0661\u0662 north',
        'pier CFG8+HJ',
        'pier https://maps.example.test/abc',
        'pier maps.example.test/abc',
        'pier geo:north',
      ];
      final events = [
        for (final name in [...names, 'The pier of St. Example, north: left'])
          event('m.room.message', _place(_uri, description: name), sender: bob),
      ];
      final timeline = await chat(events);
      await storage.isIndexed(account!);
      final [hit] = await hits('pier');
      expect(hit.messageId, events.last['event_id']);
      for (final words in ['12', '98', 'maps', 'abc', 'geo', 'CFG8']) {
        expect(await hits(words), isEmpty, reason: words);
      }
      // The conversation still has them, but for plain coordinates.
      expect(
        [
          for (final event in events)
            (find(timeline, event['event_id']).content as PlaceContent)
                .description,
        ],
        [
          for (final name in names) name.contains('geo:') ? null : name,
          'The pier of St. Example, north: left',
        ],
      );
      await account!.close();
      account = null;
      final index = await storage.inspect(
        'matrix_search',
        (db) async => (await db.query('texts')).length,
      );
      expect(index, 1);
    });

    test('also those that an older version has left out', () async {
      await chat([...kinds, text('words', sender: bob)]);
      await storage.isIndexed(account!);
      await account!.close();
      // As it was: the messages without their words in the index, and no note
      // of what the index takes in.
      await storage.inspect(
        'matrix',
        (db) => db.delete('search_state', where: "name = 'reading'"),
      );
      final index = await storage.openIndex('matrix_search');
      await index.apply(const [], [
        for (final kind in kinds) (place: roomId, item: '${kind['event_id']}'),
      ]);
      expect(await index.find(SearchQuery('lunch'), limit: 5), isEmpty);
      await index.close();
      await open();
      await until<List<SearchHit>>(
        Stream<void>.periodic(const Duration(milliseconds: 20))
            .asyncMap((_) => hits('lunch')),
        () => const [],
        (found) => found.isNotEmpty,
      );
      await check();
      // Their lines come from what was stored all the time.
      final timeline = await account!.openTimeline(roomId);
      expect(
        [for (final kind in kinds) find(timeline, kind['event_id']).content],
        [
          isA<PollContent>(),
          isA<StickerContent>(),
          isA<PlaceContent>(),
          isA<PlaceContent>(),
        ],
      );
      // Once, not at every start.
      await account!.close();
      await storage.inspect('matrix', (db) async {
        final left = await db.rawQuery(
          'SELECT rowid FROM box_events WHERE rowid < '
          "(SELECT value FROM search_state WHERE name = 'backlog')",
        );
        expect(left, isEmpty);
      });
      await open();
      await account!.reaches(AccountState.online);
      expect(account!.search.status.waiting, 0);
    });
  });
}
