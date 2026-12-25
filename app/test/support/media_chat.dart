// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_account.dart';
import 'fake_attachments.dart';
import 'sample_pictures.dart';

/// A chat full of invented pictures and files. Its samples take real time to
/// paint, see `WidgetTester.runAsync`.
final class MediaChat {
  MediaChat._(this.timeline, this.account);

  final FakeTimeline timeline;
  final FakeAccount account;

  FakeAttachments get files => timeline.attachments;

  static MediaChat of(List<MediaMessage> all) {
    final timeline = FakeTimeline([for (final m in all) m.message]);
    for (final m in all) {
      for (final MapEntry(:key, :value) in m.files.entries) {
        timeline.attachments.add(m.message, key, value);
      }
      for (final MapEntry(:key, :value) in m.states.entries) {
        timeline.attachments.set(m.message, key, value);
      }
    }
    final account = FakeAccount(
      chats: [
        chat(
          'g',
          name: 'Harz in January',
          people: ['Ben', 'Mira'],
          isDirect: false,
          last: all.firstOrNull?.message,
        ),
      ],
    )..timelines['g'] = timeline;
    return MediaChat._(timeline, account);
  }
}

typedef MediaMessage = ({
  Message message,
  Map<AttachmentPart, AttachmentFile> files,
  Map<AttachmentPart, AttachmentStatus> states,
});

/// A message with [picture] that comes when it is asked for.
MediaMessage pictured(
  Sample picture, {
  String sender = mira,
  required DateTime time,
  AttachmentContent? content,
  Delivery? delivery,
  Map<AttachmentPart, AttachmentStatus> states = const {},
  List<Reaction> reactions = const [],
  MessageReference? replyTo,
}) => (
  message: message(
    '',
    sender: sender,
    time: time,
    delivery: delivery,
    content: content ?? described(picture),
    reactions: reactions,
    replyTo: replyTo,
  ),
  files: {
    AttachmentPart.full: FakeFile(
      picture.full,
      kind: AttachmentKind.picture,
      type: 'image/jpeg',
    ),
    if (picture.preview case final preview?)
      AttachmentPart.preview: FakeFile(
        preview,
        kind: AttachmentKind.picture,
        type: 'image/jpeg',
      ),
  },
  states: states,
);

MediaMessage filed(
  String name, {
  String sender = mira,
  required DateTime time,
  int size = 2400000,
  AttachmentKind kind = AttachmentKind.file,
  String caption = '',
  Duration? duration,
  bool cameUnencrypted = false,
  Delivery? delivery,
  Map<AttachmentPart, AttachmentStatus> states = const {},
  String start = 'hello, this is only a test',
}) => (
  message: message(
    '',
    sender: sender,
    time: time,
    delivery: delivery,
    content: AttachmentContent(
      kind: kind,
      name: name,
      caption: caption,
      size: size,
      duration: duration,
      cameUnencrypted: cameUnencrypted,
    ),
  ),
  files: {AttachmentPart.full: FakeFile(Uint8List.fromList(start.codeUnits))},
  states: states,
);
