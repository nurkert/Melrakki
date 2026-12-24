// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'message.dart';

enum AttachmentKind {
  picture,
  video,
  sound,

  /// A sound that was recorded in the chat.
  voice,

  /// Everything else, also what only calls itself a picture. It is never drawn
  /// or played, only handed out on request.
  file,
}

/// A message with a file, as its sender describes it. Nothing here has been
/// checked against the file, which may not be here yet: see [AttachmentFile].
final class AttachmentContent extends MessageContent {
  AttachmentContent({
    required this.kind,
    required this.name,
    this.caption = '',
    this.type,
    this.size,
    this.width,
    this.height,
    this.duration,
    List<int> waveform = const [],
    this.hasPreview = false,
    this.blurhash,
    this.cameUnencrypted = false,
  }) : waveform = List.unmodifiable(waveform);

  /// The highest value in [waveform].
  static const loudest = 1024;

  final AttachmentKind kind;

  /// On one line, without a path and with its extension. Empty if the sender
  /// gave none that can be shown. The extension can say something else than
  /// [AttachmentFile.type], which decides how a file may be saved.
  final String name;

  /// What the sender wrote about it. Empty without one.
  final String caption;

  /// The media type of a picture, video or sound. Null for every other one.
  final String? type;

  /// In bytes.
  final int? size;

  /// In pixels, both or none.
  final int? width;
  final int? height;
  final Duration? duration;

  /// How loud a voice message is over its length, each from 0 to [loudest].
  /// Empty if the sender did not say.
  final List<int> waveform;

  /// Whether [AttachmentPart.preview] can be loaded.
  final bool hasPreview;

  /// A few colours to show until the preview is here.
  final String? blurhash;

  /// The chat is encrypted and the file is not: the server can see and replace
  /// it.
  final bool cameUnencrypted;

  AttachmentContent withCaption(String caption) => AttachmentContent(
    kind: kind,
    name: name,
    caption: caption,
    type: type,
    size: size,
    width: width,
    height: height,
    duration: duration,
    waveform: waveform,
    hasPreview: hasPreview,
    blurhash: blurhash,
    cameUnencrypted: cameUnencrypted,
  );

  @override
  bool operator ==(Object other) =>
      other is AttachmentContent &&
      other.kind == kind &&
      other.name == name &&
      other.caption == caption &&
      other.type == type &&
      other.size == size &&
      other.width == width &&
      other.height == height &&
      other.duration == duration &&
      sameItems(other.waveform, waveform) &&
      other.hasPreview == hasPreview &&
      other.blurhash == blurhash &&
      other.cameUnencrypted == cameUnencrypted;

  @override
  int get hashCode => Object.hash(kind, name, caption, type, size, blurhash);
}
