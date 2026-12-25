// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'message.dart';

final class StickerContent extends MessageContent {
  const StickerContent({required this.name, required this.picture});

  /// What the sender calls it, on one line. Empty if there is nothing that
  /// could be shown.
  final String name;

  /// Its file. Of the kind [AttachmentKind.file] if it says that it is
  /// something that is not drawn here. Its name and caption say nothing more.
  final AttachmentContent picture;

  @override
  bool operator ==(Object other) =>
      other is StickerContent && other.name == name && other.picture == picture;

  @override
  int get hashCode => Object.hash(name, picture);
}
