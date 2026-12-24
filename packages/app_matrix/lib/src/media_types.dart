// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:mime/mime.dart';

const _pictures = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
  'image/heic',
};
const _videos = {'video/mp4', 'video/quicktime', 'video/webm', 'video/3gpp'};
const _sounds = {
  'audio/ogg',
  'audio/mpeg',
  'audio/mp4',
  'audio/aac',
  'audio/wav',
  'audio/flac',
  'audio/webm',
};
const _otherNames = {
  'image/jpg': 'image/jpeg',
  'image/heif': 'image/heic',
  'audio/mp3': 'audio/mpeg',
  'audio/m4a': 'audio/mp4',
  'audio/x-m4a': 'audio/mp4',
  'audio/x-wav': 'audio/wav',
  'audio/x-flac': 'audio/flac',
  'audio/opus': 'audio/ogg',
};

/// The type that a sender claims, if it is one of those that are shown for
/// [kind]. Pictures made of code, such as SVG, are not among them.
String? knownType(Object? claimed, AttachmentKind kind) {
  if (claimed is! String || claimed.length > 200) return null;
  final name = claimed.split(';').first.trim().toLowerCase();
  final type = _otherNames[name] ?? name;
  final known = switch (kind) {
    AttachmentKind.picture => _pictures,
    AttachmentKind.video => _videos,
    AttachmentKind.sound || AttachmentKind.voice => _sounds,
    AttachmentKind.file => const <String>{},
  };
  return known.contains(type) ? type : null;
}

/// So much of a file has to be given to [typeOf].
const headerSize = 12;

/// The library compares; the list is ours, because its own takes many files for
/// a type that only the name says, and does not know some that phones make.
final _starts = () {
  final types = MimeTypeResolver.empty();
  void add(String type, List<Object> parts) {
    final bytes = <int>[];
    final mask = <int>[];
    for (final part in parts) {
      final known = part is String ? part.codeUnits : part as List<int>;
      bytes.addAll(known);
      mask.addAll([for (final byte in known) byte < 0 ? 0 : 255]);
    }
    types.addMagicNumber(
      [for (final byte in bytes) byte < 0 ? 0 : byte],
      type,
      mask: mask,
    );
  }

  const any = [-1, -1, -1, -1];
  add('image/jpeg', [
    [0xFF, 0xD8, 0xFF],
  ]);
  add('image/png', [
    [0x89],
    'PNG\r\n',
    [0x1A, 0x0A],
  ]);
  add('image/gif', ['GIF87a']);
  add('image/gif', ['GIF89a']);
  add('image/webp', ['RIFF', any, 'WEBP']);
  add('audio/wav', ['RIFF', any, 'WAVE']);
  add('audio/ogg', ['OggS']);
  add('audio/flac', ['fLaC']);
  add('audio/mpeg', ['ID3']);
  for (final second in [0xFB, 0xFA, 0xF3, 0xF2]) {
    add('audio/mpeg', [
      [0xFF, second],
    ]);
  }
  for (final second in [0xF1, 0xF9]) {
    add('audio/aac', [
      [0xFF, second],
    ]);
  }
  add('video/webm', [
    [0x1A, 0x45, 0xDF, 0xA3],
  ]);
  for (final brand in ['heic', 'heix', 'hevc', 'heim', 'heis', 'mif1']) {
    add('image/heic', [any, 'ftyp$brand']);
  }
  // Not shown here, and not a video either.
  for (final brand in ['avif', 'avis', 'msf1', 'crx ']) {
    add('', [any, 'ftyp$brand']);
  }
  add('audio/mp4', [any, 'ftypM4A ']);
  add('audio/mp4', [any, 'ftypM4B ']);
  add('video/quicktime', [any, 'ftypqt  ']);
  add('video/3gpp', [any, 'ftyp3gp']);
  add('video/mp4', [any, 'ftyp']);
  return types;
}();

/// What a file that is said to be a [kind] really is, by its first bytes. Only
/// a hint for what may be given to a decoder, which has its own checks.
({AttachmentKind kind, String? type}) typeOf(
  Uint8List start,
  AttachmentKind kind,
) {
  final type = _starts.lookup('', headerBytes: start);
  final isPicture = _pictures.contains(type);
  final isPlayed = _videos.contains(type) || _sounds.contains(type);
  return switch (kind) {
    AttachmentKind.picture when isPicture => (kind: kind, type: type),
    // Their containers are the same for both.
    AttachmentKind.video ||
    AttachmentKind.sound ||
    AttachmentKind.voice when isPlayed => (kind: kind, type: type),
    _ => (kind: AttachmentKind.file, type: null),
  };
}

/// What is told to the receiver about a file that is only handed on.
String typeByName(String name) =>
    lookupMimeType(name) ?? 'application/octet-stream';
