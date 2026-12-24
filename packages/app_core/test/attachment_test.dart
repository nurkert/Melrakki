// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  group('a file name', () {
    test('keeps its extension, whatever comes before', () {
      expect(cleanFileName('report.pdf'), 'report.pdf');
      expect(cleanFileName('/some/folder/report.pdf'), 'report.pdf');
      expect(cleanFileName(r'..\..\report.pdf'), 'report.pdf');
      final long = cleanFileName('${'x' * 300}.tar.gz');
      expect(long.runes, hasLength(100));
      expect(long, endsWith('.tar.gz'));
      expect(long, contains('…'));
    });

    test('has no gap that pushes the extension out of sight', () {
      for (final blank in [' ', '\u3164', '\u2800', '\u115F', '\uFFA0']) {
        expect(
          cleanFileName('invoice.pdf${blank * 60}.exe'),
          'invoice.pdf.exe',
          reason: blank.runes.single.toRadixString(16),
        );
        expect(cleanFileName('a${blank * 60}b.pdf'), 'a b.pdf');
        expect(cleanFileName('a${'$blank\u200D' * 30}b.pdf'), 'a b.pdf');
      }
      for (final hidden in ['\u034F', '\u{E0101}', '\u200D', '\uFE0F']) {
        expect(cleanFileName('a${hidden * 60}.exe'), 'a.exe');
      }
    });

    test('keeps emoji and scripts whole', () {
      const flag =
          '\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}';
      for (final name in [
        '\u2764\uFE0F\u200D\u{1F525} \u2764\uFE0F.jpg',
        '$flag.png',
        '\u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645.txt',
        '\u845B\u{E0100}.txt',
      ]) {
        expect(cleanFileName(name), name);
      }
    });

    test('has nothing that a file system or a reader stumbles over', () {
      expect(cleanFileName('a:b*c?.txt'), 'a_b_c_.txt');
      expect(cleanFileName('.hidden'), 'hidden');
      expect(cleanFileName('name.txt. '), 'name.txt');
      expect(cleanFileName('a\u202Etxt.exe'), isNot(contains('\u202E')));
      for (final nothing in ['', '.', '..', '/', 'a/', '\u200B']) {
        expect(cleanFileName(nothing), '', reason: nothing);
      }
    });
  });

  AttachmentContent file(
    AttachmentKind kind, {
    int? size,
    bool hasPreview = false,
    String caption = '',
  }) => AttachmentContent(
    kind: kind,
    name: 'x',
    size: size,
    hasPreview: hasPreview,
    caption: caption,
  );

  test('only small pictures and voice messages load unasked', () {
    bool full(AttachmentKind kind, int? size) =>
        loadsUnasked(file(kind, size: size), AttachmentPart.full);
    expect(full(AttachmentKind.picture, largestUnasked), isTrue);
    expect(full(AttachmentKind.voice, 1), isTrue);
    expect(full(AttachmentKind.picture, largestUnasked + 1), isFalse);
    expect(full(AttachmentKind.picture, null), isFalse);
    expect(full(AttachmentKind.video, 1), isFalse);
    expect(full(AttachmentKind.sound, 1), isFalse);
    expect(full(AttachmentKind.file, 1), isFalse);
    for (final has in [true, false]) {
      expect(
        loadsUnasked(
          file(AttachmentKind.video, hasPreview: has),
          AttachmentPart.preview,
        ),
        has,
      );
    }
  });

  test('contents are equal if everything in them is', () {
    AttachmentContent content({int size = 1, int loud = 2}) =>
        AttachmentContent(
          kind: AttachmentKind.voice,
          name: 'x',
          size: size,
          waveform: [1, loud],
        );
    expect(content(), content());
    expect(content().hashCode, content().hashCode);
    expect(content(), isNot(content(size: 2)));
    expect(content(), isNot(content(loud: 3)));
    expect(content().withCaption('y').withCaption(''), content());
    expect(() => content().waveform.add(1), throwsUnsupportedError);
    const progress = AttachmentProgress(1, 2);
    expect(AttachmentProgress(progress.done, 2), progress);
    expect(AttachmentProgress(progress.done, 2).hashCode, progress.hashCode);
    expect(progress, isNot(const AttachmentProgress(1, null)));
  });

  test('pictures one after the other are an album', () {
    final start = DateTime.utc(2026);
    Message message(
      MessageContent content, {
      int seconds = 0,
      String sender = '@a:b',
      MessageReference? replyTo,
    }) => Message(
      id: '$seconds$sender',
      senderId: sender,
      senderName: 'A',
      time: start.add(Duration(seconds: seconds)),
      content: content,
      protection: Protection.confirmed,
      replyTo: replyTo,
    );
    final picture = file(AttachmentKind.picture);
    final first = message(file(AttachmentKind.picture, caption: 'words'));
    expect(continuesAlbum(first, message(picture, seconds: 60)), isTrue);
    expect(
      continuesAlbum(first, message(file(AttachmentKind.video), seconds: 1)),
      isTrue,
    );
    for (final other in [
      message(picture, seconds: 61),
      message(picture, sender: '@c:d'),
      message(file(AttachmentKind.picture, caption: 'new')),
      message(file(AttachmentKind.file)),
      message(const TextContent('x')),
      message(
        picture,
        replyTo: const MessageReference('x', ReferenceState.missing),
      ),
    ]) {
      expect(continuesAlbum(first, other), isFalse);
    }
  });
}
