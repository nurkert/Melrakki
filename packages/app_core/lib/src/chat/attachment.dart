// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'message.dart';
import 'send_target.dart';

enum AttachmentPart {
  /// The small picture that belongs to a picture or a video.
  preview,
  full,

  /// The picture of a [LinkPreview]. Its message is then called by
  /// [LinkPreview.source].
  linkPicture,
}

/// A file that is stored on this device. It holds no bytes itself. Once the
/// vault is locked or the file is deleted, reading fails with an
/// `AccountException`.
abstract interface class AttachmentFile {
  /// What it can be used as, after a look at its first bytes. Something that
  /// claimed to be a picture, video or sound and is none is a
  /// [AttachmentKind.file].
  AttachmentKind get kind;

  /// As its first bytes say, for those kinds. Otherwise null.
  String? get type;

  int get size;

  /// At most [length] bytes from [start] on, fewer at the end.
  Future<Uint8List> read(int start, int length);

  Future<Uint8List> readAll();
}

enum AttachmentProblem {
  /// No connection, or the server is in trouble. Can be tried again.
  unreachable,

  /// The server does not have the file or does not give it out.
  missing,

  /// More than may be loaded, or than the server takes, see
  /// [ChatAttachments.uploadLimit].
  tooLarge,

  /// It is not the file that was sent: its hash is wrong. Nothing of it was
  /// kept.
  damaged,

  /// The server refused to take the file.
  refused,

  /// This device could not do its part, for example because the disk is full.
  /// Can be tried again.
  deviceFailed,
}

/// How far loading or sending has come.
final class AttachmentProgress {
  const AttachmentProgress(this.done, this.total);

  /// Bytes. All of them are done a moment before it ends.
  final int done;

  /// Null if nobody said it.
  final int? total;

  @override
  bool operator ==(Object other) =>
      other is AttachmentProgress && other.done == done && other.total == total;

  @override
  int get hashCode => Object.hash(done, total);
}

/// Where one part of an attachment is now.
final class AttachmentStatus {
  const AttachmentStatus({this.file, this.progress, this.problem});

  /// Null while it is not on this device.
  final AttachmentFile? file;

  /// While it is loaded, or sent if there is a [file]. A message that waits to
  /// be sent has none, only its [Delivery.sending].
  final AttachmentProgress? progress;

  /// Why loading or sending ended without success.
  final AttachmentProblem? problem;
}

/// A file to send. [bytes] is read once, while it is stored.
final class NewAttachment {
  const NewAttachment({
    required this.kind,
    required this.name,
    required this.bytes,
    this.caption = '',
    this.width,
    this.height,
    this.duration,
    this.waveform = const [],
    this.blurhash,
    this.preview,
    this.isCleaned = false,
    this.size,
  });

  final AttachmentKind kind;
  final String name;
  final Stream<List<int>> bytes;
  final String caption;
  final int? width;
  final int? height;
  final Duration? duration;

  /// See [AttachmentContent.waveform].
  final List<int> waveform;
  final String? blurhash;

  /// The small picture. For videos it comes from whoever can decode them.
  final AttachmentPreview? preview;

  /// Nothing is left of the original but what can be seen. Otherwise it goes
  /// out as it is, and can tell the place, the device and the author.
  final bool isCleaned;

  /// How many [bytes] there are, if that is known before they are read.
  final int? size;
}

final class AttachmentPreview {
  const AttachmentPreview(
    this.bytes, {
    required this.width,
    required this.height,
  });

  /// A JPEG or PNG.
  final Uint8List bytes;
  final int width;
  final int height;
}

/// The files of one chat.
abstract interface class ChatAttachments {
  /// More is neither loaded nor sent, so that it fits into memory. Matrix
  /// encrypts and checks a file only as a whole.
  static const largest = 100 * 1024 * 1024;

  /// Whether the chat is one with strangers: the user has never written there
  /// and did not create it. Nothing is loaded there without a click.
  bool get isWithStrangers;

  /// Whether anything is loaded here without a click: not from strangers, and
  /// not where the account forbids it.
  bool get loadsByItself;

  /// Where a part is now, and every change of that. The first one comes at
  /// once. Ends with the timeline.
  Stream<AttachmentStatus> watch(String messageId, AttachmentPart part);

  /// Loads what [loadsUnasked] allows, and nothing unless [loadsByItself]. For
  /// everything that becomes visible.
  Future<void> loadUnasked(String messageId, AttachmentPart part);

  /// Loads after a click, whatever it is. Returns the file or null; the reason
  /// is then in [watch]. It goes on when the timeline is closed.
  Future<AttachmentFile?> load(String messageId, AttachmentPart part);

  void cancelLoading(String messageId, AttachmentPart part);

  /// The largest file that can be sent, as the server says. Null if it is not
  /// known, for example while offline.
  Future<int?> uploadLimit();

  /// Completes once all [files] are stored. Each becomes a message, in this
  /// order. They go out by themselves, also after a lock or a restart. The
  /// timeline takes them back, sends them again and changes their captions as
  /// it does with texts. All stand in the thread of [target], and only the
  /// first one answers.
  Future<void> send(
    List<NewAttachment> files, {
    SendTarget target = SendTarget.main,
  });
}

/// Whether a part may be loaded because it is visible: previews, and pictures
/// and voice messages that say they are small.
bool loadsUnasked(AttachmentContent content, AttachmentPart part) {
  if (part == AttachmentPart.preview) return content.hasPreview;
  if (part == AttachmentPart.linkPicture && content.hasPreview) return true;
  final size = content.size;
  return size != null &&
      size <= largestUnasked &&
      (content.kind == AttachmentKind.picture ||
          content.kind == AttachmentKind.voice);
}

const largestUnasked = 5 * 1000 * 1000;

/// Whether [newer] belongs into one album with [older], the message right
/// before it.
///
/// Matrix has no accepted mark for pictures that were sent together (MSC4274
/// is only a proposal). So it is told by the same sender, one right after the
/// other within a minute in the same lane, without words or an answer in
/// between.
bool continuesAlbum(Message older, Message newer) {
  bool isVisual(Message m) => switch (m.content) {
    AttachmentContent(:final kind) =>
      kind == AttachmentKind.picture || kind == AttachmentKind.video,
    _ => false,
  };
  return isVisual(older) &&
      isVisual(newer) &&
      older.senderId == newer.senderId &&
      older.threadId == newer.threadId &&
      newer.replyTo == null &&
      (newer.content as AttachmentContent).caption.isEmpty &&
      newer.time.difference(older.time).abs() <= const Duration(minutes: 1);
}
