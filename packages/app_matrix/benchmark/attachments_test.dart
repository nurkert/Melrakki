// SPDX-License-Identifier: AGPL-3.0-or-later
// Prints measured values. Run by hand, on a computer with nothing else to do:
// flutter test benchmark/attachments_test.dart
// ignore_for_file: avoid_print
@Timeout(Duration(minutes: 20))
library;

import 'dart:async';
import 'dart:convert' hide Codec;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Codec, Image;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_matrix/src/file_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../test/support/fake_server.dart';
import '../test/support/storage.dart';

const mega = 1024 * 1024;

/// A server that keeps files on the disk, so that only the memory of the app is
/// measured.
final class _DiskServer extends http.BaseClient {
  _DiskServer(this._file);

  final File _file;
  final server = FakeServer();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.endsWith('/media/v3/upload')) {
      final sink = _file.openWrite();
      await sink.addStream(request.finalize());
      await sink.close();
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"content_uri":"mxc://example.test/a"}')),
        200,
      );
    }
    return path.contains('/media/download/')
        ? http.StreamedResponse(_file.openRead(), 200)
        : server.send(request);
  }
}

final class _Received implements AttachmentFile {
  _Received(this._file);

  final File _file;

  @override
  AttachmentKind get kind => AttachmentKind.picture;
  @override
  String? get type => null;
  @override
  int get size => _file.lengthSync();
  @override
  Future<Uint8List> read(int start, int length) => throw UnimplementedError();
  @override
  Future<Uint8List> readAll() => _file.readAsBytes();
}

/// The highest use of memory while [work] runs, above the one before.
Future<int> _growth(Future<void> Function() work) async {
  final before = ProcessInfo.currentRss;
  var most = before;
  final timer = Timer.periodic(const Duration(milliseconds: 2), (_) {
    final now = ProcessInfo.currentRss;
    if (now > most) most = now;
  });
  await work();
  timer.cancel();
  if (ProcessInfo.maxRss > most) most = ProcessInfo.maxRss;
  return (most - before) ~/ mega;
}

void main() {
  setUpAll(loadLibrary);

  // The memory of a process does not shrink: each of these in its own, with
  // --name, sending before loading. FOLDER keeps the file in between.
  final folder = Platform.environment['FOLDER'];
  for (final isEncrypted in [true, false]) {
    for (final size in [1, 20, 100]) {
      final what = '$size MB ${isEncrypted ? 'encrypted' : 'plain'}';
      final file = File('$folder/$what');
      final source = File('$folder/$what.json');

      Future<(ChatTimeline, MatrixAccount, Storage)> open(
        List<Map<String, Object?>> timeline,
      ) async {
        final network = _DiskServer(file);
        final storage = await Storage.temporary();
        final account = await storage.openAccount(httpClient: network);
        await account.signInTo(network.server);
        await account.receiveChat(
          network.server,
          timeline,
          state: [if (isEncrypted) encryption()],
        );
        return (await account.openTimeline(roomId), account, storage);
      }

      test('send $what', skip: folder == null, () async {
        final (timeline, account, storage) = await open([text('first')]);
        final time = Stopwatch()..start();
        late final int stored;
        final growth = await _growth(() async {
          await timeline.attachments.send([
            NewAttachment(
              kind: AttachmentKind.file,
              name: 'x.bin',
              bytes: Stream.fromIterable(
                Iterable.generate(size * 16, (_) => Uint8List(mega ~/ 16)),
              ),
            ),
          ]);
          stored = time.elapsedMilliseconds;
          await timeline.shows(
            (s) => s.messages.first.delivery == Delivery.sent,
          );
        });
        print(
          'send $what: stored after $stored ms, sent after '
          '${time.elapsedMilliseconds} ms, $growth MB of memory more',
        );
        await account.close();
        final rows = await storage.inspect(
          'matrix_files',
          (db) => db.query('files'),
        );
        source.writeAsStringSync(rows.single['source']! as String);
        storage.delete();
      });

      test('load $what', skip: folder == null, () async {
        final remote = jsonDecode(source.readAsStringSync());
        final (timeline, account, storage) = await open([
          event('m.room.message', {
            'msgtype': 'm.file',
            'body': 'x.bin',
            'info': {'size': size * mega},
            isEncrypted ? 'file' : 'url': remote,
          }),
        ]);
        final id = timeline.state.messages.single.id;
        final time = Stopwatch()..start();
        late final AttachmentFile loaded;
        final growth = await _growth(() async {
          loaded = (await timeline.attachments.load(id, AttachmentPart.full))!;
        });
        print(
          'load $what: ${time.elapsedMilliseconds} ms, '
          '$growth MB of memory more',
        );
        time.reset();
        for (var i = 0; i < 100; i++) {
          await loaded.read((size * mega * i) ~/ 100, 64 * 1024);
        }
        print('read 64 KB of $what: ${time.elapsedMicroseconds ~/ 100} us');
        await account.close();
        storage.delete();
      });
    }
  }

  // The largest that are opened, each in a process of its own as well.
  for (final (type, width, height) in [
    ('png', 5000, 5000),
    ('jpg', 8000, 6250),
    ('gif', 2000, 2000),
  ]) {
    test('open 6 received $type at once', skip: folder == null, () async {
      final file = File('$folder/$width.$type');
      if (!file.existsSync()) {
        // In the first run, which measures nothing.
        final image = img.Image(width: width, height: height);
        if (type == 'gif') image.addFrame(img.Image.from(image));
        file.writeAsBytesSync(img.encodeNamedImage(file.path, image)!);
        return;
      }
      final codecs = <Codec>[];
      final images = <Image>[];
      final growth = await _growth(() async {
        await Future.wait([
          for (var i = 0; i < 6; i++)
            () async {
              final codec = await openPicture(_Received(file), longest: 400);
              codecs.add(codec);
              images.add((await codec.getNextFrame()).image);
            }(),
        ]);
      });
      print(
        'open 6 $type of $width x $height: $growth MB of memory more, '
        'shown with ${images.first.width} x ${images.first.height}',
      );
      for (final image in images) {
        image.dispose();
      }
      for (final codec in codecs) {
        codec.dispose();
      }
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
