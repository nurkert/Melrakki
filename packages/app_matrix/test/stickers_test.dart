// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/file_crypto.dart';
import 'package:app_matrix/src/media_previews.dart';
import 'package:app_matrix/src/sticker_event.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId, encryptFile;

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const download = '/media/download/';
const upload = '/_matrix/media/v3/upload';
const setting = 'm.media_preview_config';
const olderSetting = 'io.element.msc4278.media_preview_config';
const full = AttachmentPart.full;
const preview = AttachmentPart.preview;
const secretName = 'A secret fox';

/// The start of a PNG, and then anything.
Uint8List png(int size) => Uint8List.fromList([
  ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
  for (var i = 8; i < size; i++) i % 251,
]);

/// Stickers that arrive and go on: who may make this device load one, and what
/// the server and the others learn.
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
  }) async {
    account = await storage.openAccount(httpClient: server);
    await account!.signInTo(server);
    await account!.receiveChat(
      server,
      timeline,
      state: [
        member(bob, name: 'Bob'),
        ...state,
      ],
    );
    return account!.openTimeline(roomId);
  }

  Future<ChatTimeline> restart() async {
    await account!.close();
    account = await storage.openAccount(httpClient: server);
    return account!.openTimeline(roomId);
  }

  Map<String, Object?> sticker(
    Uint8List bytes, {
    Object? size = 'right',
    Map<String, Object?> info = const {},
  }) {
    final address = 'mxc://example.test/file${server.files.length}';
    server.files[address] = bytes;
    return event('m.sticker', {
      'body': 'A fox',
      'url': address,
      'info': {
        'mimetype': 'image/png',
        'size': size == 'right' ? bytes.length : size,
        ...info,
      },
    }, sender: bob);
  }

  Future<Map<String, Object?>> encrypted(
    Uint8List bytes, [
    Map<String, Object?> wrong = const {},
  ]) async {
    final file = await encryptFile(bytes);
    final plain = sticker(file.data);
    final content = plain['content']! as Map<String, Object?>;
    final url = content.remove('url')! as String;
    content['file'] = {...describe(file, Uri.parse(url)), ...wrong};
    return plain;
  }

  NewSticker toSend(
    Uint8List bytes, {
    String name = secretName,
    bool isCleaned = true,
  }) => NewSticker(
    name: name,
    picture: NewAttachment(
      kind: AttachmentKind.picture,
      name: 'old name.png',
      caption: 'old caption',
      bytes: Stream.value(bytes),
      width: 200,
      height: 100,
      blurhash: 'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
      preview: AttachmentPreview(png(50), width: 8, height: 4),
      isCleaned: isCleaned,
    ),
  );

  String idOf(Map<String, Object?> event) => event['event_id']! as String;

  Iterable<Call> sent() => server.calls.where((c) => c.path.contains('/send/'));

  Future<Message> mine(ChatTimeline timeline, Delivery delivery) async {
    bool fits(Message m) =>
        m.content is StickerContent && m.delivery == delivery;
    return (await timeline.shows((s) => s.messages.any(fits))).messages
        .firstWhere(fits);
  }

  Future<AttachmentStatus> status(
    ChatTimeline timeline,
    String id,
    bool Function(AttachmentStatus s) matches,
  ) => timeline.attachments
      .watch(id, full)
      .firstWhere(matches)
      .timeout(const Duration(seconds: 30));

  Future<void> settled() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  group('without a click', () {
    // Ours: nothing from strangers. The account's: never, only where not
    // everybody may enter, always. The stricter one counts.
    const expected = {
      ('off', false, false): false,
      ('off', false, true): false,
      ('off', true, false): false,
      ('off', true, true): false,
      ('private', false, false): true,
      ('private', false, true): false,
      ('private', true, false): false,
      ('private', true, true): false,
      ('on', false, false): true,
      ('on', false, true): false,
      ('on', true, false): true,
      ('on', true, true): false,
    };
    for (final MapEntry(key: (value, isPublic, isStrange), value: loads)
        in expected.entries) {
      test('${loads ? 'one comes' : 'none comes'}: $value, '
          '${isPublic ? 'public' : 'private'}, '
          '${isStrange ? 'strangers' : 'known'}', () async {
        final fox = sticker(png(20));
        final timeline = await chat(
          [fox],
          state: [
            event('m.room.join_rules', {
              'join_rule': isPublic ? 'public' : 'invite',
            }, stateKey: ''),
            if (isStrange)
              event('m.room.create', {}, sender: bob, stateKey: ''),
          ],
        );
        server.push({
          'account_data': {
            'events': [
              {
                'type': setting,
                'content': {'media_previews': value},
              },
            ],
          },
        });
        server.pushRoom(timeline: [text('later', sender: bob)]);
        await timeline.message('later');
        expect(timeline.attachments.isWithStrangers, isStrange);
        expect(timeline.attachments.loadsByItself, loads);
        await timeline.attachments.loadUnasked(idOf(fox), full);
        await settled();
        expect(server.called('/media/'), hasLength(loads ? 1 : 0));
        // A click loads it always.
        final file = await timeline.attachments.load(idOf(fox), full);
        expect(await file!.readAll(), png(20));
      });
    }

    test('the setting of the chat counts before that of all', () async {
      final timeline = await chat([sticker(png(20))]);
      Future<bool> loadsWith(
        Object? all,
        Object? here, {
        String key = setting,
      }) async {
        server.push({
          'account_data': {
            'events': [
              {
                'type': key,
                'content': {'media_previews': all},
              },
            ],
          },
        });
        server.pushAccountData(key, {'media_previews': here});
        final mark = 'mark ${server.calls.length}';
        server.pushRoom(timeline: [text(mark, sender: bob)]);
        await timeline.message(mark);
        return timeline.attachments.loadsByItself;
      }

      // Without any rule about who may enter, it is not public.
      expect(await loadsWith('private', null), isTrue);
      expect(await loadsWith('off', 'on'), isTrue);
      expect(await loadsWith('on', 'off'), isFalse);
      expect(await loadsWith('off', null), isFalse);
      // What nobody knows here is never taken for a yes.
      expect(await loadsWith('sometimes', null), isFalse);
      expect(await loadsWith(7, null), isFalse);
      expect(await loadsWith(null, null), isTrue);
      expect(await loadsWith('off', null, key: olderSetting), isFalse);
      // Element writes only the older one, so the stricter of both counts.
      expect(await loadsWith('on', null), isFalse);
      expect(await loadsWith('on', null, key: olderSetting), isTrue);
      expect(await loadsWith('private', 'off', key: olderSetting), isFalse);
      expect(await loadsWith(<Object?>['on'], null), isFalse);
      expect(await loadsWith('ON', null), isFalse);
      expect(await loadsWith('', null), isFalse);
    });

    test('a chat counts as public until the opposite is known', () async {
      await chat([sticker(png(20))]);
      server.pushAccountData(setting, {'media_previews': 'private'});
      Future<bool> allowsWith(String rule) async {
        final timeline = await account!.openTimeline(roomId);
        final mark = 'mark ${server.calls.length}';
        server.pushRoom(
          timeline: [
            event(
              'm.room.join_rules',
              {'join_rule': rule},
              stateKey: '',
              sender: bob,
            ),
            text(mark, sender: bob),
          ],
        );
        await timeline.message(mark);
        return allowsPreviews(
          account!.sdkClient!.getRoomById(const RoomId(roomId))!,
        );
      }

      expect(await allowsWith('public'), isFalse);
      expect(await allowsWith('restricted'), isTrue);
      expect(await allowsWith('a rule of tomorrow'), isFalse);
      expect(await allowsWith('invite'), isTrue);
      // Its rules were not read from the disk yet.
      final room = account!.sdkClient!.getRoomById(const RoomId(roomId))!
        ..partial = true;
      expect(allowsPreviews(room), isFalse);
    });

    test('a change is told at once, and what still waits stays away', () async {
      final all = [for (var i = 0; i < 9; i++) sticker(png(20 + i))];
      final timeline = await chat(all);
      var told = 0;
      final watching = timeline.attachments
          .watch(idOf(all.last), full)
          .listen((_) => told++);
      addTearDown(watching.cancel);
      final gate = Completer<void>();
      server.overrides[download] = (call) async {
        await gate.future;
        return (404, {'errcode': 'M_NOT_FOUND'});
      };
      for (final one in all) {
        unawaited(timeline.attachments.loadUnasked(idOf(one), full));
      }
      await settled();
      // Four at once.
      expect(server.called('/media/'), hasLength(4));
      final before = told;
      server.pushAccountData(setting, {'media_previews': 'off'});
      server.pushRoom(timeline: [text('later', sender: bob)]);
      await timeline.message('later');
      await settled();
      expect(told, greaterThan(before));
      gate.complete();
      await settled();
      expect(server.called('/media/'), hasLength(4));
      server.overrides.clear();
      // It is no fault, and can be loaded by a click.
      final file = await timeline.attachments.load(idOf(all.last), full);
      expect(await file!.readAll(), png(28));
    });

    test('the setting is kept over a restart', () async {
      final fox = sticker(png(20));
      await chat([fox]);
      server.push({
        'account_data': {
          'events': [
            {
              'type': olderSetting,
              'content': {'media_previews': 'off'},
            },
          ],
        },
      });
      server.pushRoom(timeline: [text('later', sender: bob)]);
      await (await account!.openTimeline(roomId)).message('later');
      server.goOffline();
      final again = await restart();
      expect(again.attachments.isWithStrangers, isFalse);
      expect(again.attachments.loadsByItself, isFalse);
    });

    test('it holds for pictures as well', () async {
      server.files['mxc://example.test/sea'] = png(20);
      final picture = event('m.room.message', {
        'msgtype': 'm.image',
        'body': 'sea.png',
        'url': 'mxc://example.test/sea',
        'info': {'mimetype': 'image/png', 'size': 20},
      }, sender: bob);
      final timeline = await chat([picture]);
      server.pushAccountData(setting, {'media_previews': 'off'});
      server.pushRoom(timeline: [text('later', sender: bob)]);
      await timeline.message('later');
      await timeline.attachments.loadUnasked(idOf(picture), full);
      await timeline.attachments.loadUnasked(idOf(picture), preview);
      await settled();
      expect(server.called('/media/'), isEmpty);
    });

    test('a sticker that hides its size or is large waits', () async {
      final all = [
        for (final size in [null, -1, 'much', largestUnasked + 1])
          sticker(png(20), size: size),
      ];
      final timeline = await chat(all);
      for (final one in all) {
        await timeline.attachments.loadUnasked(idOf(one), full);
      }
      await settled();
      expect(server.called('/media/'), isEmpty);
    });

    test('no more is read than it said', () async {
      final fox = sticker(png(5000), size: 100);
      final timeline = await chat([fox]);
      await timeline.attachments.loadUnasked(idOf(fox), full);
      final end = await status(timeline, idOf(fox), (s) => s.problem != null);
      expect(end.problem, AttachmentProblem.tooLarge);
      expect(end.file, isNull);
    });
  });

  group('a received one', () {
    test('is decrypted, and refused with a wrong hash, key or start', () async {
      final fox = png(500);
      final good = await encrypted(fox);
      final bad = [
        await encrypted(fox, {
          'hashes': {'sha256': base64.encode(Uint8List(32))},
        }),
        await encrypted(fox, {'iv': 'AAAA'}),
        await encrypted(fox, {
          'key': {'k': 'AAAA'},
        }),
      ];
      final timeline = await chat([good, ...bad], state: [encryption()]);
      final file = await timeline.attachments.load(idOf(good), full);
      expect(await file!.readAll(), fox);
      for (final one in bad) {
        expect(await timeline.attachments.load(idOf(one), full), isNull);
        final end = await status(timeline, idOf(one), (s) => s.problem != null);
        expect(end.problem, AttachmentProblem.damaged);
        expect(end.file, isNull);
      }
    });

    test('with a thumbnail that is not encrypted: it is not fetched', () async {
      final fox = await encrypted(png(500));
      (fox['content']! as Map)['info'] = {
        'mimetype': 'image/png',
        'size': 500,
        'thumbnail_url': 'mxc://example.test/seen',
        'thumbnail_info': {'mimetype': 'image/png', 'size': 10},
      };
      server.files['mxc://example.test/seen'] = png(10);
      final timeline = await chat([fox], state: [encryption()]);
      await timeline.attachments.loadUnasked(idOf(fox), preview);
      expect(await timeline.attachments.load(idOf(fox), preview), isNull);
      expect(server.called('/media/'), isEmpty);
    });

    test('that is a page or a drawing with a program is no picture', () async {
      for (final page in ['<html></html>', '<svg onload="x()"/>']) {
        await account?.close();
        storage.delete();
        storage = await Storage.temporary();
        final fox = sticker(utf8.encode(page));
        final timeline = await chat([fox]);
        final file = await timeline.attachments.load(idOf(fox), full);
        expect((file!.kind, file.type), (AttachmentKind.file, null));
      }
    });

    test('whose file is gone says so', () async {
      final fox = sticker(png(20));
      server.files.clear();
      final timeline = await chat([fox]);
      expect(await timeline.attachments.load(idOf(fox), full), isNull);
      final end = await status(timeline, idOf(fox), (s) => s.problem != null);
      expect(end.problem, AttachmentProblem.missing);
    });

    test('of somebody who is ignored is not there', () async {
      final fox = sticker(png(20));
      final timeline = await chat([fox]);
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
      await timeline.attachments.loadUnasked(idOf(fox), full);
      await settled();
      expect(server.called('/media/'), isEmpty);
    });
  });

  test('an invitation loads nothing, whatever is in it', () async {
    final timeline = await chat([text('first')]);
    server.pushInvite(state: [sticker(png(20))]);
    server.pushRoom(timeline: [text('later', sender: bob)]);
    await timeline.message('later');
    await settled();
    expect(server.called('/media/'), isEmpty);
  });

  group('sending', () {
    test('in a plain chat it is its picture and its name', () async {
      final timeline = await chat([text('first')]);
      await timeline.sendNew(toSend(png(300)));
      final message = await mine(timeline, Delivery.sent);
      expect(sent().single.path, contains('/send/m.sticker/'));
      expect(sent().single.body, {
        'body': secretName,
        'url': 'mxc://example.test/file0',
        'info': {'mimetype': 'image/png', 'size': 300, 'w': 200, 'h': 100},
        'm.mentions': <String, Object?>{},
      });
      expect(server.files.values, [png(300)]);
      expect(server.called(upload).single.url.query, isEmpty);
      // It is here already and is not fetched again.
      final file = (await status(timeline, message.id, (_) => true)).file!;
      expect(await file.readAll(), png(300));
      expect(server.called(download), isEmpty);
    });

    test('in an encrypted chat no request carries it in the clear', () async {
      final timeline = await chat([text('first')], state: [encryption()]);
      final fox = png(3000);
      server.calls.clear();
      await timeline.sendNew(toSend(fox));
      await timeline.sendNew(toSend(fox));
      await timeline.shows(
        (s) => s.messages.every((m) => m.delivery == Delivery.sent),
      );
      expect(sent(), hasLength(2));
      expect(sent().map((c) => c.path), everyElement(contains('m.room.encry')));
      final open = [
        for (final call in server.calls)
          if (RegExp(
            'sticker|fox|old name|old caption|image/png|LEHV6n|waiting_files',
          ).hasMatch(
            '${Uri.decodeFull('${call.url}')} ${jsonEncode(call.body)} '
            '${call.headers}',
          ))
            call.path,
      ];
      expect(open, isEmpty);
      final files = server.files.values.toList();
      expect(files, hasLength(2));
      for (final file in files) {
        expect(
          latin1.decode(file),
          isNot(contains(latin1.decode(fox.sublist(0, 16)))),
        );
      }
      // Nobody can tell that it is the same one twice.
      expect(files.first, isNot(files.last));
      for (final call in server.called(upload)) {
        expect(call.url.query, isEmpty);
        expect(call.headers['content-type'], 'application/octet-stream');
      }
    });

    test('nothing of a received one goes with it', () async {
      final fox = await encrypted(png(500));
      final timeline = await chat([fox]);
      final received = timeline.state.messages.single;
      final file = await timeline.attachments.load(idOf(fox), full);
      server.calls.clear();
      await timeline.sendNew(
        NewSticker(
          name: (received.content as StickerContent).name,
          picture: NewAttachment(
            kind: AttachmentKind.picture,
            name: '',
            bytes: Stream.value(await file!.readAll()),
            isCleaned: true,
          ),
        ),
      );
      await mine(timeline, Delivery.sent);
      final secret = (fox['content']! as Map)['file']! as Map;
      final all = jsonEncode([for (final call in sent()) call.body]);
      for (final old in [
        bob,
        idOf(fox),
        secret['url'],
        (secret['key'] as Map)['k'],
        secret['iv'],
        (secret['hashes'] as Map)['sha256'],
      ]) {
        expect(all, isNot(contains(old)));
      }
    });

    test('one that was not drawn again is refused', () async {
      final timeline = await chat([text('first')]);
      await expectLater(
        timeline.sendNew(toSend(png(300), isCleaned: false)),
        failsBecause(RefusalReason.invalidInput),
      );
      await expectLater(
        timeline.sendNew(toSend(utf8.encode('<svg/>'))),
        failsBecause(RefusalReason.invalidInput),
      );
      expect(sent(), isEmpty);
      await account!.close();
      account = null;
      final kept = await storage.inspect(
        'matrix_files',
        (db) => db.query('files'),
      );
      expect(kept, isEmpty);
    });

    test('waits offline and over a restart, also without a name', () async {
      final timeline = await chat([text('first')], state: [encryption()]);
      server.goOffline();
      await timeline.sendNew(toSend(png(300), name: '\u202e'));
      final again = await restart();
      final waiting = await mine(again, Delivery.sending);
      final content = waiting.content as StickerContent;
      expect(content.name, isEmpty);
      expect((content.picture.width, content.picture.height), (200, 100));
      final file = (await status(again, waiting.id, (s) => s.file != null));
      expect(await file.file!.readAll(), png(300));
      server.isOnline = true;
      await mine(again, Delivery.sent);
      expect(sent(), hasLength(1));
    });

    test('taken back while it waits, nothing of it stays', () async {
      final timeline = await chat([text('first')]);
      server.goOffline();
      await timeline.sendNew(toSend(png(300)));
      await timeline.cancel((await mine(timeline, Delivery.sending)).id);
      server.isOnline = true;
      await timeline.send('after');
      await timeline.message('after', Delivery.sent);
      expect(sent(), hasLength(1));
      expect(server.files, isEmpty);
    });

    test('is not plain when the chat is encrypted meanwhile', () async {
      final timeline = await chat([text('first')]);
      server.overrides[upload] = (_) async {
        server.overrides.clear();
        server.pushRoom(
          timeline: [
            encryption(),
            text('later', sender: bob),
          ],
        );
        await timeline.message('later');
        return (200, {'content_uri': 'mxc://example.test/plain'});
      };
      await timeline.sendNew(toSend(png(300)));
      final failed = await mine(timeline, Delivery.failed);
      expect(sent(), isEmpty);
      await timeline.retry(failed.id);
      await mine(timeline, Delivery.sent);
      expect(sent().single.path, contains('m.room.encrypted'));
    });

    test('answers, and stands in a thread', () async {
      final question = text('Which one?', sender: bob);
      final timeline = await chat([question]);
      await timeline.sendNew(
        toSend(png(300)),
        target: SendTarget(replyTo: idOf(question)),
      );
      await mine(timeline, Delivery.sent);
      expect(sent().single.body['m.relates_to'], {
        'm.in_reply_to': {'event_id': idOf(question)},
      });
    });

    Map<String, Object?> levels(Map<String, Object?> more) => event(
      'm.room.power_levels',
      {
        'users': {bob: 100, userId: 0},
        ...more,
      },
      stateKey: '',
      sender: bob,
    );

    test('only where a sticker may be sent', () async {
      final timeline = await chat(
        [text('first')],
        state: [
          levels({
            'events': {'m.sticker': 50},
          }),
        ],
      );
      final rights = (await timeline.shows((s) => s.rights.canSend)).rights;
      expect(rights.canSendStickers, isFalse);
      await expectLater(
        timeline.sendNew(toSend(png(300))),
        failsBecause(RefusalReason.notAllowed),
      );
      // Where the server cannot see that it is one, it cannot refuse it.
      server.pushRoom(timeline: [encryption()]);
      await timeline.shows((s) => s.rights.canSendStickers);
    });

    test('nowhere if nobody may write', () async {
      final timeline = await chat(
        [text('first')],
        state: [
          levels({'events_default': 50}),
        ],
      );
      expect(timeline.state.rights.canSendStickers, isFalse);
      await expectLater(
        timeline.sendNew(toSend(png(300))),
        failsBecause(RefusalReason.notAllowed),
      );
      expect(sent(), isEmpty);
    });
  });

  test('names of any length and direction become one short line', () {
    final said = stickerContentFor(
      toSend(png(10), name: 'a\u202egnp.\nb${'x' * 100000}'),
      id: 'id',
      size: 10,
      type: 'image/png',
    );
    final name = said['body']! as String;
    expect(name, startsWith('agnp. b'));
    expect(name.length, lessThan(300));
  });
}
