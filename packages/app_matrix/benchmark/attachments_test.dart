// SPDX-License-Identifier: AGPL-3.0-or-later
// Prints measured values. Run by hand, on a computer with nothing else to do:
// flutter test benchmark/attachments_test.dart
// ignore_for_file: avoid_print
@Timeout(Duration(minutes: 20))
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_matrix/src/file_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../test/support/fake_server.dart';
import '../test/support/storage.dart';

const mega = 1024 * 1024;

void main() {
  setUpAll(loadLibrary);

  String memory() =>
      '${ProcessInfo.currentRss ~/ mega} MB now, '
      '${ProcessInfo.maxRss ~/ mega} MB at most';

  for (final size in [1, 20, 100]) {
    test('$size MB in an encrypted chat', () async {
      final server = FakeServer();
      final storage = await Storage.temporary();
      final account = await storage.openAccount(httpClient: server);
      await account.signInTo(server);
      await account.receiveChat(server, [text('first')], state: [encryption()]);
      final timeline = await account.openTimeline(roomId);
      print('$size MB, before: ${memory()}');
      final time = Stopwatch()..start();
      await timeline.attachments.send([
        NewAttachment(
          kind: AttachmentKind.file,
          name: 'x.bin',
          bytes: Stream.fromIterable([
            for (var i = 0; i < size * 16; i++) Uint8List(mega ~/ 16),
          ]),
        ),
      ]);
      print('$size MB, stored: ${time.elapsedMilliseconds} ms, ${memory()}');
      await timeline.shows(
        (s) => s.messages.any((m) => m.delivery == Delivery.sent),
      );
      print('$size MB, sent: ${time.elapsedMilliseconds} ms, ${memory()}');
      final message = timeline.state.messages.first;
      final file = (await timeline.attachments.load(
        message.id,
        AttachmentPart.full,
      ))!;
      time.reset();
      for (var i = 0; i < 100; i++) {
        await file.read((size * mega * i) ~/ 100, 64 * 1024);
      }
      print('$size MB, 64 KB read: ${time.elapsedMicroseconds ~/ 100} us');
      await account.close();
      storage.delete();
    });
  }

  test('opening with 2 GB of files', () async {
    final storage = await Storage.temporary();
    final server = FakeServer();
    var account = await storage.openAccount(httpClient: server);
    await account.signInTo(server);
    await account.receiveChat(server, [text('first')]);
    await account.close();
    Future<void> measure(String what) async {
      final times = <int>[];
      for (var i = 0; i < 10; i++) {
        final time = Stopwatch()..start();
        account = await storage.openAccount(
          httpClient: server,
          fileBudget: FileStore.standardBudget * 2,
        );
        await account.openTimeline(roomId);
        times.add(time.elapsedMilliseconds);
        await account.close();
      }
      times.sort();
      print('$what: opened in ${times[5]} ms, at most ${times.last}');
    }

    await measure('no files');
    await storage.inspect('matrix_files', (db) async {
      final store = (await FileStore.open(db, budget: 4000 * mega))
        ..accountOf = () => userId;
      for (var i = 0; i < 1000; i++) {
        await store.add((
          chatId: roomId,
          messageId: '$i',
          part: AttachmentPart.full,
        ), Stream.value(Uint8List(2 * mega)));
      }
      await store.close();
    });
    await measure('1000 files, 2 GB');
    storage.delete();
  });

  test('preparing pictures', () async {
    final photo = img.Image(width: 4000, height: 3000);
    for (final pixel in photo) {
      final value = (pixel.x * pixel.y) ~/ 97 % 256;
      pixel.setRgb(value, 255 - value, (pixel.x + pixel.y) % 256);
    }
    final file = img.encodeJpg(photo, quality: 90);
    for (final size in PictureSize.values) {
      final time = Stopwatch()..start();
      final sent = await preparedPicture(file, name: 'x.jpg', size: size);
      final bytes = await sent.bytes.first;
      print(
        '${size.name}: ${time.elapsedMilliseconds} ms, '
        '${file.length ~/ 1000} KB to ${bytes.length ~/ 1000} KB',
      );
    }
    for (final type in ['gif', 'webp']) {
      final film = img.Image(width: 480, height: 270)..frameDuration = 50;
      for (var i = 1; i < 60; i++) {
        final frame = img.Image(width: 480, height: 270)..frameDuration = 50;
        img.fillCircle(
          frame,
          x: 8 * i,
          y: 100,
          radius: 60,
          color: img.ColorRgb8(255, 4 * i, 0),
        );
        film.addFrame(frame);
      }
      final file = type == 'gif' ? img.encodeGif(film) : img.encodeWebP(film);
      final time = Stopwatch()..start();
      final sent = await preparedPicture(file, name: 'x.$type');
      final bytes = await sent.bytes.first;
      print(
        '$type, 60 frames: ${time.elapsedMilliseconds} ms, '
        '${file.length ~/ 1000} KB to ${bytes.length ~/ 1000} KB',
      );
    }
  });
}
