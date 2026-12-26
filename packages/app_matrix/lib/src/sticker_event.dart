// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart' show MessageTypes;

import 'attachment_event.dart';

/// The sticker that the [content] of an event describes. Null if it has neither
/// a name nor a picture.
StickerContent? stickerIn(
  Map<String, Object?> content, {
  required bool isChatEncrypted,
}) {
  final body = content['body'];
  final name = body is String ? cleanName(body) : '';
  // It has the form of a picture, with the name where a caption would be.
  final asPicture = {
    for (final MapEntry(:key, :value) in content.entries)
      if (key != 'filename') key: value,
    'msgtype': MessageTypes.Image,
  };
  if (name.isEmpty &&
      content[waitingFiles] is! String &&
      remotePart(asPicture, AttachmentPart.full) == null) {
    return null;
  }
  return StickerContent(
    name: name,
    picture: attachmentIn(asPicture, isChatEncrypted: isChatEncrypted)!,
  );
}

/// The content of the event that is to carry [sticker], stored as [id]. Nothing
/// else about it leaves this device.
Map<String, Object?> stickerContentFor(
  NewSticker sticker, {
  required String id,
  required int size,
  required String type,
}) => {
  'body': cleanName(sticker.name),
  'info': {
    'mimetype': type,
    'size': size,
    'w': ?sticker.picture.width,
    'h': ?sticker.picture.height,
  },
  waitingFiles: id,
};
