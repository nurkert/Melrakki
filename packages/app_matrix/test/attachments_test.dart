// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/file_crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show encryptFile;

import 'support/fake_server.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const upload = '/_matrix/media/v3/upload';
const download = '/media/download/';
const full = AttachmentPart.full;
const preview = AttachmentPart.preview;

/// The start of a JPEG, and then anything.
Uint8List jpeg(int size) => Uint8List.fromList([
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  for (var i = 4; i < size; i++) i % 256,
]);

Future<void> loadSlowly() async {
  await Future<void>.delayed(const Duration(milliseconds: 500));
  await loadLibrary();
}

/// Files of a chat: a hostile sender, a hostile server, and a program that is
/// interrupted.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;
  late Duration patience;
  late Future<void> Function() load;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    patience = const Duration(seconds: 60);
    load = loadLibrary;
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open() async => account = await storage.openAccount(
    httpClient: server,
    filePatience: patience,
    load: load,
  );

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
        ...state,
      ],
    );
    return account.openTimeline(roomId);
  }

  Future<ChatTimeline> restart() async {
    await account!.close();
    return (await open()).openTimeline(roomId);
  }

  /// Puts [bytes] on the server and returns a message with them from Bob.
  Map<String, Object?> picture(
    Uint8List bytes, {
    Object? claimedSize = 'right',
    Map<String, Object?> more = const {},
  }) {
    final address = 'mxc://example.test/file${server.files.length}';
    server.files[address] = bytes;
    return event('m.room.message', {
      'msgtype': 'm.image',
      'body': 'x.jpg',
      'url': address,
      'info': {
        'mimetype': 'image/jpeg',
        'size': claimedSize == 'right' ? bytes.length : claimedSize,
      },
      ...more,
    }, sender: bob);
  }

  Future<Map<String, Object?>> encryptedPicture(
    Uint8List bytes, {
    Map<String, Object?> wrong = const {},
  }) async {
    final file = await encryptFile(bytes);
    final plain = picture(file.data);
    final content = plain['content']! as Map<String, Object?>;
    final url = content.remove('url')! as String;
    content['file'] = {...describe(file, Uri.parse(url)), ...wrong};
    return plain;
  }

  String idOf(Map<String, Object?> event) => event['event_id']! as String;

  Future<AttachmentStatus> status(
    ChatTimeline timeline,
    String id,
    bool Function(AttachmentStatus s) matches, [
    AttachmentPart part = full,
  ]) => timeline.attachments
      .watch(id, part)
      .firstWhere(matches)
      .timeout(const Duration(seconds: 30));

  Future<AttachmentProblem?> problem(ChatTimeline timeline, String id) async =>
      (await status(timeline, id, (s) => s.problem != null)).problem;

  Future<List<Map<String, Object?>>> stored() async {
    await account!.close();
    account = null;
    return storage.inspect('matrix_files', (db) => db.query('files'));
  }

  /// Has every write that [when] names fail, as on a full disk.
  Future<ChatTimeline> withFullDisk(String when) async {
    await account!.close();
    account = null;
    await storage.inspect(
      'matrix_files',
      (db) => db.execute(
        'CREATE TRIGGER full BEFORE $when BEGIN '
        "SELECT RAISE(ABORT, 'database or disk is full'); END",
      ),
    );
    return (await open()).openTimeline(roomId);
  }

  Iterable<Call> sent() =>
      server.calls.where((c) => c.path.contains('/send/') && c.method == 'PUT');

  NewAttachment file(
    Uint8List bytes, {
    String name = 'x.jpg',
    String caption = '',
    AttachmentKind kind = AttachmentKind.picture,
    AttachmentPreview? preview,
  }) => NewAttachment(
    kind: kind,
    name: name,
    bytes: Stream.value(bytes),
    caption: caption,
    preview: preview,
  );

  Future<Message> attachment(
    ChatTimeline timeline,
    String name, [
    Delivery? delivery,
  ]) async {
    bool fits(Message m) =>
        m.delivery == delivery &&
        m.content is AttachmentContent &&
        (m.content as AttachmentContent).name == name;
    return (await timeline.shows((s) => s.messages.any(fits))).messages
        .firstWhere(fits);
  }

  group('loading', () {
    test('once, then from here in any range, also after a restart', () async {
      final bytes = jpeg(3000000);
      final message = await encryptedPicture(bytes);
      final timeline = await chat([message]);
      final id = idOf(message);
      expect((await status(timeline, id, (_) => true)).file, isNull);
      final both = await Future.wait([
        timeline.attachments.load(id, full),
        timeline.attachments.load(id, full),
      ]);
      final loaded = both.first!;
      expect(both.last, isNotNull);
      expect(
        (loaded.kind, loaded.type, loaded.size),
        (AttachmentKind.picture, 'image/jpeg', bytes.length),
      );
      expect(await loaded.readAll(), bytes);
      expect(await loaded.read(2000000, 10), bytes.sublist(2000000, 2000010));
      final again = await restart();
      expect(await (await again.attachments.load(id, full))!.readAll(), bytes);
      expect(server.called(download), hasLength(1));
    });

    test('tells how far it is, and can be cancelled', () async {
      final message = picture(jpeg(1000));
      final timeline = await chat([message]);
      final id = idOf(message);
      final body = StreamController<List<int>>();
      addTearDown(body.close);
      server.overrides[download] = (_) => (200, body.stream);
      final loading = timeline.attachments.load(id, full);
      await status(timeline, id, (s) => s.progress != null);
      body.add(jpeg(1000).sublist(0, 400));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      body.add(jpeg(1000).sublist(0, 100));
      final (:done, :total) = await status(
        timeline,
        id,
        (s) => (s.progress?.done ?? 0) > 0,
      ).then((s) => (done: s.progress!.done, total: s.progress!.total));
      expect(done, anyOf(400, 500));
      expect(total, 1000);
      timeline.attachments.cancelLoading(id, full);
      expect(await loading, isNull);
      final after = await status(timeline, id, (s) => s.progress == null);
      expect((after.file, after.problem), (null, null));
      expect(await stored(), isEmpty);
    });

    test('a file with a wrong hash, key or start is damaged', () async {
      final messages = [
        await encryptedPicture(jpeg(1000)),
        await encryptedPicture(
          jpeg(1000),
          wrong: {
            'hashes': {'sha256': base64.encode(Uint8List(32))},
          },
        ),
        await encryptedPicture(jpeg(1000), wrong: {'iv': 'AAAA'}),
        await encryptedPicture(
          jpeg(1000),
          wrong: {
            'key': {'k': 'AAAA'},
          },
        ),
        await encryptedPicture(jpeg(1000), wrong: {'iv': 'no base64!'}),
      ];
      server.files['mxc://example.test/file0'] = jpeg(1000);
      final timeline = await chat(messages);
      for (final message in messages) {
        final id = idOf(message);
        expect(await timeline.attachments.load(id, full), isNull);
        expect(await problem(timeline, id), AttachmentProblem.damaged);
      }
      // Looking at it does not fetch it again and again, a click does.
      final id = idOf(messages.first);
      final before = server.called(download).length;
      await timeline.attachments.loadUnasked(id, full);
      expect(server.called(download), hasLength(before));
      await timeline.attachments.load(id, full);
      expect(server.called(download), hasLength(before + 1));
      expect(await stored(), isEmpty);
    });

    test('an answer without end is not read to the end', () async {
      final message = picture(jpeg(10), claimedSize: 1000);
      final timeline = await chat([message]);
      final id = idOf(message);
      var given = 0;
      Stream<List<int>> endless() async* {
        final piece = Uint8List(1024 * 1024);
        while (true) {
          given += piece.length;
          yield piece;
        }
      }

      server.overrides[download] = (_) => (200, endless());
      await timeline.attachments.loadUnasked(id, full);
      expect(await problem(timeline, id), AttachmentProblem.tooLarge);
      expect(given, lessThan(5 * 1024 * 1024));
      given = 0;
      expect(await timeline.attachments.load(id, full), isNull);
      expect(await problem(timeline, id), AttachmentProblem.tooLarge);
      // First as a small one, then as one that is larger than it says.
      expect(
        given,
        lessThan(largestUnasked + ChatAttachments.largest + 5 * 1024 * 1024),
      );
      expect(await stored(), isEmpty);
    });

    test('what the server does not have is missing', () async {
      final message = picture(jpeg(10));
      server.files.clear();
      final timeline = await chat([message]);
      expect(await timeline.attachments.load(idOf(message), full), isNull);
      expect(await problem(timeline, idOf(message)), AttachmentProblem.missing);
    });

    test('without a connection it can be tried again', () async {
      final message = picture(jpeg(10));
      final timeline = await chat([message]);
      final id = idOf(message);
      server.overrides[download] = (_) => (502, 'a proxy');
      expect(await timeline.attachments.load(id, full), isNull);
      expect(await problem(timeline, id), AttachmentProblem.unreachable);
      server.overrides.clear();
      expect(await timeline.attachments.load(id, full), isNotNull);
      expect(
        (await status(timeline, id, (s) => s.file != null)).problem,
        isNull,
      );
    });

    test('the server cannot send us elsewhere', () async {
      final message = picture(jpeg(10));
      final timeline = await chat([message]);
      final id = idOf(message);
      for (final target in ['https://files.test/a', 'https://192.168.0.1/a']) {
        server.overrides[download] = (_) => (307, target);
        server.overrides['/a'] = (_) => (200, jpeg(10));
        expect(await timeline.attachments.load(id, full), isNull);
        expect(await problem(timeline, id), AttachmentProblem.missing);
      }
      expect(server.calls.map((c) => c.url.host).toSet(), {'example.test'});
    });

    group('a server that hardly gives anything', () {
      /// One byte after the other.
      Answer drip(void Function() onEnd) => (_) {
        Stream<List<int>> bytes() async* {
          try {
            while (true) {
              yield const [0xFF];
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
          } finally {
            onEnd();
          }
        }

        return (200, bytes());
      };

      test('does not hold up what the user asks for', () async {
        final slow = [for (var i = 0; i < 6; i++) picture(jpeg(5000))];
        final wanted = picture(jpeg(10));
        final timeline = await chat([...slow, wanted]);
        for (var i = 0; i < slow.length; i++) {
          server.overrides['${download}example.test/file$i'] = drip(() {});
        }
        for (final message in slow) {
          unawaited(timeline.attachments.loadUnasked(idOf(message), full));
        }
        // In the line behind them, until it is clicked.
        unawaited(timeline.attachments.loadUnasked(idOf(wanted), full));
        await eventually(() async => server.called(download).length == 4);
        final file = await timeline.attachments
            .load(idOf(wanted), full)
            .timeout(const Duration(seconds: 10));
        expect(await file!.readAll(), jpeg(10));
      });

      test('is given up, and the reason is told', () async {
        patience = const Duration(milliseconds: 500);
        final message = picture(jpeg(5000));
        final timeline = await chat([message]);
        final id = idOf(message);
        var ended = 0;
        server.overrides[download] = drip(() => ended++);
        await timeline.attachments.loadUnasked(id, full);
        expect(await problem(timeline, id), AttachmentProblem.unreachable);
        expect(await timeline.attachments.load(id, full), isNull);
        expect(await problem(timeline, id), AttachmentProblem.unreachable);
        await eventually(() async => ended == 2);
      });

      test('only what was asked for may take long', () async {
        patience = const Duration(milliseconds: 500);
        final bytes = jpeg(4000000);
        final message = picture(bytes);
        final timeline = await chat([message]);
        final id = idOf(message);
        // Fast enough for the pace, 40 pieces of 100 KB in two seconds.
        server.overrides[download] = (_) => (
          200,
          Stream.periodic(
            const Duration(milliseconds: 50),
            (i) => bytes.sublist(i * 100000, (i + 1) * 100000),
          ).take(40),
        );
        await timeline.attachments.loadUnasked(id, full);
        expect(await problem(timeline, id), AttachmentProblem.unreachable);
        expect((await timeline.attachments.load(id, full))!.size, 4000000);
      });
    });

    test('of large files one after the other', () async {
      final messages = [
        for (var i = 0; i < 3; i++) picture(jpeg(10), claimedSize: 20000000),
      ];
      final timeline = await chat(messages);
      var running = 0;
      var most = 0;
      server.overrides[download] = (_) async {
        most = max(most, ++running);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        running--;
        return (200, jpeg(10));
      };
      final files = await Future.wait([
        for (final message in messages)
          timeline.attachments.load(idOf(message), full),
      ]);
      expect(files, everyElement(isNotNull));
      expect(most, 1);
    });

    test('one that is larger than it says waits for its turn', () async {
      final large = picture(jpeg(10), claimedSize: 20000000);
      final liar = picture(jpeg(6000000), claimedSize: 10);
      final timeline = await chat([large, liar]);
      final held = Completer<void>();
      server.overrides['${download}example.test/file0'] = (_) async {
        await held.future;
        return (200, jpeg(10));
      };
      final first = timeline.attachments.load(idOf(large), full);
      await eventually(() async => server.called(download).length == 1);
      final second = timeline.attachments.load(idOf(liar), full);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(server.called(download), hasLength(2));
      held.complete();
      expect(await first, isNotNull);
      expect((await second)!.size, 6000000);
    });

    test('one that is cancelled while it waits is free at once', () async {
      final messages = [
        for (var i = 0; i < 2; i++) picture(jpeg(10), claimedSize: 20000000),
      ];
      final timeline = await chat(messages);
      final [first, second] = [for (final m in messages) idOf(m)];
      final held = Completer<void>();
      server.overrides['${download}example.test/file0'] = (_) async {
        await held.future;
        return (200, jpeg(10));
      };
      final loading = timeline.attachments.load(first, full);
      await eventually(() async => server.called(download).length == 1);
      final waiting = timeline.attachments.load(second, full);
      await status(timeline, second, (s) => s.progress != null);
      timeline.attachments.cancelLoading(second, full);
      expect(await waiting.timeout(const Duration(seconds: 5)), isNull);
      final after = await status(timeline, second, (_) => true);
      expect((after.progress, after.problem), (null, null));
      final again = timeline.attachments.load(second, full);
      held.complete();
      expect(await loading, isNotNull);
      expect(await again, isNotNull);
    });

    test('a click right after a cancel begins again', () async {
      load = loadSlowly;
      final message = await encryptedPicture(jpeg(10));
      final timeline = await chat([message]);
      final id = idOf(message);
      final first = timeline.attachments.load(id, full);
      // It is opened by now, which cannot be interrupted.
      await status(timeline, id, (s) => s.progress?.done == 10);
      timeline.attachments.cancelLoading(id, full);
      expect(await timeline.attachments.load(id, full), isNotNull);
      expect(await first, isNull);
    });

    test('on a full disk what is here opens, and the rest is told', () async {
      final here = picture(jpeg(10));
      final missing = picture(jpeg(20));
      var timeline = await chat([here, missing]);
      await timeline.attachments.load(idOf(here), full);
      await withFullDisk('INSERT ON pieces');
      await account!.close();
      await storage.inspect(
        'matrix_files',
        (db) => db.update('files', {'used_at': 1}),
      );
      await storage.inspect(
        'matrix_files',
        (db) => db.execute(
          'CREATE TRIGGER full2 BEFORE UPDATE ON files BEGIN '
          "SELECT RAISE(ABORT, 'database or disk is full'); END",
        ),
      );
      timeline = await (await open()).openTimeline(roomId);
      final shown = await status(timeline, idOf(here), (_) => true);
      expect(await shown.file!.readAll(), jpeg(10));
      expect(await timeline.attachments.load(idOf(here), full), isNotNull);
      final id = idOf(missing);
      expect(await timeline.attachments.load(id, full), isNull);
      expect(await problem(timeline, id), AttachmentProblem.deviceFailed);
    });

    test('a page that calls itself a picture is only a file', () async {
      final message = picture(utf8.encode('<svg onload="x()"></svg>'));
      final timeline = await chat([message]);
      final file = await timeline.attachments.load(idOf(message), full);
      expect((file!.kind, file.type), (AttachmentKind.file, null));
    });

    test('from strangers nothing comes without a click', () async {
      final message = picture(jpeg(10));
      final timeline = await chat(
        [message],
        state: [event('m.room.create', {}, sender: bob, stateKey: '')],
      );
      final id = idOf(message);
      expect(timeline.attachments.isWithStrangers, isTrue);
      await timeline.attachments.loadUnasked(id, full);
      await timeline.attachments.loadUnasked(id, preview);
      expect(server.called('/media/'), isEmpty);
      await timeline.attachments.load(id, full);
      expect(server.called(download), hasLength(1));

      // An answer makes them known, also when it is out of sight.
      await timeline.send('hello');
      await timeline.message('hello', Delivery.sent);
      expect(timeline.attachments.isWithStrangers, isFalse);
      final again = await restart();
      expect(again.attachments.isWithStrangers, isFalse);
    });

    test('large files do not come without a click', () async {
      final message = picture(jpeg(10), claimedSize: largestUnasked + 1);
      final unknown = picture(jpeg(10), claimedSize: null);
      final timeline = await chat([message, unknown]);
      expect(timeline.attachments.isWithStrangers, isFalse);
      await timeline.attachments.loadUnasked(idOf(message), full);
      await timeline.attachments.loadUnasked(idOf(unknown), full);
      expect(server.called('/media/'), isEmpty);
    });

    test('thousands of files: a few at a time', () async {
      final messages = [for (var i = 0; i < 300; i++) picture(jpeg(10))];
      final timeline = await chat(messages);
      while (timeline.state.hasOlder &&
          timeline.state.messages.length < messages.length) {
        await timeline.loadOlder();
      }
      var running = 0;
      var most = 0;
      server.overrides[download] = (_) async {
        most = ++running > most ? running : most;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        running--;
        return (200, jpeg(10));
      };
      await Future.wait([
        for (final message in timeline.state.messages)
          timeline.attachments.loadUnasked(message.id, full),
      ]);
      expect(most, lessThanOrEqualTo(4));
      expect(await stored(), hasLength(messages.length));
    });
  });

  group('files go', () {
    late Map<String, Object?> message;
    late ChatTimeline timeline;

    Future<AttachmentFile> load() async {
      message = picture(jpeg(10));
      timeline = await chat([message]);
      return (await timeline.attachments.load(idOf(message), full))!;
    }

    Future<void> gone(AttachmentFile file) => eventually(() async {
      try {
        await file.readAll();
        return false;
      } on AccountException {
        return true;
      }
    });

    test('with a message that its sender deletes', () async {
      final file = await load();
      server.pushRoom(timeline: [redaction(idOf(message), sender: bob)]);
      await gone(file);
      expect(await timeline.attachments.load(idOf(message), full), isNull);
      expect(await stored(), isEmpty);
    });

    test('with a message that the user deletes, at once', () async {
      message = picture(jpeg(10))..['sender'] = userId;
      timeline = await chat([message]);
      final file = (await timeline.attachments.load(idOf(message), full))!;
      server.goOffline();
      await timeline.delete(idOf(message));
      await gone(file);
      expect(await stored(), isEmpty);
    });

    test('and can be loaded again if the server refuses that', () async {
      final file = await load();
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/redact/'] = (_) =>
          (403, {'errcode': 'M_FORBIDDEN'});
      await timeline.delete(idOf(message), reason: 'spam');
      await gone(file);
      final state = await timeline.shows(
        (s) => s.messages.any(
          (m) => m.pending.any((p) => p.delivery == Delivery.failed),
        ),
      );
      final shown = state.messages.firstWhere((m) => m.id == idOf(message));
      expect(shown.content, isA<AttachmentContent>());
      expect(shown.pending.single.kind, ChangeKind.delete);
      final again = await timeline.attachments.load(shown.id, full);
      expect(await again!.readAll(), jpeg(10));
    });

    test('also with a message that is not loaded', () async {
      message = picture(jpeg(10))..['sender'] = userId;
      timeline = await chat([message]);
      await timeline.attachments.load(idOf(message), full);
      server.pushRoom(
        timeline: [
          for (var i = 0; i < 60; i++)
            event('m.room.message', {
              'msgtype': 'm.text',
              'body': 'later $i',
            }, sender: bob),
        ],
      );
      await timeline.message('later 59');
      timeline = await restart();
      expect(
        timeline.state.messages.any((m) => m.id == idOf(message)),
        isFalse,
      );
      await timeline.delete(idOf(message));
      expect(await stored(), isEmpty);
    });

    test('when others put the user out', () async {
      final file = await load();
      server.pushLeave();
      await gone(file);
      expect(await stored(), isEmpty);
    });

    test('when the user leaves', () async {
      final file = await load();
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}/leave'] = (_) {
        server.pushLeave();
        return (200, <String, Object?>{});
      };
      await account!.leave(roomId);
      await gone(file);
      expect(await stored(), isEmpty);
    });

    test('with the account', () async {
      final file = await load();
      await account!.signOut(loseKeys: true);
      await gone(file);
      expect(await stored(), isEmpty);
    });
  });

  test('a locked account gives nothing out', () async {
    final message = picture(jpeg(10));
    final timeline = await chat([message]);
    final file = (await timeline.attachments.load(idOf(message), full))!;
    final watched = timeline.attachments.watch(idOf(message), full).toList();
    await account!.close();
    account = null;
    await expectLater(file.readAll(), throwsA(isA<AccountException>()));
    await watched; // it ends
    await expectLater(
      timeline.attachments.load(idOf(message), full),
      failsWith(AccountFailure.wrongState),
    );
  });

  group('sending', () {
    test('stores, uploads, then sends, and shows it all the time', () async {
      final timeline = await chat([text('first')]);
      final bytes = jpeg(5000);
      final small = AttachmentPreview(jpeg(100), width: 8, height: 6);
      await timeline.attachments.send([
        file(bytes, caption: 'Look', preview: small),
      ]);
      final message = await attachment(timeline, 'x.jpg', Delivery.sent);
      expect((message.content as AttachmentContent).caption, 'Look');
      expect(server.files.values, [bytes, small.bytes]);
      expect(sent().single.body, {
        'msgtype': 'm.image',
        'filename': 'x.jpg',
        'body': 'Look',
        'url': 'mxc://example.test/file0',
        'info': {
          'mimetype': 'image/jpeg',
          'size': 5000,
          'thumbnail_info': {
            'mimetype': 'image/jpeg',
            'size': 100,
            'w': 8,
            'h': 6,
          },
          'thumbnail_url': 'mxc://example.test/file1',
        },
        'm.mentions': <String, Object?>{},
      });
      for (final (part, expected) in [(full, bytes), (preview, small.bytes)]) {
        final file = (await status(
          timeline,
          message.id,
          (_) => true,
          part,
        )).file!;
        expect(await file.readAll(), expected);
      }
      expect(server.called(download), isEmpty);
    });

    test('in an encrypted chat the server learns only the size', () async {
      final timeline = await chat([text('first')], state: [encryption()]);
      final bytes = jpeg(5000);
      await timeline.attachments.send([
        file(bytes, name: 'secret-name.jpg'),
        file(bytes, name: 'secret-name.jpg'),
      ]);
      await timeline.shows(
        (s) => s.messages.every((m) => m.delivery == Delivery.sent),
      );
      final files = server.files.values.toList();
      expect(files, hasLength(2));
      // The same file twice, and nobody can tell.
      expect(files.first, isNot(bytes));
      expect(files.first, isNot(files.last));
      for (final call in server.called(upload)) {
        expect(call.url.query, isEmpty);
        expect(call.headers['content-type'], 'application/octet-stream');
      }
      for (final call in sent()) {
        expect(call.path, contains('m.room.encrypted'));
        expect(jsonEncode(call.body), isNot(contains('secret-name')));
        expect(jsonEncode(call.body), isNot(contains('waiting_files')));
      }
    });

    test('keeps its place among the texts', () async {
      final timeline = await chat([text('first')]);
      final held = Completer<void>();
      server.overrides[upload] = (_) async {
        await held.future;
        return (200, {'content_uri': 'mxc://example.test/up'});
      };
      await timeline.send('before');
      await timeline.attachments.send([file(jpeg(10))]);
      await timeline.send('after');
      await timeline.message('before', Delivery.sent);
      final waiting = await attachment(timeline, 'x.jpg', Delivery.sending);
      await status(timeline, waiting.id, (s) => s.progress != null);
      expect(sent(), hasLength(1));
      held.complete();
      await timeline.message('after', Delivery.sent);
      expect(
        [for (final call in sent()) call.body['body']],
        ['before', 'x.jpg', 'after'],
      );
    });

    test('several: in order, and only the first one answers', () async {
      final asked = text('question', sender: bob);
      final timeline = await chat([asked]);
      await timeline.attachments.send([
        for (var i = 0; i < 3; i++) file(jpeg(10 + i), name: '$i.jpg'),
      ], target: SendTarget(replyTo: idOf(asked)));
      await attachment(timeline, '2.jpg', Delivery.sent);
      final bodies = [for (final call in sent()) call.body];
      expect([for (final b in bodies) b['body']], ['0.jpg', '1.jpg', '2.jpg']);
      expect(
        [for (final b in bodies) b.containsKey('m.relates_to')],
        [true, false, false],
      );
      final messages = timeline.state.messages.reversed.toList();
      expect(continuesAlbum(messages[1], messages[2]), isTrue);
    });

    for (final isEncrypted in [false, true]) {
      final kind = isEncrypted ? 'an encrypted' : 'a plain';
      test('in $kind chat it arrives although the answer is lost', () async {
        final timeline = await chat(
          [text('first')],
          state: [if (isEncrypted) encryption()],
        );
        final path = '/rooms/${Uri.encodeComponent(roomId)}/send/';
        server.overrides[path] = (call) {
          final first = call.path.split('/').last;
          // The second time the server knows what it has.
          server.overrides[path] = (call) => (
            200,
            {
              'event_id': call.path.endsWith(first)
                  ? r'$arrived'
                  : '\$${call.path.split('/').last}',
            },
          );
          server.pushRoom(
            timeline: [
              {
                ...event(
                  call.path.split('/')[4],
                  call.body,
                  unsigned: {'transaction_id': first},
                ),
                'event_id': r'$arrived',
              },
            ],
          );
          throw const SocketException('invented');
        };
        await timeline.attachments.send([file(jpeg(10))]);
        await eventually(() async => sent().isNotEmpty);
        await attachment(timeline, 'x.jpg', Delivery.sent);
        final seen = await status(timeline, r'$arrived', (_) => true);
        expect(await seen.file!.readAll(), jpeg(10));
        server.push({}); // The SDK tries again after a sync.
        await eventually(() async => sent().length == 2);
        await timeline.send('after');
        await timeline.message('after', Delivery.sent);
        void isOnce(ChatTimeline timeline) => expect(
          [
            for (final m in timeline.state.messages)
              if (m.content is AttachmentContent) (m.id, m.delivery),
          ],
          [(r'$arrived', Delivery.sent)],
        );
        isOnce(timeline);
        expect(server.called(upload), hasLength(1));
        final again = await restart();
        isOnce(again);
        final file0 = await status(again, r'$arrived', (_) => true);
        expect(await file0.file!.readAll(), jpeg(10));
      });
    }

    test('waits offline and through a restart, and goes out once', () async {
      final timeline = await chat([text('first')]);
      server.goOffline();
      await timeline.attachments.send([file(jpeg(10))]);
      final id = (await attachment(timeline, 'x.jpg', Delivery.sending)).id;
      final again = await restart();
      final file0 = (await status(again, id, (s) => s.file != null)).file!;
      expect(await file0.readAll(), jpeg(10));
      expect(server.files, isEmpty);
      server.isOnline = true;
      await attachment(again, 'x.jpg', Delivery.sent);
      expect(server.files.values.single, jpeg(10));
      expect(sent(), hasLength(1));
    });

    test('a lock ends the upload, and it begins again later', () async {
      final timeline = await chat([text('first')]);
      server.overrides[upload] = (_) => Completer<(int, Object)>().future;
      await timeline.attachments.send([file(jpeg(10))]);
      final id = (await attachment(timeline, 'x.jpg', Delivery.sending)).id;
      await status(timeline, id, (s) => s.progress != null);
      final time = Stopwatch()..start();
      await account!.close();
      expect(time.elapsed, lessThan(const Duration(seconds: 5)));
      server.overrides.clear();
      final again = (await (await open()).openTimeline(roomId));
      await attachment(again, 'x.jpg', Delivery.sent);
      expect(sent(), hasLength(1));
    });

    test('taken back while it is uploaded: nothing is sent or kept', () async {
      final timeline = await chat([text('first')]);
      server.overrides[upload] = (_) => Completer<(int, Object)>().future;
      await timeline.attachments.send([file(jpeg(10))]);
      await timeline.send('after');
      final id = (await attachment(timeline, 'x.jpg', Delivery.sending)).id;
      await status(timeline, id, (s) => s.progress != null);
      await timeline.cancel(id);
      await timeline.message('after', Delivery.sent);
      expect(sent(), hasLength(1));
      expect(await stored(), isEmpty);
    });

    test('a refused message is not uploaded a second time', () async {
      final timeline = await chat([text('first')]);
      server.overrides['/rooms/'] = (call) => call.path.contains('/send/')
          ? (403, {'errcode': 'M_FORBIDDEN'})
          : (200, <String, Object?>{});
      await timeline.attachments.send([file(jpeg(10))]);
      final failed = await attachment(timeline, 'x.jpg', Delivery.failed);
      server.overrides.clear();
      await timeline.retry(failed.id);
      await attachment(timeline, 'x.jpg', Delivery.sent);
      expect(server.called(upload), hasLength(1));
    });

    test('more than the server takes is not even begun', () async {
      server.overrides['/media/config'] = (_) => (200, {'m.upload.size': 100});
      final timeline = await chat([text('first')]);
      expect(await timeline.attachments.uploadLimit(), 100);
      await timeline.attachments.send([file(jpeg(101))]);
      final failed = await attachment(timeline, 'x.jpg', Delivery.failed);
      expect(await problem(timeline, failed.id), AttachmentProblem.tooLarge);
      expect(server.called(upload), isEmpty);
      await timeline.cancel(failed.id);
      expect(await stored(), isEmpty);
    });

    test('a higher limit is noticed at once, also after a restart', () async {
      var limit = 100;
      server.overrides['/media/config'] = (_) =>
          (200, {'m.upload.size': limit});
      var timeline = await chat([text('first')]);
      expect(await timeline.attachments.uploadLimit(), 100);
      limit = 1000;
      await timeline.attachments.send([file(jpeg(500))]);
      await attachment(timeline, 'x.jpg', Delivery.sent);
      expect(await timeline.attachments.uploadLimit(), 1000);
      limit = 2000;
      timeline = await restart();
      expect(await timeline.attachments.uploadLimit(), 2000);
    });

    for (final reads in [true, false]) {
      final what = reads ? 'answers' : 'takes';
      test('a server that no longer $what is asked again', () async {
        patience = const Duration(milliseconds: 500);
        final timeline = await chat([text('first')]);
        server.readsUploads = reads;
        server.overrides[upload] = (_) => Completer<(int, Object)>().future;
        await timeline.attachments.send([file(jpeg(10))]);
        await eventually(
          () async => server.stoppedUploads + server.called(upload).length == 1,
        );
        server
          ..readsUploads = true
          ..overrides.clear();
        // The next sync ends the pause before the second try.
        final pushing = Timer.periodic(
          const Duration(milliseconds: 200),
          (_) => server.push({}),
        );
        addTearDown(pushing.cancel);
        await attachment(timeline, 'x.jpg', Delivery.sent);
        expect(server.files.values.single, jpeg(10));
      });
    }

    test('a slow upload that gets on is not ended', () async {
      patience = const Duration(seconds: 1);
      final timeline = await chat([text('first')]);
      server.uploadPause = const Duration(milliseconds: 200);
      await timeline.attachments.send([file(jpeg(600000))]); // 10 pieces
      await attachment(timeline, 'x.jpg', Delivery.sent);
      expect(server.called(upload), hasLength(1));
    });

    test('large encrypted files go one after the other', () async {
      final timeline = await chat([text('first')], state: [encryption()]);
      const other = '!other:example.test';
      server.pushOther('join', other, {
        'state': {
          'events': [
            event('m.room.create', {}, stateKey: ''),
            member(userId, name: 'Alice'),
            encryption(),
          ],
        },
      });
      await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.length == 2,
      );
      final second = await account!.openTimeline(other);
      var running = 0;
      var most = 0;
      server.overrides[upload] = (_) async {
        most = max(most, ++running);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        running--;
        return (200, {'content_uri': 'mxc://example.test/up$most'});
      };
      for (final chat in [timeline, second]) {
        await chat.attachments.send([file(jpeg(6000000))]);
      }
      for (final chat in [timeline, second]) {
        await attachment(chat, 'x.jpg', Delivery.sent);
      }
      expect(server.called(upload), hasLength(2));
      expect(most, 1);
    });

    test('on a full disk an uploaded file still goes out', () async {
      await chat([text('first')]);
      final timeline = await withFullDisk('UPDATE OF source ON files');
      await timeline.attachments.send([file(jpeg(10))]);
      await attachment(timeline, 'x.jpg', Delivery.sent);
      expect(server.called(upload), hasLength(1));
    });

    test('signing out while a file is read leaves nothing of it', () async {
      final timeline = await chat([text('first')]);
      final source = StreamController<List<int>>();
      final sending = timeline.attachments.send([
        NewAttachment(
          kind: AttachmentKind.file,
          name: 'x',
          bytes: source.stream,
        ),
      ]);
      final failed = expectLater(sending, throwsA(isA<AccountException>()));
      source.add(jpeg(2 * 1024 * 1024));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await account!.signOut(loseKeys: true);
      // What was stored is gone by then, and nobody cleans up a second time.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      source.add(jpeg(10 * 1024 * 1024));
      await source.close();
      await failed;
      await account!.close();
      account = null;
      await storage.inspect('matrix_files', (db) async {
        for (final table in ['files', 'pieces', 'unfinished']) {
          expect(await db.query(table), isEmpty, reason: table);
        }
      });
    });

    test('nothing leaves in plain once the chat is encrypted', () async {
      final timeline = await chat([text('first')]);
      final held = Completer<void>();
      server.overrides[upload] = (_) async {
        await held.future;
        return (200, {'content_uri': 'mxc://example.test/plain'});
      };
      await timeline.attachments.send([file(jpeg(1000))]);
      await eventually(() async => server.called(upload).isNotEmpty);
      server.pushRoom(timeline: [encryption(), text('later')]);
      await timeline.message('later', Delivery.sent);
      held.complete();
      final failed = await attachment(timeline, 'x.jpg', Delivery.failed);
      expect(sent(), isEmpty);

      // The plain file on the server is not used either.
      server.overrides.clear();
      await timeline.retry(failed.id);
      await attachment(timeline, 'x.jpg', Delivery.sent);
      expect(server.called(upload), hasLength(2));
      expect(server.files.values.single, isNot(jpeg(1000)));
      expect(sent().single.path, contains('m.room.encrypted'));
    });

    test('nothing is uploaded once an identity has changed', () async {
      void setIdentity(String key) => server.overrides['/keys/query'] = (_) => (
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
      final timeline = await chat([text('first')], state: [encryption()]);
      await timeline.shows(
        (s) => s.issues.any((i) => i.problem == RecipientProblem.noKeys),
      );
      final held = Completer<void>();
      final path = '/rooms/${Uri.encodeComponent(roomId)}/send/';
      server.overrides[path] = (_) async {
        await held.future;
        return (200, {'event_id': r'$before'});
      };
      await timeline.send('before');
      await eventually(() async => sent().isNotEmpty);
      await timeline.attachments.send([file(jpeg(10))]);
      setIdentity('${'B' * 42}A');
      server.pushDevicesChanged(bob);
      await timeline.shows(
        (s) =>
            s.issues.any((i) => i.problem == RecipientProblem.identityChanged),
      );
      held.complete();
      await attachment(timeline, 'x.jpg', Delivery.failed);
      expect(server.called(upload), isEmpty);
    });

    test('a server that takes nothing is named', () async {
      final timeline = await chat([text('first')]);
      for (final (answer, expected) in <(Answer, AttachmentProblem)>[
        ((_) => (403, {'errcode': 'M_FORBIDDEN'}), AttachmentProblem.refused),
        ((_) => (413, 'too large'), AttachmentProblem.tooLarge),
        (
          (_) => (200, {'content_uri': 'https://evil.test/x'}),
          AttachmentProblem.refused,
        ),
        ((_) => (200, 'nonsense'), AttachmentProblem.refused),
      ]) {
        server.overrides[upload] = answer;
        await timeline.attachments.send([file(jpeg(10))]);
        final failed = await attachment(timeline, 'x.jpg', Delivery.failed);
        expect(await problem(timeline, failed.id), expected);
        await timeline.cancel(failed.id);
      }
      expect(sent(), isEmpty);
    });

    test('a file that cannot be read sends nothing of the others', () async {
      final timeline = await chat([text('first')]);
      await expectLater(
        timeline.attachments.send([
          file(jpeg(10)),
          NewAttachment(
            kind: AttachmentKind.file,
            name: 'x',
            bytes: Stream.error(StateError('invented')),
          ),
        ]),
        failsWith(AccountFailure.unexpected),
      );
      expect(sent(), isEmpty);
      expect(await stored(), isEmpty);
    });

    test('what is no picture goes out as a file', () async {
      final timeline = await chat([text('first')]);
      await timeline.attachments.send([
        file(utf8.encode('<svg/>'), name: 'x.svg'),
      ]);
      await attachment(timeline, 'x.svg', Delivery.sent);
      expect(sent().single.body['msgtype'], 'm.file');
    });

    test('a voice message as other apps read it', () async {
      final timeline = await chat([text('first')]);
      await timeline.attachments.send([
        NewAttachment(
          kind: AttachmentKind.voice,
          name: 'voice.ogg',
          bytes: Stream.value(latin1.encode('OggS and more')),
          duration: const Duration(milliseconds: 1500),
          waveform: const [1, 2, 3],
        ),
      ]);
      final message = await attachment(timeline, 'voice.ogg', Delivery.sent);
      final content = message.content as AttachmentContent;
      expect(content.kind, AttachmentKind.voice);
      expect(content.waveform, [1, 2, 3]);
      final body = sent().single.body;
      expect(body['msgtype'], 'm.audio');
      expect(body['org.matrix.msc3245.voice'], isEmpty);
      expect(body['org.matrix.msc1767.audio'], {
        'duration': 1500,
        'waveform': [1, 2, 3],
      });
    });
  });

  group('a caption', () {
    AttachmentContent contentOf(ChatTimeline timeline, String id) =>
        timeline.state.messages.firstWhere((m) => m.id == id).content
            as AttachmentContent;

    test('is changed, and the file stays', () async {
      final own = picture(jpeg(10))..['sender'] = userId;
      final timeline = await chat([own]);
      final id = idOf(own);
      expect(timeline.state.canEdit(timeline.state.messages.single), isTrue);
      await timeline.edit(id, 'New words');
      await timeline.shows((s) => s.messages.single.edit != null);
      expect(contentOf(timeline, id).caption, 'New words');
      final body = await eventuallyValue(() => sent().firstOrNull?.body);
      final inner = body['m.new_content']! as Map<String, Object?>;
      expect(inner['body'], 'New words');
      expect(inner['filename'], 'x.jpg');
      expect(inner['url'], (own['content']! as Map)['url']);
      expect(body['body'], '* New words');
      await timeline.edit(id, '');
      await timeline.shows(
        (s) => (s.messages.single.content as AttachmentContent).caption == '',
      );
      expect(server.called(upload), isEmpty);
    });

    test('is changed after a sync was faster than the answer', () async {
      final timeline = await chat([text('first')]);
      final arrived = Completer<Call>();
      final answered = Completer<void>();
      late Map<String, Object?> there;
      final sending = '/rooms/${Uri.encodeComponent(roomId)}/send/';
      server.overrides[sending] = (call) async {
        if (arrived.isCompleted) {
          return (200, {'event_id': '\$${call.path.split('/').last}'});
        }
        there = event(
          'm.room.message',
          call.body,
          unsigned: {'transaction_id': call.path.split('/').last},
        );
        arrived.complete(call);
        await answered.future;
        return (200, {'event_id': idOf(there)});
      };
      await timeline.attachments.send([file(jpeg(10), caption: 'a')]);
      await arrived.future;
      server.pushRoom(timeline: [there]);
      await attachment(timeline, 'x.jpg', Delivery.sent);
      answered.complete();
      // The next one goes out when the first is done.
      await timeline.send('after');
      await timeline.message('after', Delivery.sent);

      await timeline.edit(idOf(there), 'b');
      final edit = await eventuallyValue(
        () => sent()
            .map((call) => call.body)
            .where((body) => body.containsKey('m.new_content'))
            .firstOrNull,
      );
      final url = (there['content']! as Map)['url'];
      expect(url, isNotNull);
      expect((edit['m.new_content']! as Map)['url'], url);
    });

    test('is changed before the file is sent', () async {
      final timeline = await chat([text('first')]);
      final held = Completer<void>();
      server.overrides[upload] = (_) async {
        await held.future;
        return (200, {'content_uri': 'mxc://example.test/up'});
      };
      await timeline.attachments.send([file(jpeg(10), caption: 'a')]);
      final id = (await attachment(timeline, 'x.jpg', Delivery.sending)).id;
      await timeline.edit(id, 'b');
      held.complete();
      await eventually(() async => sent().length == 2);
      expect(server.called(upload), hasLength(1));
      final edit = sent().last.body;
      expect((edit['m.new_content']! as Map)['url'], 'mxc://example.test/up');
      expect(jsonEncode(edit), isNot(contains('waiting_files')));
    });

    test('of a file that was refused uploads nothing', () async {
      final timeline = await chat([text('first')]);
      final held = Completer<void>();
      server.overrides[upload] = (_) async {
        await held.future;
        return (403, {'errcode': 'M_FORBIDDEN'});
      };
      await timeline.attachments.send([file(jpeg(10), caption: 'a')]);
      final id = (await attachment(timeline, 'x.jpg', Delivery.sending)).id;
      await timeline.edit(id, 'b');
      held.complete();
      await timeline.shows(
        (s) => s.messages.any(
          (m) => m.pending.any((p) => p.delivery == Delivery.failed),
        ),
      );
      expect(server.called(upload), hasLength(1));
      expect(sent(), isEmpty);
    });

    test('never brings another file', () async {
      final first = picture(jpeg(10));
      final other = picture(jpeg(20));
      final edit = event('m.room.message', {
        ...other['content']! as Map<String, Object?>,
        'm.new_content': other['content'],
        'm.relates_to': {'rel_type': 'm.replace', 'event_id': idOf(first)},
      }, sender: bob);
      final timeline = await chat([first, edit]);
      final message = timeline.state.messages.single;
      expect(message.edit!.hidesNewer, isTrue);
      final loaded = await timeline.attachments.load(message.id, full);
      expect(loaded!.size, 10);
    });
  });
}

/// Asks until [probe] says yes.
Future<void> eventually(Future<bool> Function() probe) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (!await probe()) {
    if (DateTime.now().isAfter(end)) throw StateError('Timed out');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<T> eventuallyValue<T extends Object>(T? Function() probe) async {
  await eventually(() async => probe() != null);
  return probe()!;
}
