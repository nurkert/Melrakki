// SPDX-License-Identifier: AGPL-3.0-or-later
/// Raw mail in, [RenderedMail] out, on an isolate of its own with a time limit.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:enough_mail/mime.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'blocks.dart';
import 'links.dart';
import 'sanitizer.dart';

const _maxImage = 10 << 20;
const _maxFallback = 64 << 10;

/// Reads [raw] without blocking the caller. A mail that is broken, or made to
/// keep the parser busy, comes back as source text.
/// [prepare] runs first on the new isolate; tests watch the parser with it.
Future<RenderedMail> renderMail(Uint8List raw,
    {Duration limit = const Duration(seconds: 5), @visibleForTesting void Function()? prepare}) async {
  final port = ReceivePort();
  final isolate = await Isolate.spawn(_worker, (port.sendPort, TransferableTypedData.fromList([raw]), prepare),
      onError: port.sendPort, onExit: port.sendPort, errorsAreFatal: true);
  try {
    final result = await port.first.timeout(limit);
    return result is RenderedMail ? result : _source(raw);
  } on TimeoutException {
    return _source(raw);
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _worker((SendPort, TransferableTypedData, void Function()?) input) {
  input.$3?.call();
  Isolate.exit(input.$1, readMail(input.$2.materialize().asUint8List()));
}

/// The same work on the current isolate.
RenderedMail readMail(Uint8List raw) {
  try {
    return _Reader(MimeMessage.parseFromData(raw)).read() ?? _source(raw, hidden: true);
  } on Object {
    return _source(raw);
  }
}

RenderedMail _source(Uint8List raw, {bool hidden = false}) {
  final head = Uint8List.sublistView(raw, 0, raw.length.clamp(0, _maxFallback));
  final text = cleanText(utf8.decode(head, allowMalformed: true).replaceAll('\r\n', '\n'));
  return RenderedMail(subject: '', fallback: true, hiddenTextRemoved: hidden, blocks: [
    for (final line in text.split('\n')) TextBlock([Span(line, code: true)], preformatted: true),
  ]);
}

class _Reader {
  _Reader(this._mail);

  final MimeMessage _mail;
  final _blocks = <Block>[];
  final _attachments = <Attachment>[];
  final _images = <String, Uint8List>{};
  var _hidden = false;

  /// Null if all of the text is hidden.
  RenderedMail? read() {
    _collectImages(_mail);
    _part(_mail);
    if (_blocks.isEmpty && _hidden && _attachments.isEmpty) return null;
    // A container that was not opened, for example nested too deeply, is no attachment.
    if (_blocks.isEmpty && _attachments.every((a) => a.type.startsWith('multipart/'))) throw const FormatException('nothing to show');
    return RenderedMail(
      subject: cleanText(_mail.decodeSubject() ?? '').replaceAll(RegExp(r'\s+'), ' ').trim(),
      blocks: _blocks,
      attachments: _attachments,
      hiddenTextRemoved: _hidden,
    );
  }

  void _collectImages(MimePart part) {
    final id = part.getHeaderValue('content-id');
    if (id != null) {
      final bytes = part.decodeContentBinary();
      if (bytes != null && bytes.length <= _maxImage && isKnownImage(bytes)) {
        _images[id.replaceAll(RegExp(r'[<>\s]'), '')] = bytes;
      }
    }
    part.parts?.forEach(_collectImages);
  }

  /// Every part becomes blocks of its own, so markup cannot reach from one into another.
  void _part(MimePart part) {
    final parts = part.parts ?? const <MimePart>[];
    final type = part.mediaType;
    final attached = part.getHeaderContentDisposition()?.disposition == ContentDisposition.attachment;
    if (parts.isNotEmpty && !type.isMessage) {
      switch (type.sub) {
        case MediaSubtype.multipartAlternative:
          _part(parts.lastWhere(_readable, orElse: () => parts.first));
        case MediaSubtype.multipartRelated:
          _part(parts.first);
        default:
          parts.forEach(_part);
      }
    } else if (!attached && type.sub == MediaSubtype.textHtml) {
      final result = sanitize(part.decodeContentText() ?? '', images: (id) => _images[id]);
      _blocks.addAll(result.blocks);
      _hidden |= result.hiddenTextRemoved;
    } else if (!attached && type.sub == MediaSubtype.textPlain) {
      _blocks.addAll(plainToBlocks(part.decodeContentText() ?? ''));
    } else if (!_images.containsKey(part.getHeaderValue('content-id')?.replaceAll(RegExp(r'[<>\s]'), ''))) {
      _attachments.add(Attachment(
          cleanText(part.decodeFileName() ?? '').replaceAll(RegExp(r'[/\\]'), '_'), type.text, part.decodeContentBinary()?.length ?? 0));
    }
  }

  static bool _readable(MimePart part) =>
      part.mediaType.sub == MediaSubtype.textHtml ||
      part.mediaType.sub == MediaSubtype.textPlain ||
      (part.mediaType.isMultipart && (part.parts ?? const []).any(_readable));
}

final _address = RegExp(r'https?://[^\s<>"]+[^\s<>".,;:!?)\]]');

/// Plain text: quoted lines become quotes, addresses become links.
List<Block> plainToBlocks(String text, [int depth = 0]) {
  final blocks = <Block>[];
  final lines = cleanText(text.replaceAll('\r\n', '\n')).split('\n');
  for (var i = 0; i < lines.length;) {
    final quoted = depth < 20 && lines[i].startsWith('>');
    var end = i;
    while (end < lines.length && (depth < 20 && lines[end].startsWith('>')) == quoted && (quoted || lines[end].trim().isNotEmpty)) {
      end++;
    }
    if (end == i) {
      i++;
      continue;
    }
    final group = lines.sublist(i, end);
    blocks.add(quoted
        ? QuoteBlock(plainToBlocks(group.map((l) => l.substring(1).replaceFirst(' ', '')).join('\n'), depth + 1))
        : TextBlock(_linked(group.join('\n')), preformatted: true));
    i = end;
  }
  return blocks;
}

List<Span> _linked(String text) {
  final spans = <Span>[];
  var start = 0;
  for (final m in _address.allMatches(text)) {
    if (m.start > start) spans.add(Span(text.substring(start, m.start)));
    spans.add(Span(m[0]!, link: parseLink(m[0], m[0]!)));
    start = m.end;
  }
  if (start < text.length) spans.add(Span(text.substring(start)));
  return spans;
}
