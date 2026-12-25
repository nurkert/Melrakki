// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/storage.dart';

const full = AttachmentPart.full;
const preview = AttachmentPart.preview;

/// Files against a real server, in both directions and with the unchanged SDK
/// as another app.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];
  final others = <Client>[];

  setUpAll(loadLibrary);
  tearDown(() async {
    for (final account in accounts) {
      await account.close();
    }
    for (final other in others) {
      await other.dispose();
    }
    for (final storage in storages) {
      storage.delete();
    }
    accounts.clear();
    others.clear();
    storages.clear();
  });

  Future<(MatrixAccount, Storage)> signIn(
    String prefix, [
    Meddler? line,
  ]) async {
    final storage = await Storage.temporary();
    storages.add(storage);
    final account = await storage.openAccount(httpClient: line);
    accounts.add(account);
    await account.signInAs(await register(prefix));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    return (account, storage);
  }

  Uint8List jpeg(int size, [int seed = 0]) => Uint8List.fromList([
    0xFF,
    0xD8,
    0xFF,
    0xE0,
    for (var i = 4; i < size; i++) (i * 31 + seed) % 256,
  ]);

  NewAttachment picture(Uint8List bytes, String name, {String caption = ''}) =>
      NewAttachment(
        kind: AttachmentKind.picture,
        name: name,
        bytes: Stream.value(bytes),
        caption: caption,
        width: 40,
        height: 30,
        preview: AttachmentPreview(jpeg(500, 9), width: 8, height: 6),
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

  for (final isEncrypted in [true, false]) {
    final kind = isEncrypted ? 'an encrypted' : 'a plain';
    test('there and back in $kind chat', () async {
      final (alice, _) = await signIn('alice');
      final (bob, bobStorage) = await signIn('bob');
      final chat = (await alice.directory.createGroup(
        NewGroup.public(
          name: 'Invented',
          isEncrypted: isEncrypted,
          address: 'files-${DateTime.now().microsecondsSinceEpoch}',
        ),
      )).chatId;
      final link = await alice.directory.linkTo(chat);
      await bob.directory.join(link);
      await eventually(
        'Bob at Alice',
        () async =>
            alice.sdkClient!
                    .getRoomById(RoomId(chat))!
                    .summary
                    .mJoinedMemberCount ==
                2
            ? true
            : null,
      );
      final atAlice = await alice.openTimeline(chat);
      final atBob = await bob.openTimeline(chat);
      await atAlice.send('before');
      final bytes = jpeg(3 * 1000 * 1000);
      await atAlice.attachments.send([
        picture(bytes, 'sea.jpg', caption: 'Look'),
        picture(bytes, 'sea2.jpg'),
      ]);
      await atAlice.send('after');
      await atBob.message('after');
      final texts = [
        for (final m in atBob.state.messages.reversed)
          switch (m.content) {
            TextContent(:final text) => text,
            AttachmentContent(:final name) => name,
            _ => '?',
          },
      ];
      expect(texts, containsAllInOrder(['before', 'sea.jpg', 'sea2.jpg']));
      expect(texts.last, 'after');

      final received = await attachment(atBob, 'sea.jpg');
      final content = received.content as AttachmentContent;
      expect(
        (content.caption, content.width, content.size),
        ('Look', 40, bytes.length),
      );
      expect(content.cameUnencrypted, isFalse);
      expect(
        received.protection,
        isEncrypted ? Protection.confirmed : Protection.none,
      );

      // Bob has never written here and did not create the chat.
      expect(atBob.attachments.isWithStrangers, isTrue);
      await atBob.attachments.loadUnasked(received.id, full);
      expect(
        (await atBob.attachments.watch(received.id, full).first).file,
        isNull,
      );
      final loaded = await atBob.attachments.load(received.id, full);
      expect(await loaded!.readAll(), bytes);
      expect(loaded.type, 'image/jpeg');
      final small = await atBob.attachments.load(received.id, preview);
      expect(await small!.readAll(), jpeg(500, 9));

      // The server cannot tell that both are the same file.
      final event = await bob.sdkClient!
          .getRoomById(RoomId(chat))!
          .getEventById(EventId(received.id));
      final second = await attachment(atBob, 'sea2.jpg');
      final other = await bob.sdkClient!
          .getRoomById(RoomId(chat))!
          .getEventById(EventId(second.id));
      expect(event!.attachmentMxcUrl, isNot(other!.attachmentMxcUrl));
      // The SDK's own function opens it, as other apps with the SDK do.
      final opened = await event.downloadAndDecryptAttachment();
      expect(opened.bytes, bytes);
      if (isEncrypted) {
        final address = await event.attachmentMxcUrl!.getDownloadUri(
          bob.sdkClient!,
        );
        final raw = await bob.sdkClient!.httpClient.get(
          address,
          headers: {'authorization': 'Bearer ${bob.sdkClient!.accessToken}'},
        );
        expect(raw.bodyBytes, hasLength(bytes.length));
        expect(raw.bodyBytes, isNot(bytes));
      }

      // An answer and a reaction reach the one who sent it.
      final own = await attachment(atAlice, 'sea.jpg', Delivery.sent);
      await atBob.react(received.id, '👍');
      await atBob.send('nice', target: SendTarget(replyTo: received.id));
      final answer = await atAlice.message('nice');
      expect(answer.replyTo!.id, own.id);
      expect(answer.replyTo!.message!.content, isA<AttachmentContent>());
      await atAlice.shows(
        (s) => s.messages.any(
          (m) => m.id == own.id && m.reactions.any((r) => r.symbol == '👍'),
        ),
      );

      // A new caption, then a deletion: both reach the other side.
      await atAlice.edit(own.id, 'New words');
      await atBob.shows(
        (s) => s.messages.any(
          (m) =>
              m.id == received.id &&
              m.edit?.hidesNewer == false &&
              (m.content as AttachmentContent).caption == 'New words',
        ),
      );
      expect(
        await (await atBob.attachments.load(received.id, full))!.readAll(),
        bytes,
      );
      await atAlice.delete(own.id);
      await atBob.shows(
        (s) => s.messages.any(
          (m) => m.id == received.id && m.content is RedactedContent,
        ),
      );
      await expectLater(loaded.readAll(), throwsA(isA<AccountException>()));
      await bob.close();
      accounts.remove(bob);
      final left = await bobStorage.inspect(
        'matrix_files',
        (db) => db.query('files'),
      );
      expect(left, isEmpty);
    });
  }

  test(
    'a new caption arrives when a sync was faster than the answer',
    () async {
      final line = Meddler();
      final (alice, _) = await signIn('alice', line);
      final (bob, _) = await signIn('bob');
      final chat = await alice.createChat([bob.identity!.userId]);
      await enter(bob.sdkClient!, RoomId(chat));
      final atAlice = await alice.openTimeline(chat);
      final atBob = await bob.openTimeline(chat);
      await atAlice.shows((s) => s.issues.isEmpty);

      // As on a busy computer.
      final shown = Completer<void>();
      line.holds = (request) =>
          request.path.contains('/send/') ? shown.future : null;
      await atAlice.attachments.send([picture(jpeg(5000), 'sea.jpg')]);
      final own = await attachment(atAlice, 'sea.jpg', Delivery.sent);
      shown.complete();
      await atAlice.send('after');
      await atAlice.message('after', Delivery.sent);

      await atAlice.edit(own.id, 'New words');
      final there = await atBob.shows(
        (s) => s.messages.any((m) => m.id == own.id && m.edit != null),
      );
      final message = there.messages.firstWhere((m) => m.id == own.id);
      expect(message.edit!.hidesNewer, isFalse);
      expect((message.content as AttachmentContent).caption, 'New words');
    },
  );

  test('files of another app', () async {
    final (alice, _) = await signIn('alice');
    final name = await register('carol');
    final carol = await otherDevice(name);
    others.add(carol);
    final chat = await alice.createChat([carol.userID!]);
    await eventually(
      'the invitation',
      () async => carol.getRoomById(RoomId(chat)),
    );
    await enter(carol, RoomId(chat));
    final atAlice = await alice.openTimeline(chat);
    final room = carol.getRoomById(RoomId(chat))!;

    final bytes = jpeg(100000);
    await room.sendFileEvent(
      MatrixFile(bytes: bytes, name: 'theirs.bin'),
      extraContent: {'body': 'From another app', 'filename': 'theirs.bin'},
    );
    final theirs = await attachment(atAlice, 'theirs.bin');
    expect((theirs.content as AttachmentContent).caption, 'From another app');
    final loaded = await atAlice.attachments.load(theirs.id, full);
    expect(await loaded!.readAll(), bytes);

    // What the server says its limit is, and it is kept.
    expect(await atAlice.attachments.uploadLimit(), greaterThan(0));
  });

  test('what was received is nowhere readable, also after a kill', () async {
    const marker = 'marker-of-a-received-file';
    final (alice, _) = await signIn('alice');
    final (bob, storage) = await signIn('bob');
    final chat = await alice.createChat([bob.identity!.userId]);
    await enter(bob.sdkClient!, RoomId(chat));
    final atAlice = await alice.openTimeline(chat);
    final atBob = await bob.openTimeline(chat);
    await atAlice.attachments.send([
      NewAttachment(
        kind: AttachmentKind.file,
        name: '$marker.txt',
        bytes: Stream.value(utf8.encode('$marker inside ' * 100000)),
      ),
    ]);
    final received = await attachment(atBob, '$marker.txt');
    final file = await atBob.attachments.load(received.id, full);
    expect(utf8.decode(await file!.read(0, 25)), marker);

    List<String> found(Storage storage) => [
      for (final file in storage.directory.listSync().whereType<File>())
        for (final needle in [marker, 'SQLite format 3'])
          if (latin1.decode(file.readAsBytesSync()).contains(needle))
            '$needle in ${file.path}',
    ];
    // The files as they are while the app is running.
    final killed = storage.snapshot();
    storages.add(killed);
    expect(found(killed), isEmpty);
    // Control: it is there behind the encryption.
    expect(await killed.dump(), contains('$marker inside'));
    await bob.close();
    accounts.remove(bob);
    expect(found(storage), isEmpty);
  });
}
