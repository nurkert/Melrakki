// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_account.dart';
import 'fake_attachments.dart';

/// A picture as a preview describes it.
AttachmentContent linkPicture({int? width, int? height, int? size = 5000}) =>
    AttachmentContent(
      kind: AttachmentKind.picture,
      name: '',
      type: 'image/jpeg',
      width: width,
      height: height,
      size: size,
    );

var _sources = 0;

/// A message whose text ends with [link] and that has a preview of it.
Message linked(
  String text,
  String link, {
  String title = 'A garden',
  String description = '',
  AttachmentContent? picture,
  String sender = ben,
  required DateTime time,
  MessageReference? replyTo,
}) => message(
  '',
  sender: sender,
  time: time,
  replyTo: replyTo,
  content: TextContent(
    '$text$link',
    preview: LinkPreview(
      link: Uri.parse(link),
      source: '\$preview${_sources++}',
      title: title,
      description: description,
      picture: picture,
    ),
  ),
);

LinkPreview previewOf(Message message) =>
    (message.content as TextContent).preview!;

FakeFile pictureFile(Uint8List bytes) =>
    FakeFile(bytes, kind: AttachmentKind.picture, type: 'image/jpeg');
