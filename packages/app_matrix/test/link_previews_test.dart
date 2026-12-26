// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Previews of links in a chat: what is shown, asked for and sent.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId, encryptFile;

import 'support/fake_device.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const _link = 'https://example.org/garden';
const _older = 'com.beeper.linkpreviews';
const _stable = 'm.url_previews';
const _part = AttachmentPart.linkPicture;

Map<String, Object?> _entry(
  String title, {
  String address = _link,
  Map<String, Object?> more = const {},
}) => {'matched_url': address, 'og:title': title, ...more};

Map<String, Object?> _message(
  String body,
  Object? previews, {
  String sender = bob,
}) => event('m.room.message', {
  'msgtype': 'm.text',
  'body': body,
  _older: previews,
}, sender: sender);

Map<String, Object?> _edit(
  Object? target,
  String body,
  Object? previews, {
  String sender = bob,
}) => event('m.room.message', {
  'msgtype': 'm.text',
  'body': '* $body',
  _older: previews,
  'm.new_content': {'msgtype': 'm.text', 'body': body, _older: previews},
  'm.relates_to': {'rel_type': 'm.replace', 'event_id': target},
}, sender: sender);

final _picture = Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  for (var i = 4; i < 5000; i++) i % 256,
]);

Map<String, Object?> _none = const {_stable: <Object?>[], _older: <Object?>[]};

/// The part of [body] that is about previews.
Map<String, Object?> _choice(Map<String, Object?> body) => {
  for (final name in [_stable, _older])
    if (body.containsKey(name)) name: body[name],
};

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

  Future<ChatTimeline> chat(
    List<Map<String, Object?>> timeline, {
    List<Map<String, Object?>> state = const [],
    DeviceProfile profile = const PersonalProfile(),
  }) async {
    final opened = account = await storage.openAccount(
      httpClient: server,
      profile: profile,
      chosenChats: profile is WorkplaceProfile ? {roomId} : null,
    );
    await opened.signInTo(server);
    await opened.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        ...state,
      ],
    );
    return opened.openTimeline(roomId);
  }

  Future<ChatTimeline> restart() async {
    await account!.close();
    account = await storage.openAccount(httpClient: server);
    return account!.openTimeline(roomId);
  }

  Message find(ChatTimeline timeline, Object? id) =>
      timeline.state.messages.firstWhere((m) => m.id == id);
  LinkPreview? previewOf(Message message) => switch (message.content) {
    TextContent(:final preview) => preview,
    _ => null,
  };

  /// Waits until the message [id] has a preview with [title].
  Future<LinkPreview?> shown(
    ChatTimeline timeline,
    Object? id,
    String? title,
  ) async {
    final state = await timeline.shows(
      (s) => s.messages.any((m) => m.id == id && previewOf(m)?.title == title),
    );
    return previewOf(state.messages.firstWhere((m) => m.id == id));
  }

  Iterable<Map<String, Object?>> sent() => [
    for (final call in server.calls)
      if (call.path.contains('/send/') && call.method == 'PUT') call.body,
  ];

  /// Everything that was asked for besides messages, by its path.
  Iterable<String> asked() => [
    for (final call in server.calls)
      if (call.path.contains('media') || call.path.contains('preview'))
        call.path,
  ];

  group('a message', () {
    test('shows what came with it', () async {
      final message = _message('See $_link', [_entry('A garden')]);
      final timeline = await chat([message]);
      final preview = previewOf(find(timeline, message['event_id']))!;
      expect(preview.title, 'A garden');
      expect(preview.source, message['event_id']);
      expect('${preview.link}', _link);
    });

    test('gets, changes and loses its preview with an edit', () async {
      final message = _message(_link, null);
      final timeline = await chat([message]);
      final id = message['event_id'];
      expect(previewOf(find(timeline, id)), isNull);
      final first = _edit(id, _link, [_entry('First')]);
      server.pushRoom(timeline: [first]);
      expect((await shown(timeline, id, 'First'))!.source, first['event_id']);
      final second = _edit(id, _link, [_entry('Second')]);
      server.pushRoom(timeline: [second]);
      expect((await shown(timeline, id, 'Second'))!.source, second['event_id']);
      // As long as this one counts, the others are not looked at.
      server.pushRoom(timeline: [_edit(id, 'No link', null)]);
      await shown(timeline, id, null);
      expect((find(timeline, id).content as TextContent).text, 'No link');
    });

    test('gets no preview from somebody else', () async {
      final message = _message(_link, null, sender: userId);
      final timeline = await chat([message]);
      server.pushRoom(
        timeline: [
          _edit(message['event_id'], _link, [_entry('Mine')]),
          text('after'),
        ],
      );
      await timeline.message('after', Delivery.sent);
      expect(previewOf(find(timeline, message['event_id'])), isNull);
    });

    test('is quoted, pinned and found without it', () async {
      final message = _message('See $_link', [_entry('Hollyhocks')]);
      final answer = reply(message['event_id'], 'Nice');
      final timeline = await chat(
        [message, answer],
        state: [
          event('m.room.pinned_events', {
            'pinned': [message['event_id']],
          }, stateKey: ''),
        ],
      );
      await timeline.loadPins();
      final quoted = find(timeline, answer['event_id']).replyTo!.message!;
      expect(quoted.content, const TextContent('See $_link'));
      final state = await timeline.shows((s) => s.pins.isNotEmpty);
      expect(state.pins.single.message.message!.content, quoted.content);
      await storage.isIndexed(account!);
      Future<int> hits(String words) async =>
          (await account!.search.find(SearchQuery(words))).hits.length;
      expect(await hits('garden'), 1);
      expect(await hits('hollyhocks'), 0);
      expect(asked(), isEmpty);
    });
  });

  group('the picture', () {
    Future<Map<String, Object?>> encrypted({
      Map<String, Object?> wrong = const {},
    }) async {
      final file = await encryptFile(_picture);
      final address = 'mxc://example.test/secret${server.files.length}';
      server.files[address] = file.data;
      return {
        'beeper:image:encryption': {
          'url': address,
          'key': {'k': file.k, 'alg': 'A256CTR', 'kty': 'oct'},
          'iv': file.iv,
          'hashes': {'sha256': file.sha256},
          ...wrong,
        },
        'matrix:image:size': _picture.length,
      };
    }

    Future<AttachmentFile?> load(ChatTimeline timeline, String source) async {
      await timeline.attachments.loadUnasked(source, _part);
      return (await timeline.attachments.watch(source, _part).first).file;
    }

    // The user has written there, so it is no chat with strangers.
    Future<ChatTimeline> known(
      List<Map<String, Object?>> timeline, {
      bool isEncrypted = false,
    }) => chat(
      [text('hello'), ...timeline],
      state: [if (isEncrypted) encryption()],
    );

    test('is asked for only when somebody looks at it, and once', () async {
      final message = _message(_link, [
        _entry('A garden', more: await encrypted()),
      ]);
      final timeline = await known([message], isEncrypted: true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(asked(), isEmpty);
      final id = message['event_id']! as String;
      final file = (await load(timeline, id))!;
      expect(await file.readAll(), _picture);
      expect(file.kind, AttachmentKind.picture);
      expect(asked(), ['/media/download/example.test/secret0']);
      expect(await load(await restart(), id), isNotNull);
      expect(asked(), hasLength(1));
    });

    test(
      'that is not encrypted is never loaded in an encrypted chat',
      () async {
        const plain = {
          'og:image': 'mxc://example.test/plain',
          'matrix:image:size': 5000,
        };
        server.files['mxc://example.test/plain'] = _picture;
        final message = _message(_link, [_entry('A garden', more: plain)]);
        final timeline = await known([message], isEncrypted: true);
        final id = message['event_id']! as String;
        expect(previewOf(find(timeline, id))!.picture, isNull);
        expect(await load(timeline, id), isNull);
        expect(await timeline.attachments.load(id, _part), isNull);
        expect(asked(), isEmpty);
      },
    );

    test('nor if the chat was encrypted only afterwards', () async {
      const plain = {'og:image': 'mxc://example.test/plain'};
      final message = _message(_link, [_entry('A garden', more: plain)]);
      final timeline = await known([message]);
      final id = message['event_id']! as String;
      expect(previewOf(find(timeline, id))!.picture, isNotNull);
      server.pushRoom(timeline: [encryption()]);
      final client = account!.sdkClient! as MatrixClient;
      await until(
        client.onSync.stream.map((_) => true),
        () => client.isEncrypted(client.getRoomById(const RoomId(roomId))!),
        (isEncrypted) => isEncrypted,
      );
      expect(await load(timeline, id), isNull);
      expect(asked(), isEmpty);
    });

    test(
      'nor with an encrypted message in a chat without encryption',
      () async {
        final timeline = await known([]);
        final session = FakeDevice(bob, 'PHONE').shareSession(server);
        const plain = {'og:image': 'mxc://example.test/plain'};
        final message = session.hide('m.room.message', {
          'msgtype': 'm.text',
          'body': _link,
          _older: [_entry('A garden', more: plain)],
        }, sender: bob);
        server.pushRoom(timeline: [message]);
        final id = message['event_id']! as String;
        expect((await shown(timeline, id, 'A garden'))!.picture, isNull);
        expect(await load(timeline, id), isNull);
        expect(asked(), isEmpty);
      },
    );

    test('stays away if the account wants none by themselves', () async {
      final message = _message(_link, [
        _entry('A garden', more: await encrypted()),
      ]);
      final timeline = await known([message], isEncrypted: true);
      final id = message['event_id']! as String;
      server.pushAccountData('m.media_preview_config', {
        'media_previews': 'off',
      });
      await eventually(() async => !timeline.attachments.loadsByItself);
      expect(await load(timeline, id), isNull);
      expect(asked(), isEmpty);
      server.pushAccountData('m.media_preview_config', {
        'media_previews': 'on',
      });
      await eventually(() async => timeline.attachments.loadsByItself);
      expect(await load(timeline, id), isNotNull);
    });

    test('comes small and still from the own server otherwise', () async {
      server.overrides['/media/thumbnail/'] = (_) => (200, _picture);
      const plain = {'og:image': 'mxc://example.test/plain'};
      final message = _message(_link, [_entry('A garden', more: plain)]);
      final timeline = await known([message]);
      expect(await load(timeline, message['event_id']! as String), isNotNull);
      final call = server.called('/media/').single;
      expect(call.path, '/media/thumbnail/example.test/plain');
      expect(call.url.host, 'example.test');
      expect(call.url.queryParameters['animated'], isNot('true'));
    });

    test('is not shown if it is not the one that was sent', () async {
      final wrong = await encrypted(
        wrong: {
          'hashes': {'sha256': base64Encode(List.filled(32, 5))},
        },
      );
      final message = _message(_link, [_entry('A garden', more: wrong)]);
      final timeline = await known([message], isEncrypted: true);
      final id = message['event_id']! as String;
      expect(await load(timeline, id), isNull);
      final status = await timeline.attachments.watch(id, _part).first;
      expect(status.problem, AttachmentProblem.damaged);
      expect(await load(timeline, id), isNull);
      expect(asked(), hasLength(1));
    });

    test('is not loaded from strangers', () async {
      final message = _message(_link, [
        _entry('A garden', more: await encrypted()),
      ]);
      final opened = account = await storage.openAccount(httpClient: server);
      await opened.signInTo(server);
      server.pushRoom(
        state: [
          event('m.room.create', {}, stateKey: '', sender: bob),
          member(userId),
          member(bob),
        ],
        timeline: [message],
      );
      await until(opened.chatUpdates, () => opened.chats, (c) => c.isNotEmpty);
      final timeline = await opened.openTimeline(roomId);
      final id = message['event_id']! as String;
      expect(previewOf(find(timeline, id))!.picture, isNotNull);
      expect(await load(timeline, id), isNull);
      expect(asked(), isEmpty);
    });

    test('is not loaded from somebody who is ignored', () async {
      server.overrides['/media/thumbnail/'] = (_) => (200, _picture);
      const plain = {'og:image': 'mxc://example.test/plain'};
      final before = _message(_link, [_entry('Before', more: plain)]);
      final timeline = await known([before, text('mine')]);
      final id = before['event_id']! as String;
      expect(previewOf(find(timeline, id))!.picture, isNotNull);
      server.pushAccountDataOfAll('m.ignored_user_list', {
        'ignored_users': {bob: <String, Object?>{}},
      });
      await timeline.shows((s) => s.messages.every((m) => m.id != id));
      expect(await load(timeline, id), isNull);
      expect(await timeline.attachments.load(id, _part), isNull);
      final after = _message(_link, [_entry('After', more: plain)]);
      server.pushRoom(timeline: [after, text('last')]);
      await timeline.message('last', Delivery.sent);
      expect(await load(timeline, after['event_id']! as String), isNull);
      expect(asked(), isEmpty);
    });

    test('is encrypted if the edit is that brought it', () async {
      const plain = {'og:image': 'mxc://example.test/plain'};
      final message = _message(_link, null);
      final id = message['event_id']! as String;
      final timeline = await known([message]);
      final session = FakeDevice(bob, 'PHONE').shareSession(server);
      final edit = session.hide(
        'm.room.message',
        {
          'msgtype': 'm.text',
          'body': '* $_link',
          'm.new_content': {
            'msgtype': 'm.text',
            'body': _link,
            _older: [_entry('A garden', more: plain)],
          },
        },
        sender: bob,
        relation: {'rel_type': 'm.replace', 'event_id': id},
      );
      server.pushRoom(timeline: [edit]);
      expect((await shown(timeline, id, 'A garden'))!.picture, isNull);
      expect(await load(timeline, edit['event_id']! as String), isNull);
      expect(asked(), isEmpty);
    });

    test('of an edit is another one, and only the one that is shown', () async {
      final message = _message(_link, [
        _entry('First', more: await encrypted()),
      ]);
      final id = message['event_id']! as String;
      final timeline = await known([message], isEncrypted: true);
      expect(await load(timeline, id), isNotNull);
      final edit = _edit(id, _link, [
        _entry('Second', more: await encrypted()),
      ]);
      server.pushRoom(timeline: [edit]);
      await shown(timeline, id, 'Second');
      expect(await load(timeline, id), isNull);
      expect(await load(timeline, edit['event_id']! as String), isNotNull);
      expect(asked(), hasLength(2));
      // The one before is not kept.
      final files = storage.opened['matrix_files']!;
      Future<List<Object?>> kept() async => [
        for (final row in await files.query('files')) row['message_id'],
      ];
      await eventually(
        () async => '${await kept()}' == '[${edit['event_id']}]',
      );
      // Somebody else changes nothing about it.
      server.pushRoom(
        timeline: [
          _edit(id, _link, null, sender: userId),
          text('later'),
        ],
      );
      await timeline.message('later', Delivery.sent);
      server.pushRoom(timeline: [_edit(id, 'No link', null)]);
      await shown(timeline, id, null);
      await eventually(() async => (await kept()).isEmpty);
    });

    test('stays when somebody else claims to change the message', () async {
      final message = _message(_link, [
        _entry('First', more: await encrypted()),
      ]);
      final id = message['event_id']! as String;
      final timeline = await known([message], isEncrypted: true);
      expect(await load(timeline, id), isNotNull);
      server.pushRoom(
        timeline: [
          _edit(id, _link, null, sender: userId),
          text('later'),
        ],
      );
      await timeline.message('later', Delivery.sent);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(await load(timeline, id), isNotNull);
      expect(asked(), hasLength(1));
    });

    for (final isHere in [true, false]) {
      final who = isHere ? 'here' : 'by its sender';
      test('goes with a message that is deleted $who', () async {
        final own = isHere ? userId : bob;
        final message = _message(_link, [
          _entry('First', more: await encrypted()),
        ], sender: own);
        final id = message['event_id']! as String;
        final edit = _edit(id, _link, [
          _entry('Second', more: await encrypted()),
        ], sender: own);
        final timeline = await known([message], isEncrypted: true);
        expect(await load(timeline, id), isNotNull);
        server.pushRoom(timeline: [edit]);
        await shown(timeline, id, 'Second');
        expect(await load(timeline, edit['event_id']! as String), isNotNull);
        final files = storage.opened['matrix_files']!;
        expect(await files.query('files'), isNotEmpty);
        if (isHere) {
          await timeline.delete(id);
        } else {
          server.pushRoom(timeline: [redaction(id, sender: own)]);
        }
        await timeline.shows(
          (s) => s.messages.any((m) => m.content is RedactedContent),
        );
        for (var i = 0; i < 100; i++) {
          if ((await files.query('files')).isEmpty) return;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        fail('still there');
      });
    }
  });

  group('without a preview the empty list goes out with', () {
    test('a text, an answer and a message in a thread', () async {
      final first = text('first', sender: bob);
      final id = first['event_id']! as String;
      final timeline = await chat([first]);
      await timeline.send('One $_link');
      await timeline.send('Two $_link', target: SendTarget(replyTo: id));
      await timeline.send('Three $_link', target: SendTarget(threadId: id));
      await timeline.send('Four');
      await timeline.message('Four', Delivery.sent);
      expect(
        [for (final body in sent()) (body['body'], _choice(body).length)],
        [
          ('One $_link', 2),
          ('Two $_link', 2),
          ('Three $_link', 2),
          ('Four', 0),
        ],
      );
      for (final body in sent().take(3)) {
        expect(_choice(body), _none);
      }
    });

    test('an edit, in both of its texts', () async {
      final timeline = await chat([text('first')]);
      final message = timeline.state.messages.single;
      await timeline.edit(message.id, 'Now $_link');
      await eventually(() async => sent().isNotEmpty);
      final body = sent().single;
      expect(_choice(body), _none);
      expect(_choice(body['m.new_content']! as Map<String, Object?>), _none);
    });

    test('a caption, also a changed one', () async {
      final timeline = await chat([text('first')]);
      await timeline.attachments.send([
        NewAttachment(
          kind: AttachmentKind.picture,
          name: 'example.org.jpg',
          bytes: Stream.value(_picture),
        ),
        NewAttachment(
          kind: AttachmentKind.picture,
          name: 'x.jpg',
          bytes: Stream.value(_picture),
          caption: _link,
        ),
      ]);
      await eventually(() async => sent().length == 2);
      expect(_choice(sent().first), isEmpty);
      expect(_choice(sent().last), _none);
      final state = await timeline.shows(
        (s) => s.messages.every((m) => m.delivery == Delivery.sent),
      );
      await timeline.edit(state.messages.first.id, 'Look: $_link');
      await eventually(() async => sent().length == 3);
      expect(_choice(sent().last), _none);
      expect(
        _choice(sent().last['m.new_content']! as Map<String, Object?>),
        _none,
      );
    });

    test('one that failed and is sent again, as it was or changed', () async {
      final timeline = await chat([text('first')]);
      server.overrides['/rooms/'] = (call) => call.path.contains('/send/')
          ? (403, {'errcode': 'M_FORBIDDEN'})
          : null;
      await timeline.send(_link);
      await timeline.send('Other');
      final failed = await timeline.message(_link, Delivery.failed);
      final other = await timeline.message('Other', Delivery.failed);
      server.overrides.clear();
      server.calls.clear();
      await timeline.retry(failed.id);
      await timeline.message(_link, Delivery.sent);
      await timeline.edit(other.id, 'Changed $_link');
      await timeline.message('Changed $_link', Delivery.sent);
      expect(sent().map(_choice), [_none, _none]);
    });

    test('one that waits since before this version', () async {
      final timeline = await chat([text('first')]);
      server.goOffline();
      await timeline.send(_link);
      await timeline.message(_link, Delivery.sending);
      await account!.close();
      // It is stored as before: the list is added only when it leaves.
      final rows = await storage.inspect(
        'matrix',
        (db) => db.query('box_events'),
      );
      expect('$rows', contains(_link));
      expect('$rows', isNot(contains('preview')));
      account = await storage.openAccount(httpClient: server);
      final again = await account!.openTimeline(roomId);
      server.isOnline = true;
      await again.message(_link, Delivery.sent);
      expect(_choice(sent().single), _none);
    });

    for (final isEncrypted in [true, false]) {
      final kind = isEncrypted ? 'an encrypted' : 'a plain';
      test('one for later in $kind chat', () async {
        await chat([text('first')], state: [if (isEncrypted) encryption()]);
        final client = account!.sdkClient! as MatrixClient;
        final room = client.getRoomById(const RoomId(roomId))!;
        final (:type, :content) = await client.sealForLater(room, {
          'msgtype': 'm.text',
          'body': _link,
        });
        expect(type, isEncrypted ? 'm.room.encrypted' : 'm.room.message');
        server.pushRoom(timeline: [event(type, content)]);
        await eventually(() async {
          final events = await client.database.getEventList(room);
          return events.any(
            (e) =>
                e.content['body'] == _link &&
                _choice(e.content).length == _none.length,
          );
        });
      });
    }

    test('every one in an encrypted chat, inside the encryption', () async {
      final first = text('first', sender: bob);
      final timeline = await chat([first], state: [encryption()]);
      final id = first['event_id']! as String;
      final path = '/rooms/${Uri.encodeComponent(roomId)}/send/';
      server.overrides[path] = (call) {
        // It comes back as from another device.
        server.pushRoom(timeline: [event(call.path.split('/')[4], call.body)]);
        return null;
      };
      await timeline.send('One $_link');
      await timeline.send('Two $_link', target: SendTarget(replyTo: id));
      await timeline.send('Three $_link', target: SendTarget(threadId: id));
      final own = await timeline.message('One $_link', Delivery.sent);
      await timeline.edit(own.id, 'Four $_link');
      await timeline.attachments.send([
        NewAttachment(
          kind: AttachmentKind.file,
          name: 'x.pdf',
          bytes: Stream.value(_picture),
          caption: 'Five $_link',
        ),
      ]);
      await eventually(() async => sent().length == 5);
      for (final body in sent()) {
        expect(body['algorithm'], 'm.megolm.v1.aes-sha2');
        expect(jsonEncode(body), isNot(contains('preview')));
      }
      final client = account!.sdkClient! as MatrixClient;
      final room = client.getRoomById(const RoomId(roomId))!;
      await eventually(() async {
        final said = {
          for (final e in await client.database.getEventList(room))
            if (_choice(e.content).length == 2 &&
                '${_choice(e.content)}' == '$_none')
              '${e.content['body']}'.replaceFirst('* ', '').split(' ').first,
        };
        return said.length == 5;
      });
    });
  });

  test('an own preview stays with an edit as long as its link does', () async {
    final message = _message(_link, [_entry('A garden')], sender: userId);
    final timeline = await chat([message]);
    final id = message['event_id']! as String;
    // Nothing has changed.
    await timeline.edit(id, _link);
    expect(sent(), isEmpty);
    await timeline.edit(id, 'Look: $_link');
    await eventually(() async => sent().length == 1);
    final inside = sent().last['m.new_content']! as Map<String, Object?>;
    expect(inside[_older], [_entry('A garden')]);
    expect(inside[_stable], [
      {'matrix:matched_url': _link, 'og:title': 'A garden'},
    ]);
    await shown(timeline, id, 'A garden');
    await timeline.edit(id, 'Look: https://example.org/other');
    await eventually(() async => sent().length == 2);
    expect(
      _choice(sent().last['m.new_content']! as Map<String, Object?>),
      _none,
    );
    await shown(timeline, id, null);
    expect(asked(), isEmpty);
  });

  test('500 links: opened, read and searched without a request', () async {
    final messages = [
      for (var i = 0; i < 500; i++)
        _message('See https://example.org/$i now', [
          _entry(
            'Garden $i',
            address: 'https://example.org/$i',
            more: const {
              'og:image': 'mxc://example.test/plain',
              'matrix:image:size': 5000,
            },
          ),
        ]),
    ];
    await HttpOverrides.runZoned(() async {
      final timeline = await chat(messages);
      while (timeline.state.messages.length < 500) {
        await timeline.loadOlder();
      }
      expect(
        timeline.state.messages.where((m) => previewOf(m) != null),
        hasLength(500),
      );
      await storage.isIndexed(account!);
      final page = await account!.search.findIn(roomId, SearchQuery('example'));
      expect(page.messageIds, isNotEmpty);
    }, createHttpClient: (_) => throw StateError('another way out'));
    expect(asked(), isEmpty);
    expect({for (final call in server.calls) call.url.host}, {'example.test'});
  });

  test('a workplace device shows none and keeps none', () async {
    final message = _message(_link, [_entry('Hollyhocks')]);
    final timeline = await chat([
      message,
      _edit(message['event_id'], 'Now $_link', [_entry('Hollyhocks')]),
    ], profile: const WorkplaceProfile(KeptDays.seven));
    final here = find(timeline, message['event_id']);
    expect(here.content, const TextContent('Now $_link'));
    await account!.close();
    account = null;
    final dump = await storage.dump();
    expect(dump, contains(_link));
    expect(dump, isNot(contains('Hollyhocks')));
    expect(dump, isNot(contains('linkpreviews')));
  });

  test('a workplace device shows none that it should not have', () async {
    const profile = WorkplaceProfile(KeptDays.seven);
    final message = _message(_link, null);
    final id = message['event_id']! as String;
    await chat([message], profile: profile);
    await account!.close();
    await storage.inspect('matrix', (db) async {
      final row = (await db.query(
        'box_events',
        where: 'k = ?',
        whereArgs: ['$roomId|$id'],
      )).single;
      final event = jsonDecode(row['v']! as String) as Map<String, Object?>;
      (event['content']! as Map<String, Object?>)[_older] = [
        _entry('Hollyhocks'),
      ];
      await db.update(
        'box_events',
        {'v': jsonEncode(event)},
        where: 'k = ?',
        whereArgs: ['$roomId|$id'],
      );
    });
    account = await storage.openAccount(httpClient: server, profile: profile);
    final timeline = await account!.openTimeline(roomId);
    expect(find(timeline, id).content, const TextContent(_link));
  });
}

Future<void> eventually(Future<bool> Function() probe) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (!await probe()) {
    if (DateTime.now().isAfter(end)) throw StateError('It never came');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
