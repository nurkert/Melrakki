// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'links.dart';
import 'media_types.dart';
import 'untrusted.dart';

/// Stands in the content of an own message until its files are on the server:
/// the ID under which they are stored. It never leaves this device.
const waitingFiles = 'waiting_files';

const _voiceMarks = {
  'm.voice',
  'org.matrix.msc3245.voice',
  'org.matrix.msc3245.voice.v2',
};
const _soundDetails = 'org.matrix.msc1767.audio';
const _blurhash = 'xyz.amorgan.blurhash';

/// How many values of a waveform are kept.
const _maxWaveform = 120;

/// More than any honest file says about itself.
const _maxPixels = 50000;
const _maxMilliseconds = 100 * 3600 * 1000;

/// Where a part of an attachment is on the server.
typedef RemotePart = ({
  Uri address,

  /// Null if the file is not encrypted.
  ({String key, String iv, String hash})? secret,

  /// As the sender says.
  int? size,

  /// The server has to make a small version of the picture first.
  bool isMadeByServer,
});

AttachmentKind? _kindOf(Map<String, Object?> content) =>
    switch (content['msgtype']) {
      MessageTypes.Image => AttachmentKind.picture,
      MessageTypes.Video => AttachmentKind.video,
      MessageTypes.Audio =>
        _voiceMarks.any(content.containsKey)
            ? AttachmentKind.voice
            : AttachmentKind.sound,
      MessageTypes.File => AttachmentKind.file,
      _ => null,
    };

Map<String, Object?> _map(Map<String, Object?> content, String key) =>
    content.tryGetMap<String, Object?>(key) ?? const {};

/// The attachment that the [content] of a message describes, or null if it has
/// none.
AttachmentContent? attachmentIn(
  Map<String, Object?> content, {
  required bool isChatEncrypted,
  bool isAnswer = false,
}) {
  final claimed = _kindOf(content);
  if (claimed == null) return null;
  final info = _map(content, 'info');
  final file = _map(content, 'file');
  final claimedType = info['mimetype'] ?? file['mimetype'];
  final type = knownType(claimedType, claimed);
  final kind = claimedType == null || type != null
      ? claimed
      : AttachmentKind.file;
  final width = _number(info['w'], _maxPixels);
  final height = _number(info['h'], _maxPixels);
  final hasSides = (width ?? 0) > 0 && (height ?? 0) > 0;
  final details = _map(content, _soundDetails);
  final duration = _number(
    info['duration'] ?? details['duration'],
    _maxMilliseconds,
  );
  final blurhash = info[_blurhash] ?? info['blurhash'];
  return AttachmentContent(
    kind: kind,
    name: cleanFileName(_nameIn(content)),
    caption: captionIn(content, isAnswer: isAnswer),
    type: type,
    size: _number(info['size'], 1 << 50),
    width: hasSides ? width : null,
    height: hasSides ? height : null,
    duration: duration == null ? null : Duration(milliseconds: duration),
    waveform: kind == AttachmentKind.voice
        ? _waveform(details['waveform'])
        : const [],
    hasPreview:
        content[waitingFiles] is String && info['thumbnail_info'] is Map ||
        remotePart(content, AttachmentPart.preview) != null,
    blurhash: blurhash is String && _isBlurhash(blurhash) ? blurhash : null,
    cameUnencrypted: isChatEncrypted && content['url'] is String,
  );
}

String _nameIn(Map<String, Object?> content) =>
    switch ((content['filename'], content['body'])) {
      (final String name, _) => name,
      (_, final String name) => name,
      _ => '',
    };

/// The body is a caption only if it is not the name of the file (MSC2530).
String captionIn(Map<String, Object?> content, {bool isAnswer = false}) {
  final body = content['body'];
  final name = content['filename'];
  if (body is! String || name is! String || body == name) return '';
  final text = cleanText(body);
  return isAnswer ? withoutQuote(text) : text;
}

/// The [content] of a message with a file, with other words about it.
Map<String, Object?> withCaption(Map<String, Object?> content, String caption) {
  final name = _nameIn(content);
  return {
    for (final MapEntry(:key, :value) in content.entries)
      if (!const {'format', 'formatted_body'}.contains(key)) key: value,
    'filename': name,
    'body': caption.trim().isEmpty ? name : caption,
  };
}

bool hasAttachment(Map<String, Object?> content) => _kindOf(content) != null;

/// Whether both contents are about the same file, or both about none. An edit
/// can give a message other words, but no other file: the user has perhaps
/// looked at the first.
bool hasSameFile(Map<String, Object?> a, Map<String, Object?> b) {
  if (hasAttachment(a) != hasAttachment(b)) return false;
  return remotePart(a, AttachmentPart.full)?.address ==
      remotePart(b, AttachmentPart.full)?.address;
}

/// Null if there is none, or none that can be asked for. A preview that is not
/// encrypted beside a file that is does not count.
RemotePart? remotePart(Map<String, Object?> content, AttachmentPart part) {
  final info = _map(content, 'info');
  final isEncrypted = content['file'] is Map;
  if (part == AttachmentPart.full) {
    return _remote(content, 'file', 'url', info['size'], isEncrypted);
  }
  final own = _remote(
    info,
    'thumbnail_file',
    'thumbnail_url',
    _map(info, 'thumbnail_info')['size'],
    isEncrypted,
  );
  if (own != null ||
      isEncrypted ||
      _kindOf(content) != AttachmentKind.picture) {
    return own;
  }
  final full = _remote(content, 'file', 'url', null, false);
  return full == null
      ? null
      : (address: full.address, secret: null, size: null, isMadeByServer: true);
}

RemotePart? _remote(
  Map<String, Object?> content,
  String file,
  String url,
  Object? size,
  bool isEncrypted,
) {
  final secret = _map(content, file);
  final address = mediaAddress(isEncrypted ? secret['url'] : content[url]);
  final key = _map(secret, 'key')['k'];
  final iv = secret['iv'];
  final hash = _map(secret, 'hashes')['sha256'];
  if (address == null) return null;
  if (!isEncrypted) {
    return (
      address: address,
      secret: null,
      size: _number(size, 1 << 50),
      isMadeByServer: false,
    );
  }
  return key is String && iv is String && hash is String
      ? (
          address: address,
          secret: (key: key, iv: iv, hash: hash),
          size: _number(size, 1 << 50),
          isMadeByServer: false,
        )
      : null;
}

int? _number(Object? value, int max) =>
    value is num && value.isFinite && value >= 0 && value <= max
    ? value.round()
    : null;

/// Evenly picked if there are many, so that the shape stays.
List<int> _waveform(Object? values) {
  if (values is! List || values.isEmpty) return const [];
  final count = values.length < _maxWaveform ? values.length : _maxWaveform;
  return [
    for (var i = 0; i < count; i++)
      switch (values[i * values.length ~/ count]) {
        final num value when value.isFinite =>
          value.clamp(0, AttachmentContent.loudest).round(),
        _ => 0,
      },
  ];
}

const _digits =
    r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz'
    r'#$%*+,-.:;=?@[]^_{|}~';

/// Whether [text] has the letters of a blurhash and as many as it says.
bool _isBlurhash(String text) {
  if (text.length < 6 || text.length > 166) return false;
  if (!text.split('').every(_digits.contains)) return false;
  final sides = _digits.indexOf(text[0]);
  return text.length == 4 + 2 * (sides % 9 + 1) * (sides ~/ 9 + 1);
}

/// The content of the message that is to carry [file], stored as [id].
Map<String, Object?> contentFor(
  NewAttachment file, {
  required String id,
  required int size,
  required AttachmentKind kind,
  required String type,
}) {
  final NewAttachment(:preview, :duration, :blurhash) = file;
  final cleaned = cleanFileName(file.name);
  final name = cleaned.isEmpty ? kind.name : cleaned;
  final milliseconds = duration?.inMilliseconds;
  final isVoice = kind == AttachmentKind.voice;
  return {
    'msgtype': switch (kind) {
      AttachmentKind.picture => MessageTypes.Image,
      AttachmentKind.video => MessageTypes.Video,
      AttachmentKind.sound || AttachmentKind.voice => MessageTypes.Audio,
      AttachmentKind.file => MessageTypes.File,
    },
    'filename': name,
    'body': file.caption.trim().isEmpty ? name : file.caption,
    'info': {
      'mimetype': type,
      'size': size,
      'w': ?file.width,
      'h': ?file.height,
      'duration': ?milliseconds,
      if (blurhash != null && _isBlurhash(blurhash)) _blurhash: blurhash,
      if (preview != null)
        'thumbnail_info': {
          'mimetype': typeOf(preview.bytes, AttachmentKind.picture).type,
          'size': preview.bytes.length,
          'w': preview.width,
          'h': preview.height,
        },
    },
    // As Element sends and reads it. Not part of Matrix yet (MSC3245).
    if (isVoice) ...{
      'org.matrix.msc3245.voice': <String, Object?>{},
      _soundDetails: {
        'duration': ?milliseconds,
        'waveform': _waveform(file.waveform),
      },
    },
    waitingFiles: id,
  };
}

/// The content as others get it, once the server has the files. The sources
/// are a string for a plain file and a map with its key for an encrypted one.
Map<String, Object?> withSources(
  Map<String, Object?> content,
  Object full,
  Object? preview,
) => {
  for (final MapEntry(:key, :value) in content.entries)
    if (key != waitingFiles && key != 'info') key: value,
  full is String ? 'url' : 'file': full,
  'info': {
    ..._map(content, 'info'),
    if (preview != null)
      preview is String ? 'thumbnail_url' : 'thumbnail_file': preview,
  },
};
