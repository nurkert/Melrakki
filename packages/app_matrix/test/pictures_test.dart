// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert' hide Codec;
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/matchers.dart';
import 'support/pictures.dart';

void main() {
  test('a picture is drawn again without what was hidden in it', () async {
    final file = base64Decode(pictureWithPlace);
    expect(latin1.decode(file), contains(hiddenPlace));
    final drawn = await redrawnPicture(file);
    expect(latin1.decode(drawn), isNot(contains(hiddenPlace)));
    final codec = await instantiateImageCodec(drawn);
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (640, 427));
    final pixels = (await image.toByteData())!;
    expect(pixels.getUint32(0), 0x208040FF);
    image.dispose();
    codec.dispose();
  });

  test('a small one keeps its size', () async {
    final drawn = await redrawnPicture(
      base64Decode(pictureWithPlace),
      longest: 1000,
    );
    final codec = await instantiateImageCodec(drawn);
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (900, 600));
    image.dispose();
    codec.dispose();
  });

  test('neither nonsense nor a picture that is too large', () async {
    for (final file in [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('no picture')),
      base64Decode(hugePicture),
    ]) {
      await expectLater(
        redrawnPicture(file),
        failsBecause(RefusalReason.invalidInput),
      );
    }
  });

  Future<Uint8List> bytesOf(NewAttachment file) async =>
      Uint8List.fromList(await file.bytes.expand((chunk) => chunk).toList());

  /// Two halves of different colours, so that a wrong direction shows.
  img.Image halves(int width, int height) {
    final image = img.Image(width: width, height: height);
    for (final pixel in image) {
      pixel.x < width ~/ 2 ? pixel.setRgb(255, 0, 0) : pixel.setRgb(0, 0, 255);
    }
    return image;
  }

  img.ExifData hidden({int orientation = 1}) {
    final exif = img.ExifData();
    exif.imageIfd['ImageDescription'] = hiddenPlace;
    exif.imageIfd['Model'] = 'invented device';
    exif.imageIfd.orientation = orientation;
    return exif;
  }

  Matcher saysNothing() => allOf(
    isNot(contains(hiddenPlace)),
    isNot(contains('invented device')),
    isNot(contains('Exif')),
  );

  group('to send', () {
    test('a photo is turned upright and says nothing else', () async {
      final photo = halves(400, 200)..exif = hidden(orientation: 6);
      final file = img.encodeJpg(photo);
      expect(latin1.decode(file), contains(hiddenPlace));
      for (final size in PictureSize.values) {
        final sent = await preparedPicture(file, name: 'IMG_1.JPG', size: size);
        expect((sent.width, sent.height), (200, 400));
        expect(sent.isCleaned, isTrue);
        expect(sent.name, 'IMG_1.JPG');
        final bytes = await bytesOf(sent);
        expect(latin1.decode(bytes), saysNothing());
        final drawn = img.decodeJpg(bytes)!;
        expect((drawn.width, drawn.height), (200, 400));
        expect(drawn.getPixel(100, 20).r, greaterThan(200));
        expect(drawn.getPixel(100, 380).b, greaterThan(200));
      }
    });

    test('a large photo shrinks, and has a small preview', () async {
      final file = img.encodeJpg(halves(4000, 3000));
      for (final (size, width) in [
        (PictureSize.small, 1280),
        (PictureSize.normal, 2560),
        (PictureSize.original, 4000),
      ]) {
        final sent = await preparedPicture(file, name: 'x.jpg', size: size);
        expect((sent.width, sent.height), (width, width * 3 ~/ 4));
        expect((sent.preview!.width, sent.preview!.height), (800, 600));
        expect(img.decodeJpg(sent.preview!.bytes)!.width, 800);
        final colours = await blurhashPicture(sent.blurhash!);
        expect((colours.width, colours.height), (32, 32));
        colours.dispose();
      }
    });

    test('a picture with holes keeps them', () async {
      final image = img.Image(width: 50, height: 40, numChannels: 4);
      image.setPixelRgba(10, 10, 255, 0, 0, 255);
      for (final size in PictureSize.values) {
        final sent = await preparedPicture(
          img.encodePng(image),
          name: 'logo.png',
          size: size,
        );
        final drawn = img.decodePng(await bytesOf(sent))!;
        expect(drawn.getPixel(0, 0).a, 0);
        expect(drawn.getPixel(10, 10).a, 255);
      }
    });

    test('a comment in a PNG is gone', () async {
      final sent = await preparedPicture(
        base64Decode(pictureWithPlace),
        name: 'x.png',
        size: PictureSize.original,
      );
      expect((sent.width, sent.height, sent.name), (900, 600, 'x.png'));
      expect(latin1.decode(await bytesOf(sent)), saysNothing());
    });

    for (final type in ['gif', 'webp']) {
      test('an animated $type keeps every frame and its time', () async {
        final film = img.Image(width: 60, height: 40)
          ..loopCount = 3
          ..frameDuration = 100;
        img.fill(film, color: img.ColorRgb8(255, 0, 0));
        for (var i = 1; i < 5; i++) {
          final frame = img.Image(width: 60, height: 40)
            ..frameDuration = 100 * (i + 1);
          img.fill(frame, color: img.ColorRgb8(0, 50 * i, 255));
          film.addFrame(frame);
        }
        film.exif = hidden();
        var file = type == 'gif' ? img.encodeGif(film) : img.encodeWebP(film);
        if (type == 'gif') {
          // A comment, before the end of the file.
          file = Uint8List.fromList([
            ...file.sublist(0, file.length - 1),
            0x21,
            0xFE,
            hiddenPlace.length,
            ...latin1.encode(hiddenPlace),
            0,
            0x3B,
          ]);
        }
        expect(latin1.decode(file), contains(hiddenPlace));
        final sent = await preparedPicture(file, name: 'film.$type');
        final bytes = await bytesOf(sent);
        expect(latin1.decode(bytes), saysNothing());
        expect((sent.width, sent.height, sent.name), (60, 40, 'film.$type'));
        final codec = await instantiateImageCodec(bytes);
        expect(codec.frameCount, 5);
        final before = await instantiateImageCodec(file);
        expect(codec.repetitionCount, before.repetitionCount);
        expect(codec.repetitionCount, greaterThan(0));
        before.dispose();
        for (var i = 0; i < 5; i++) {
          final frame = await codec.getNextFrame();
          expect(frame.duration.inMilliseconds, 100 * (i + 1));
          final pixels = (await frame.image.toByteData())!;
          expect(pixels.getUint8(2), i == 0 ? lessThan(40) : greaterThan(215));
          expect(pixels.getUint8(1), closeTo(50 * i, 25));
          frame.image.dispose();
        }
        codec.dispose();
      });
    }

    test('a film keeps no colours that nobody can see', () async {
      final film = img.Image(width: 64, height: 64, numChannels: 4)
        ..frameDuration = 100;
      film.addFrame(
        img.Image(width: 64, height: 64, numChannels: 4)..frameDuration = 100,
      );
      for (final frame in film.frames) {
        for (final p in frame) {
          p.setRgba(250, 0, 0, p.x < 32 ? 0 : 255);
        }
      }
      final sent = await preparedPicture(img.encodeWebP(film), name: 'x.webp');
      final bytes = await bytesOf(sent);
      final preview = sent.preview?.bytes;
      for (final frame in [
        ...img.decodeWebP(bytes)!.frames,
        if (preview != null) img.decodePng(preview)!,
      ]) {
        expect(frame.getPixel(48, 32).r, greaterThan(200));
        final hidden = frame.getPixel(8, 32);
        expect((hidden.r, hidden.g, hidden.b, hidden.a), (0, 0, 0, 0));
      }
    });

    test('nor one that is only in its table', () async {
      const text = 'invented place 12.34 N, dev';
      final film = img.Image(width: 20, height: 20, withPalette: true);
      film.addFrame(img.Image.from(film));
      for (final frame in film.frames) {
        final palette = frame.palette!..setRgb(1, 250, 0, 0);
        for (var i = 0; i < text.length; i += 3) {
          final [r, g, b] = text.codeUnits.sublist(i, i + 3);
          palette.setRgb(100 + i ~/ 3, r, g, b);
        }
        for (final p in frame) {
          p.index = 1;
        }
      }
      final file = img.encodeGif(film);
      expect(latin1.decode(file), contains(text));
      final bytes = await bytesOf(await preparedPicture(file, name: 'x.gif'));
      expect(latin1.decode(bytes), isNot(contains(text)));
      for (final frame in img.decodeGif(bytes)!.frames) {
        final p = frame.getPixel(5, 5);
        expect((p.r, p.g, p.b), (250, 0, 0));
      }
    });

    test('one that cannot be cleaned is refused, with the reason', () async {
      Future<void> refuses(List<int> file, RefusalReason reason) => expectLater(
        preparedPicture(Uint8List.fromList(file), name: 'x'),
        failsBecause(reason),
      );
      await refuses(utf8.encode('<svg/>'), RefusalReason.invalidInput);
      await refuses([], RefusalReason.invalidInput);
      await refuses(base64Decode(hugePicture), RefusalReason.tooLong);
      await refuses(
        Uint8List(50000001)..setAll(0, [0xFF, 0xD8, 0xFF]),
        RefusalReason.tooLong,
      );
      await refuses([
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        ...Uint8List(100),
      ], RefusalReason.notSupported);
      // As HEIC where the system has no decoder for it.
      await refuses([
        0,
        0,
        0,
        24,
        ...latin1.encode('ftypheic'),
        ...Uint8List(100),
      ], RefusalReason.notSupported);
    });

    test('the name ends as the file is', () async {
      final photo = img.encodePng(halves(20, 20));
      Future<String> name(String given) async => (await preparedPicture(
        photo,
        name: given,
        size: PictureSize.small,
      )).name;
      expect(await name('/tmp/IMG.HEIC'), 'IMG.jpg');
      expect(await name('a.b.jpeg'), 'a.b.jpeg');
      expect(await name(''), 'picture.jpg');
    });
  });

  group('a received sticker, to send', () {
    Future<NewSticker> prepared(List<int> file) => preparedSticker(
      _File(Uint8List.fromList(file), AttachmentKind.picture),
      name: 'A fox',
    );

    test('is drawn again, small, and keeps its holes', () async {
      final fox = img.Image(width: 1000, height: 600, numChannels: 4)
        ..textData = {'maker': hiddenPlace};
      img.fillCircle(
        fox,
        x: 500,
        y: 300,
        radius: 200,
        color: img.ColorRgba8(250, 0, 0, 255),
      );
      final file = img.encodePng(fox);
      expect(latin1.decode(file), contains(hiddenPlace));
      final sticker = await prepared(file);
      final NewSticker(:name, :picture) = sticker;
      expect(name, 'A fox');
      expect((picture.width, picture.height), (512, 308));
      expect(picture.isCleaned, isTrue);
      expect(
        (picture.name, picture.preview, picture.blurhash),
        ('', null, null),
      );
      final bytes = await bytesOf(picture);
      expect(latin1.decode(bytes), saysNothing());
      final drawn = img.decodePng(bytes)!;
      expect(drawn.getPixel(2, 2).a, 0);
      expect(drawn.getPixel(256, 154).r, greaterThan(200));
    });

    test('that moves keeps its frames, without what is hidden', () async {
      final film = img.Image(width: 64, height: 64, numChannels: 4)
        ..frameDuration = 100
        ..exif = hidden();
      for (var i = 1; i < 4; i++) {
        final frame = img.Image(width: 64, height: 64, numChannels: 4)
          ..frameDuration = 100;
        img.fill(frame, color: img.ColorRgba8(60 * i, 0, 0, 255));
        film.addFrame(frame);
      }
      final file = img.encodeWebP(film);
      expect(latin1.decode(file), contains(hiddenPlace));
      final bytes = await bytesOf((await prepared(file)).picture);
      expect(latin1.decode(bytes), saysNothing());
      expect(img.decodeWebP(bytes)!.numFrames, 4);
    });

    test('is refused where it cannot be cleaned, or is a trap', () async {
      for (final (file, reason) in [
        (utf8.encode('<svg/>'), RefusalReason.invalidInput),
        (base64Decode(hugePicture), RefusalReason.tooLong),
        // Few bytes, and frames of 16 MB each or more.
        (emptyFilm(2001, 2000), RefusalReason.tooLong),
        (emptyFilm(10000, 10000), RefusalReason.tooLong),
        // More frames than fit into memory together.
        (emptyFilm(2000, 2000, frames: 16), RefusalReason.notSupported),
      ]) {
        await expectLater(prepared(file), failsBecause(reason));
      }
      final moving = img.Image(width: 8, height: 8)..frameDuration = 100;
      moving.addFrame(img.Image(width: 8, height: 8)..frameDuration = 100);
      await expectLater(
        prepared(img.encodePng(moving)),
        failsBecause(RefusalReason.notSupported),
      );
      await expectLater(
        preparedSticker(_File(Uint8List(9), AttachmentKind.file), name: ''),
        failsBecause(RefusalReason.invalidInput),
      );
    });
  });

  test('no colours come from what is no blurhash', () async {
    for (final text in ['', 'x', '~' * 100000, 'LEHV6nWB2yk8pyo0adR*.7kCMdn']) {
      await expectLater(
        blurhashPicture(text),
        failsBecause(RefusalReason.invalidInput),
      );
    }
  });

  test('a received picture is opened only if it is one', () async {
    final photo = img.encodeJpg(halves(400, 200));
    final codec = await openPicture(
      _File(photo, AttachmentKind.picture),
      longest: 100,
    );
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (100, 50));
    image.dispose();
    codec.dispose();
    for (final file in [
      _File(photo, AttachmentKind.file),
      _File(base64Decode(hugePicture), AttachmentKind.picture),
      _File(Uint8List(5), AttachmentKind.picture),
      // Few bytes, and frames that would take 400 MB each.
      _File(emptyFilm(10000, 10000), AttachmentKind.picture),
      _File(emptyFilm(2001, 2000), AttachmentKind.picture),
    ]) {
      await expectLater(
        openPicture(file, longest: 100),
        failsBecause(RefusalReason.invalidInput),
      );
    }
  });

  test('an own picture is shown whenever it can be sent clean', () async {
    // Both are more than is opened from a stranger.
    final film = _File(emptyFilm(2100, 2000), AttachmentKind.picture);
    final photo = _File(
      img.encodePng(img.Image(width: 5100, height: 5000, numChannels: 1)),
      AttachmentKind.picture,
    );
    for (final (file, isFilm, height) in [
      (film, true, 95),
      (photo, false, 99),
    ]) {
      await expectLater(
        openPicture(file, longest: 100),
        failsBecause(RefusalReason.invalidInput),
      );
      final own = await ownPicture(file, longest: 100);
      expect((own.isMoving, own.image.width), (isFilm, 100));
      expect(own.image.height, closeTo(height, 1));
      own.image.dispose();
    }
    await expectLater(
      ownPicture(_File(Uint8List(5), AttachmentKind.picture), longest: 100),
      failsBecause(RefusalReason.invalidInput),
    );
  });

  test('a film that is left while it opens keeps nobody waiting', () async {
    final film = _File(emptyFilm(1500, 1500), AttachmentKind.picture);
    for (var i = 0; i < 20; i++) {
      final codec = await openPicture(film, longest: 1500);
      final frame = codec.getNextFrame();
      codec
        ..dispose()
        ..dispose();
      (await frame.timeout(const Duration(seconds: 10))).image.dispose();
      expect(isOpeningPicture, isFalse);
    }
  });

  test(
    'one that fails, or many that are left at once, keep nobody waiting',
    () async {
      final film = emptyFilm(1000, 1000, frames: 3);
      final cut = _File(
        Uint8List.sublistView(film, 0, film.length ~/ 2),
        AttachmentKind.picture,
      );
      final codecs = <Codec>[];
      for (final file in [
        for (var i = 0; i < 6; i++) ...[
          cut,
          _File(film, AttachmentKind.picture),
        ],
      ]) {
        try {
          codecs.add(await openPicture(file, longest: 64));
        } on AccountException {
          // It could not even be opened.
        }
      }
      final frames = <Future<void>>[
        for (final codec in codecs)
          for (var i = 0; i < 3; i++)
            codec.getNextFrame().then(
              (f) => f.image.dispose(),
              onError: (_) {},
            ),
      ];
      for (final codec in codecs) {
        codec.dispose();
      }
      await Future.wait(frames).timeout(const Duration(seconds: 20));
      expect(isOpeningPicture, isFalse);
      // Neither is a file that cannot be read any more.
      final gone = _File(
        film,
        AttachmentKind.picture,
        onRead: () =>
            throw const AccountException.refused(RefusalReason.notFound),
      );
      await expectLater(openPicture(gone, longest: 64), throwsA(anything));
      expect(isOpeningPicture, isFalse);
    },
  );

  test('the frames of a film are as small as they are asked for', () async {
    final codec = await openPicture(
      _File(emptyFilm(2000, 1000, frames: 3), AttachmentKind.picture),
      longest: 256,
    );
    for (var i = 0; i < 4; i++) {
      final frame = await codec.getNextFrame();
      expect((frame.image.width, frame.image.height), (256, 128));
      frame.image.dispose();
    }
    codec.dispose();
  });

  test('a film is opened, and one picture after the other', () async {
    var reading = 0;
    var most = 0;
    final file = _File(
      emptyFilm(2000, 2000),
      AttachmentKind.picture,
      onRead: () async {
        most = max(most, ++reading);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        reading--;
      },
    );
    final codecs = await Future.wait([
      for (var i = 0; i < 4; i++) openPicture(file, longest: 100),
    ]);
    expect(most, 1);
    codecs.first.dispose();
    await expectLater(codecs.first.getNextFrame(), throwsStateError);
    for (final codec in codecs.skip(1)) {
      expect(codec.frameCount, 2);
      (await codec.getNextFrame()).image.dispose();
      codec.dispose();
    }
  });
}

final class _File implements AttachmentFile {
  _File(this._bytes, this.kind, {this._onRead});

  final Future<void> Function()? _onRead;

  final Uint8List _bytes;
  @override
  final AttachmentKind kind;

  @override
  String? get type => null;
  @override
  int get size => _bytes.length;
  @override
  Future<Uint8List> read(int start, int length) async =>
      Uint8List.sublistView(_bytes, start, start + length);
  @override
  Future<Uint8List> readAll() async {
    await _onRead?.call();
    return _bytes;
  }
}

/// A GIF of frames with one pixel each, on a canvas of any size.
Uint8List emptyFilm(int width, int height, {int frames = 2}) {
  const frame = [
    ...[0x21, 0xF9, 4, 0, 10, 0, 0, 0],
    ...[0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0],
    ...[2, 2, 0x44, 1, 0],
  ];
  return Uint8List.fromList([
    ...latin1.encode('GIF89a'),
    ...[width % 256, width ~/ 256, height % 256, height ~/ 256],
    ...[0x80, 0, 0],
    ...[0, 0, 0, 255, 255, 255],
    for (var i = 0; i < frames; i++) ...frame,
    0x3B,
  ]);
}
