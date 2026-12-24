// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/attachment_event.dart';
import 'package:app_matrix/src/blurhash.dart';
import 'package:app_matrix/src/media_types.dart';
import 'package:flutter_test/flutter_test.dart';

const address = 'mxc://example.test/abc';
const secret = {
  'url': address,
  'key': {'k': 'a2V5'},
  'iv': 'aXY',
  'hashes': {'sha256': 'aGFzaA'},
};

/// What a sender can claim about a file, and what is made of it.
void main() {
  AttachmentContent? read(
    Map<String, Object?> content, {
    bool isEncrypted = false,
  }) => attachmentIn(content, isChatEncrypted: isEncrypted);

  test('everything an honest sender says', () {
    expect(
      read({
        'msgtype': 'm.image',
        'body': 'Look!',
        'filename': 'sea.jpg',
        'url': address,
        'info': {
          'mimetype': 'image/jpg',
          'size': 1234,
          'w': 40,
          'h': 30.0,
          'xyz.amorgan.blurhash': 'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
        },
      }),
      AttachmentContent(
        kind: AttachmentKind.picture,
        name: 'sea.jpg',
        caption: 'Look!',
        type: 'image/jpeg',
        size: 1234,
        width: 40,
        height: 30,
        hasPreview: true,
        blurhash: 'LEHV6nWB2yk8pyo0adR*.7kCMdnj',
      ),
    );
  });

  test('a voice message, with the marks of other apps', () {
    for (final mark in ['org.matrix.msc3245.voice', 'm.voice']) {
      final content = read({
        'msgtype': 'm.audio',
        'body': 'Voice message.ogg',
        'info': {'mimetype': 'audio/ogg; codecs=opus', 'size': 9},
        'org.matrix.msc1767.audio': {
          'duration': 61000,
          'waveform': [0, 5000, -3, 'x', double.nan, 700],
        },
        mark: <String, Object?>{},
      })!;
      expect(content.kind, AttachmentKind.voice);
      expect(content.type, 'audio/ogg');
      expect(content.caption, '');
      expect(content.duration, const Duration(seconds: 61));
      expect(content.waveform, [0, 1024, 0, 0, 0, 700]);
    }
  });

  test('a waveform without end is cut to a few values', () {
    final content = read({
      'msgtype': 'm.audio',
      'body': 'x',
      'm.voice': <String, Object?>{},
      'org.matrix.msc1767.audio': {
        'waveform': List.generate(1000000, (i) => i ~/ 1000),
      },
    })!;
    expect(content.waveform, hasLength(120));
    expect(content.waveform.first, 0);
    expect(content.waveform.last, greaterThan(980));
  });

  test('absurd claims are left out', () {
    for (final wrong in <Object?>[
      -1,
      1e300,
      double.infinity,
      double.nan,
      '5',
      true,
      <Object?>[],
    ]) {
      final content = read({
        'msgtype': 'm.video',
        'body': 'x.mp4',
        'info': {'w': wrong, 'h': 10, 'size': wrong, 'duration': wrong},
      })!;
      expect(
        (content.width, content.height, content.size, content.duration),
        (null, null, null, null),
        reason: '$wrong',
      );
    }
    for (final (w, h) in [(0, 10), (60000, 60000), (10, null)]) {
      final content = read({
        'msgtype': 'm.image',
        'body': 'x',
        'info': {'w': w, 'h': h},
      })!;
      expect((content.width, content.height), (null, null));
    }
  });

  test('nothing of any shape makes it fail', () {
    const wrong = <Object?>[null, 7, 'x', <Object?>[], <String, Object?>{}];
    for (final value in wrong) {
      for (final key in [
        'body',
        'filename',
        'url',
        'file',
        'info',
        'org.matrix.msc1767.audio',
      ]) {
        final content = {
          'msgtype': 'm.audio',
          'm.voice': 1,
          'body': 'x',
          'url': address,
          key: value,
        };
        expect(read(content), isNotNull);
        for (final part in AttachmentPart.values) {
          remotePart(content, part);
        }
      }
      for (final key in ['url', 'key', 'iv', 'hashes']) {
        // A key or a start of another length is refused when it is used.
        if (key == 'iv' && value == 'x') continue;
        expect(
          remotePart({
            'msgtype': 'm.file',
            'file': {...secret, key: value},
          }, AttachmentPart.full),
          isNull,
        );
      }
    }
  });

  test('names lose their path, marks and everything that hides the end', () {
    String name(String body) => read({'msgtype': 'm.file', 'body': body})!.name;
    expect(name('../../etc/passwd'), 'passwd');
    expect(name(r'C:\Windows\evil.exe'), 'evil.exe');
    expect(name('photo\u202Egpj.exe'), isNot(contains('\u202E')));
    expect(name('a\nb.txt'), isNot(contains('\n')));
    expect(name('..'), '');
    expect(name('${'a' * 5000}.jpg.exe'), endsWith('.jpg.exe'));
    expect(name('${'a' * 5000}.jpg.exe').length, lessThanOrEqualTo(100));
  });

  test('a picture made of code, or a page, is only a file', () {
    for (final type in ['image/svg+xml', 'text/html', 'image/avif', 'x']) {
      final content = read({
        'msgtype': 'm.image',
        'body': 'x',
        'info': {'mimetype': type},
      })!;
      expect((content.kind, content.type), (AttachmentKind.file, null));
    }
  });

  test('a file that is not encrypted in an encrypted chat is marked', () {
    final plain = {'msgtype': 'm.image', 'body': 'x', 'url': address};
    expect(read(plain, isEncrypted: true)!.cameUnencrypted, isTrue);
    expect(read(plain)!.cameUnencrypted, isFalse);
    final hidden = {'msgtype': 'm.image', 'body': 'x', 'file': secret};
    expect(read(hidden, isEncrypted: true)!.cameUnencrypted, isFalse);
    // Only the preview, which loads without a click.
    for (final type in ['m.image', 'm.video', 'm.file']) {
      final preview = {
        'msgtype': type,
        'body': 'x',
        'info': {'thumbnail_url': address},
      };
      final content = read(preview, isEncrypted: true)!;
      expect((content.hasPreview, content.cameUnencrypted), (true, true));
      expect(read(preview)!.cameUnencrypted, isFalse);
    }
  });

  test('a preview beside an encrypted file has to be encrypted too', () {
    Map<String, Object?> content(Map<String, Object?> info) => {
      'msgtype': 'm.video',
      'body': 'x',
      'file': secret,
      'info': info,
    };
    expect(read(content({'thumbnail_url': address}))!.hasPreview, isFalse);
    expect(read(content({'thumbnail_file': secret}))!.hasPreview, isTrue);
  });

  test('only addresses of files on a Matrix server are asked for', () {
    for (final url in [
      'https://example.test/x',
      'mxc://example.test/a/b',
      'mxc://example.test/',
      'mxc:///abc',
      'mxc://user@example.test/abc',
      'mxc://example.test/abc?x=1',
      'mxc://example.test/abc#x',
      'mxc://./config',
      'mxc://../config',
      'mxc://%2e%2e/config',
      'mxc://..:80/config',
      'mxc://a..b/config',
    ]) {
      final content = {'msgtype': 'm.image', 'body': 'x', 'url': url};
      expect(remotePart(content, AttachmentPart.full), isNull, reason: url);
      expect(read(content)!.hasPreview, isFalse);
    }
  });

  test('a blurhash has as many letters as it says, all of them known', () {
    String? hash(String text) => read({
      'msgtype': 'm.image',
      'body': 'x',
      'info': {'blurhash': text},
    })!.blurhash;
    expect(hash('LEHV6nWB2yk8pyo0adR*.7kCMdnj'), isNotNull);
    expect(hash('LEHV6nWB2yk8pyo0adR*.7kCMdn'), isNull);
    expect(hash('LEHV6nWB2yk8pyo0adR*.7kCMdnö'), isNull);
    expect(hash(''), isNull);
    expect(hash('~' * 100000), isNull);
    expect(hash('~${'0' * 43}'), isNull); // 2 x 10 parts
    // Of all first letters and lengths only the 81 that fit, and none of them
    // is a surprise for the library.
    var count = 0;
    for (var letter = 0x21; letter < 0x7F; letter++) {
      for (var length = 0; length < 200; length++) {
        for (final filler in ['0', '~']) {
          final text = '${String.fromCharCode(letter)}${filler * length}';
          if (hash(text) == null) continue;
          count++;
          expect(decodeBlurhash(text, 4), hasLength(4 * 4 * 4));
        }
      }
    }
    expect(count, 2 * 81);
    for (final text in ['', '~' * 100000, '000001x']) {
      expect(() => decodeBlurhash(text, 4), throwsFormatException);
    }
  });

  test('the caption is an own text, also after a change', () {
    final content = {'msgtype': 'm.image', 'body': 'x.png', 'url': address};
    final changed = withCaption(content, 'Words');
    expect(changed, {
      'msgtype': 'm.image',
      'url': address,
      'filename': 'x.png',
      'body': 'Words',
    });
    expect(captionIn(changed), 'Words');
    expect(captionIn(withCaption(changed, ' ')), '');
  });

  group('the first bytes say what a file is', () {
    ({AttachmentKind kind, String? type}) look(
      List<int> start, [
      AttachmentKind kind = AttachmentKind.picture,
    ]) => typeOf(Uint8List.fromList(start), kind);
    List<int> container(String brand) => [
      0,
      0,
      0,
      24,
      ...latin1.encode('ftyp$brand'),
    ];

    test('of every kind that is shown', () {
      for (final (start, type) in <(List<int>, String)>[
        ([0xFF, 0xD8, 0xFF, 0xE1], 'image/jpeg'),
        (latin1.encode('\x89PNG\r\n\x1A\n'), 'image/png'),
        (latin1.encode('GIF89a'), 'image/gif'),
        (latin1.encode('RIFF1234WEBP'), 'image/webp'),
        (container('heic'), 'image/heic'),
        (container('mif1'), 'image/heic'),
      ]) {
        expect(look(start), (kind: AttachmentKind.picture, type: type));
        expect(look(start, AttachmentKind.voice).kind, AttachmentKind.file);
      }
      for (final (start, type) in <(List<int>, String)>[
        (latin1.encode('OggS'), 'audio/ogg'),
        (latin1.encode('ID3'), 'audio/mpeg'),
        ([0xFF, 0xFB, 0x90], 'audio/mpeg'),
        ([0xFF, 0xF1], 'audio/aac'),
        (latin1.encode('fLaC'), 'audio/flac'),
        (latin1.encode('RIFF1234WAVE'), 'audio/wav'),
        (container('M4A '), 'audio/mp4'),
        (container('isom'), 'video/mp4'),
        (container('qt  '), 'video/quicktime'),
        (container('3gp4'), 'video/3gpp'),
        ([0x1A, 0x45, 0xDF, 0xA3], 'video/webm'),
      ]) {
        expect(look(start, AttachmentKind.video), (
          kind: AttachmentKind.video,
          type: type,
        ));
        expect(look(start).kind, AttachmentKind.file);
      }
    });

    test('and everything else is only a file', () {
      for (final start in <List<int>>[
        [],
        latin1.encode('<svg xmlns='),
        latin1.encode('<!DOCTYPE ht'),
        latin1.encode('%PDF-1.7'),
        latin1.encode('RIFF1234XXXX'),
        container('avif'),
      ]) {
        for (final kind in AttachmentKind.values) {
          expect(look(start, kind).kind, AttachmentKind.file);
        }
      }
    });
  });
}
